// swift-tools-version:5.9
// ズームの軌道づくり（追跡・ボールの選び方・軌道の計算）。Foundation だけで動く純粋な Swift。
// サーバーの footflow（pipeline/track.py・ball.py、vcam/）の移植。Linux でも swift test が通る。
import PackageDescription

let package = Package(
    name: "ZoomCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "ZoomCore", targets: ["ZoomCore"])],
    targets: [
        .target(name: "ZoomCore"),
        .testTarget(name: "ZoomCoreTests", dependencies: ["ZoomCore"], resources: [.copy("Data")]),
    ]
)
