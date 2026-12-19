// モックアップ（project/*.dc.html）を手元で表示し、全画面の画像を撮って、最後まで操作できるかを確かめる。
// .dc.html は Claude のデザインキャンバスの形式で、ブラウザで直接開いても表示されない。このスクリプトが必要な分だけ読み替える。
// 使い方（リポジトリの外の作業フォルダで）:
//   npm install react@19 react-dom@19 playwright && npx playwright install chromium
//   NODE_PATH=$PWD/node_modules node <このファイル> <画像の出力先>
// 別の Chromium を使うときは CHROMIUM に実行ファイルのパスを入れる。
const fs = require('fs'), path = require('path');
const { chromium } = require('playwright');
const OUT = path.resolve(process.argv[2] || 'mockup-out'); fs.mkdirSync(OUT, { recursive: true });
const SRC = path.join(__dirname, 'project');
const cjs = (pkg, f) => path.join(path.dirname(require.resolve(pkg + '/package.json')), 'cjs', f);
const mods = { 'react': cjs('react', 'react.production.js'), 'react-dom': cjs('react-dom', 'react-dom.production.js'), 'react-dom/client': cjs('react-dom', 'react-dom-client.production.js'), 'scheduler': cjs('scheduler', 'scheduler.production.js') };
const COMP = {};
for (const f of fs.readdirSync(SRC).filter((f) => f.endsWith('.dc.html'))) {
  const s = fs.readFileSync(path.join(SRC, f), 'utf8');
  COMP[f.slice(0, -8)] = { t: s.match(/<\/helmet>([\s\S]*)<\/x-dc>/)[1], j: s.match(/data-dc-script data-props='[^']*'>([\s\S]*?)<\/script>/)[1] };
}
const comps = JSON.stringify(COMP);
const rt=`
const D={${Object.entries(mods).map(([k,p])=>JSON.stringify(k)+':function(module,exports,require,process){'+fs.readFileSync(p,'utf8')+'}').join(',')}};
const cache={};const req=k=>{if(cache[k])return cache[k].exports;const m=cache[k]={exports:{}};D[k](m,m.exports,req,{env:{NODE_ENV:'production'}});return m.exports};
const React=req('react');const COMPS=${comps};const K={};
const get=(s,p)=>{p=p.trim();if(p==='true')return true;if(p==='false')return false;return p.split('.').reduce((a,k)=>a==null?a:a[k],s)};
const val=(v,s)=>{const m=v.match(/^\\{\\{([^}]*)\\}\\}$/);return m?get(s,m[1]):v.replace(/\\{\\{([^}]*)\\}\\}/g,(_,p)=>{const r=get(s,p);if(r===undefined)console.error('HOLE '+p);return r})};
const css=t=>Object.fromEntries(t.split(/;(?![^(]*\\))/).filter(x=>x.trim()).map(x=>{const i=x.indexOf(':');return[x.slice(0,i).trim().replace(/-([a-z])/g,(_,c)=>c.toUpperCase()),x.slice(i+1).trim()]}));
const camel=k=>/^(aria|data)-/.test(k)?k:({onclick:'onClick',onchange:'onChange'}[k]||k.replace(/-([a-z])/g,(_,c)=>c.toUpperCase()));
function walk(n,s,key){if(n.nodeType===3)return n.data.includes('{{')?val(n.data,s):n.data;if(n.nodeType!==1)return null;const t=n.tagName.toLowerCase();
 const kids=sc=>[...n.childNodes].map((c,i)=>walk(c,sc,i));
 if(t==='sc-if')return val(n.getAttribute('value'),s)?React.createElement(React.Fragment,{key},...kids(s)):null;
 if(t==='sc-for')return React.createElement(React.Fragment,{key},(val(n.getAttribute('list'),s)||[]).map((x,i)=>React.createElement(React.Fragment,{key:i},...kids({...s,[n.getAttribute('as')]:x,$index:i}))));
 const a={key};for(const {name,value} of n.attributes){const v=val(value,s);if(v===undefined)console.error('HOLE '+value);a[camel(name)]=name==='style'?css(v):v}
 if(t==='dc-import'){const {name,hintSize,...r}=a;return React.createElement(K[name],r)}
 return React.createElement(t,a,...(['input','rect','path','circle','br'].includes(t)?[]:kids(s)))}
class DCLogic extends React.Component{render(){return [...this.T.childNodes].map((c,i)=>walk(c,this.renderVals(),i))}}
for(const[k,c]of Object.entries(COMPS)){const C=new Function('DCLogic','React',c.j+';return Component')(DCLogic,React);const tp=document.createElement('template');tp.innerHTML=c.t;C.prototype.T=tp.content;K[k]=C}
const q=new URLSearchParams(location.hash.slice(1));req('react-dom/client').createRoot(document.getElementById('r')).render(React.createElement(K[q.get('c')]));
`;
fs.writeFileSync(path.join(OUT,'preview.html'),'<!doctype html><html lang="ja"><meta charset="utf-8"><link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Inter:wght@400;700&family=JetBrains+Mono&family=Noto+Sans+JP:wght@400;700&display=swap"><style>body{margin:0}</style><div id="r"></div><script>'+rt.replace(/<\/script/g,'<\\/script')+'</script></html>');
(async()=>{const b=await chromium.launch({ executablePath: process.env.CHROMIUM || undefined });const errs=new Set();
const open=async(c,w=390,h=844)=>{const p=await b.newPage({viewport:{width:w,height:h}});p.on('console',m=>m.type()==='error'&&errs.add(c+': '+m.text().slice(0,200)));p.on('pageerror',e=>errs.add(c+': '+e));await p.goto('file://'+path.join(OUT,'preview.html')+'#c='+c);await p.waitForTimeout(500);return p};
for(const c of Object.keys(JSON.parse(comps))){const p=await open(c,c==='Scene'?640:390,c==='Scene'?360:844);await p.screenshot({path:path.join(OUT,c+'.png')});
 const o=await p.evaluate(()=>[...document.querySelectorAll('button,p,h1')].filter(e=>{const r=e.getBoundingClientRect();return r.right>391||(r.bottom>845&&!e.closest('[style*="overflow-y"]')&&!e.closest('details:not([open])'))}).map(e=>e.textContent.slice(0,30)));if(o.length)console.log(c,'OUT',o);await p.close()}
// 通し
const p=await open('Main');const cl=t=>p.getByRole('button',{name:t}).first().click({timeout:3000});
for(const n of ['次へ','次へ','はじめる'])await cl(n);
await cl('高さ');await cl('撮り方がわからない');await p.screenshot({path:path.join(OUT,'gear.png'),fullPage:true});await cl('撮り方がわからない');await cl('高さ');
await cl('カメラの使い方を確認');await p.screenshot({path:path.join(OUT,'fourk.png'),fullPage:true});await cl('カメラの使い方を確認');await cl('目立つ色');await p.screenshot({path:path.join(OUT,'color.png')});await p.getByRole('button',{name:'目立つ色にできそう',exact:true}).click();
for(const [n,ok] of [['高さ','高い位置から撮れそう'],['空き容量','空き容量は足りそう'],['天気への備え','備えられそう'],['カメラの使い方を確認','カメラの設定ができた'],['構図','全部入った']]){await cl(n);await p.getByRole('button',{name:ok,exact:true}).click()}
for(const n of ['横向き',/^4K・30fps/,/^0\.5×/,'電池','機内モード','触らない'])await cl(n);
console.log('撮影OK',await p.getByText('撮影 OK').count());await p.screenshot({path:path.join(OUT,'flowdone.png')});
await cl('撮影が終わったら動画を選ぶ画面へ');await cl('ファイルから選ぶ');await cl('作る');
for(const[x,y]of[[269,439],[1104,292],[743,803],[138,384],[897,291],[1413,334]]){const bx=await p.getByRole('button',{name:/タップ/}).boundingBox();await p.mouse.click(bx.x+x/1600*bx.width,bx.y+y/900*bx.height)}
await p.screenshot({path:path.join(OUT,'picked.png')});await cl('これで決定');await p.waitForTimeout(300);console.log('待つ',await p.getByText('閉じて大丈夫').count());
await cl('通知をOKする');console.log('通知',await p.getByText('できたら通知でお知らせします').count());
await p.getByRole('button',{name:/試合の動画ができました/}).click({timeout:20000});await cl('再生');await p.waitForTimeout(1500);await cl('写真に保存');await p.waitForTimeout(1900);await p.screenshot({path:path.join(OUT,'end.png')});
await cl('ゴールとピッチを選び直す');await cl('選ばずに進む');console.log('戻る',await p.getByText('試合の動画ができました').count());
await cl('このアプリについて');await p.screenshot({path:path.join(OUT,'about.png')});await cl('はじめの説明をもう一度見る');await cl('次へ');await cl('次へ');await cl('はじめる');console.log('説明から戻る',await p.getByText('試合の動画ができました').count());
console.log('errors',[...errs]);await b.close()})();
