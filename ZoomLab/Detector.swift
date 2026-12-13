import CoreML
import CoreVideo
import Foundation

/// 1 つの検出（座標は元の映像の px）。
struct Det {
    var label: String   // "person" / "sports ball"
    var score: Float
    var x0: Float, y0: Float, x1: Float, y1: Float
}

/// RF-DETR Nano の CoreML（scripts/export_coreml.py が作る）を、映像の 1 コマの一部分に掛ける。
///
/// 入力は [1, 3, N, N] の float32（RGB を 0〜1 にして ImageNet の平均・標準偏差で正規化）。
/// 出力は形で見分ける: [1, 300, 4] が箱（cx, cy, w, h、0〜1）、[1, 300, 91] が COCO の id ごとの logit。
final class RFDetrDetector {
    static let person = 1, ball = 37
    private static let mean: [Float] = [0.485, 0.456, 0.406]
    private static let std: [Float] = [0.229, 0.224, 0.225]

    let name: String
    let size: Int
    private let model: MLModel
    private let inputName: String
    private let input: MLMultiArray

    init(name: String, size: Int, units: MLComputeUnits) throws {
        guard let url = Bundle.main.url(forResource: name, withExtension: "mlmodelc") else {
            throw NSError(domain: "ZoomLab", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(name).mlmodelc がアプリに入っていません"])
        }
        let cfg = MLModelConfiguration()
        cfg.computeUnits = units
        model = try MLModel(contentsOf: url, configuration: cfg)
        inputName = model.modelDescription.inputDescriptionsByName.keys.first ?? "tensors"
        self.name = name
        self.size = size
        input = try MLMultiArray(shape: [1, 3, NSNumber(value: size), NSNumber(value: size)], dataType: .float32)
    }

    /// pixelBuffer（BGRA）の rect（px）を N×N に引き伸ばして検出する。labels に入っている COCO id だけ返す。
    func detect(_ pb: CVPixelBuffer, rect: CGRect, labels: [Int], conf: Float) throws -> [Det] {
        try fillInput(pb, rect: rect)
        let out = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: [inputName: MLFeatureValue(multiArray: input)]))
        var boxes: MLMultiArray?, logits: MLMultiArray?
        for n in out.featureNames {
            guard let a = out.featureValue(for: n)?.multiArrayValue else { continue }
            if a.shape.last?.intValue == 4 { boxes = a } else if a.shape.last?.intValue == 91 { logits = a }
        }
        guard let b = boxes, let l = logits else {
            throw NSError(domain: "ZoomLab", code: 2, userInfo: [NSLocalizedDescriptionKey: "出力の形が想定と違います"])
        }
        let q = b.shape[1].intValue
        var dets: [Det] = []
        for i in 0..<q {
            for c in labels {
                let s = 1 / (1 + exp(-value(l, [0, i, c])))
                if s < conf { continue }
                let cx = value(b, [0, i, 0]), cy = value(b, [0, i, 1]), w = value(b, [0, i, 2]), h = value(b, [0, i, 3])
                let x0 = Float(rect.minX) + (cx - w / 2) * Float(rect.width)
                let y0 = Float(rect.minY) + (cy - h / 2) * Float(rect.height)
                let x1 = Float(rect.minX) + (cx + w / 2) * Float(rect.width)
                let y1 = Float(rect.minY) + (cy + h / 2) * Float(rect.height)
                dets.append(Det(label: c == Self.person ? "person" : "sports ball", score: s, x0: x0, y0: y0, x1: x1, y1: y1))
            }
        }
        return dets
    }

    /// ベンチマーク用: 入力を作らずにモデルだけを回す。
    func predictOnly() throws {
        _ = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: [inputName: MLFeatureValue(multiArray: input)]))
    }

    private func value(_ a: MLMultiArray, _ idx: [Int]) -> Float {
        var off = 0
        for (k, i) in idx.enumerated() { off += i * a.strides[k].intValue }
        switch a.dataType {
        case .float16:
            return Float(a.dataPointer.assumingMemoryBound(to: Float16.self)[off])
        case .double:
            return Float(a.dataPointer.assumingMemoryBound(to: Double.self)[off])
        default:
            return a.dataPointer.assumingMemoryBound(to: Float.self)[off]
        }
    }

    /// rect を N×N に、アンチエイリアスなしの双線形で縮める（PyTorch の interpolate(bilinear, align_corners=False,
    /// antialias=False) と同じ。rfdetr の学習と predict() がこの縮め方で、アンチエイリアスありだと
    /// 全画面 384 では見つかる数が 3 分の 1 に落ちた。scripts/check_coreml.py が同じ縮め方で一致を確かめる）。
    private func fillInput(_ pb: CVPixelBuffer, rect: CGRect) throws {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb)?.assumingMemoryBound(to: UInt8.self) else {
            throw NSError(domain: "ZoomLab", code: 3, userInfo: [NSLocalizedDescriptionKey: "コマを読めませんでした"])
        }
        let rowBytes = CVPixelBufferGetBytesPerRow(pb)
        let rx = Int(rect.minX), ry = Int(rect.minY), w = Int(rect.width), h = Int(rect.height)
        let n = size, plane = n * n
        func taps(_ len: Int) -> ([Int], [Int], [Float]) {
            var i0 = [Int](repeating: 0, count: n), i1 = i0, f = [Float](repeating: 0, count: n)
            let k = Float(len) / Float(n)
            for o in 0..<n {
                let s = max(0, (Float(o) + 0.5) * k - 0.5)
                let a = min(Int(s), len - 1)
                i0[o] = a; i1[o] = min(a + 1, len - 1); f[o] = s - Float(a)
            }
            return (i0, i1, f)
        }
        let (x0, x1, fx) = taps(w), (y0, y1, fy) = taps(h)
        let dst = input.dataPointer.assumingMemoryBound(to: Float.self)
        let m = Self.mean, sd = Self.std
        let kr = 1 / (255 * sd[0]), kg = 1 / (255 * sd[1]), kb = 1 / (255 * sd[2])
        let br = m[0] / sd[0], bg = m[1] / sd[1], bb = m[2] / sd[2]
        for oy in 0..<n {
            let rowA = base + (ry + y0[oy]) * rowBytes, rowB = base + (ry + y1[oy]) * rowBytes
            let wy = fy[oy]
            for ox in 0..<n {
                let pa = (rx + x0[ox]) * 4, pb2 = (rx + x1[ox]) * 4, wx = fx[ox]
                @inline(__always) func mix(_ ch: Int) -> Float {
                    let top = Float(rowA[pa + ch]) * (1 - wx) + Float(rowA[pb2 + ch]) * wx
                    let bot = Float(rowB[pa + ch]) * (1 - wx) + Float(rowB[pb2 + ch]) * wx
                    return top * (1 - wy) + bot * wy
                }
                let i = oy * n + ox
                // BGRA → RGB の順に並べ替え
                dst[i] = mix(2) * kr - br
                dst[plane + i] = mix(1) * kg - bg
                dst[2 * plane + i] = mix(0) * kb - bb
            }
        }
    }
}
