import BackgroundTasks
import CoreML
import Foundation

/// 「検出をはじめる」で始めた実行を、アプリを閉じても続けるための包み（iOS 26 の BGContinuedProcessingTask）。
/// 進み具合はシステムの表示（ロック画面など）に出て、そこから止めることもできる。
/// システムが止めたとき（電池・熱・ユーザーが止めた）は onExpire が呼ばれるので、実行を止めて stats を残す。
@MainActor
final class BackgroundRun {
    static let prefix = "app.kickreel.zoomlab.run"
    private var task: AnyObject?
    private var fraction = 0.0
    private var subtitle = "準備中"

    /// 裏で GPU を使えるか（使えない端末では、閉じたあと GPU を使う計算は失敗する）
    static var backgroundGPU: Bool {
        if #available(iOS 26.0, *) { return BGTaskScheduler.supportedResources.contains(.gpu) }
        return false
    }

    /// 始める。続けられないときは理由を返す（実行そのものは前面でそのまま進む）。
    func begin(units: MLComputeUnits, onExpire: @escaping @MainActor () -> Void) -> String? {
        guard #available(iOS 26.0, *) else { return "この iOS では、アプリを閉じると止まります" }
        let id = "\(Self.prefix).\(UUID().uuidString)"
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { [weak self] t in
            guard let t = t as? BGContinuedProcessingTask else { return }
            MainActor.assumeIsolated {
                guard let self else { t.setTaskCompleted(success: false); return }
                self.task = t
                t.progress.totalUnitCount = 1000
                t.progress.completedUnitCount = Int64(self.fraction * 1000)
                t.expirationHandler = { DispatchQueue.main.async { onExpire() } }
            }
        }
        guard registered else { return "裏で続ける準備に失敗しました（閉じると止まります）" }
        let req = BGContinuedProcessingTaskRequest(identifier: id, title: "ZoomLab で検出中", subtitle: subtitle)
        req.strategy = .fail
        let usesGPU = units == .all || units == .cpuAndGPU
        if usesGPU && Self.backgroundGPU { req.requiredResources = .gpu }
        do {
            try BGTaskScheduler.shared.submit(req)
        } catch {
            return "裏で続けられません: \(error.localizedDescription)（閉じると止まります）"
        }
        if usesGPU && !Self.backgroundGPU {
            return "この端末は裏で GPU を使えません。閉じて続けるなら「計算する所」を Neural Engine に"
        }
        return nil
    }

    func update(_ f: Double, frames: Int) {
        fraction = f
        subtitle = "\(frames) コマ（\(Int(f * 100))%）"
        guard #available(iOS 26.0, *), let t = task as? BGContinuedProcessingTask else { return }
        t.progress.completedUnitCount = Int64(f * 1000)
        t.updateTitle("ZoomLab で検出中", subtitle: subtitle)
    }

    func end(success: Bool) {
        if #available(iOS 26.0, *), let t = task as? BGContinuedProcessingTask {
            t.progress.completedUnitCount = t.progress.totalUnitCount
            t.setTaskCompleted(success: success)
        }
        task = nil
    }
}
