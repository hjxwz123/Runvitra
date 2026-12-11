// swift-tools-version:5.9
//
// Runvitra 的 Swift Package。
//
// - RunvitraCore：平台无关的逻辑（CPU 差值、速率、分组、筛选排序、历史聚合、
//   CSV、launchctl 输出解析、结束进程前的身份核对等）。在 Linux 上可以 `swift test`。
// - RunvitraMac：macOS 系统接口（libproc、Mach、IOKit、SystemConfiguration、
//   NSWorkspace、ServiceManagement）。只在 macOS 上参与构建。
// - Runvitra：SwiftUI 应用本体（可执行目标），由 scripts/build-app.sh 打包成 .app。

import PackageDescription

var products: [Product] = [
    .library(name: "RunvitraCore", targets: ["RunvitraCore"]),
]

var targets: [Target] = [
    .target(
        name: "RunvitraCore",
        path: "Sources/RunvitraCore"
    ),
    .testTarget(
        name: "RunvitraCoreTests",
        dependencies: ["RunvitraCore"],
        path: "Tests/RunvitraCoreTests"
    ),
]

#if os(macOS)
products += [
    .library(name: "RunvitraMac", targets: ["RunvitraMac"]),
    .executable(name: "Runvitra", targets: ["Runvitra"]),
]
targets += [
    .target(
        name: "RunvitraMac",
        dependencies: ["RunvitraCore"],
        path: "Sources/RunvitraMac",
        linkerSettings: [
            .linkedFramework("AppKit"),
            .linkedFramework("IOKit"),
            .linkedFramework("Metal"),
            .linkedFramework("Security"),
            .linkedFramework("ServiceManagement"),
            .linkedFramework("SystemConfiguration"),
        ]
    ),
    .executableTarget(
        name: "Runvitra",
        dependencies: ["RunvitraCore", "RunvitraMac"],
        path: "Sources/RunvitraApp",
        linkerSettings: [
            .linkedFramework("Charts"),
            .linkedFramework("UserNotifications"),
        ]
    ),
    .testTarget(
        name: "RunvitraMacTests",
        dependencies: ["RunvitraMac", "RunvitraCore"],
        path: "Tests/RunvitraMacTests"
    ),
]
#endif

let package = Package(
    name: "Runvitra",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets
)
