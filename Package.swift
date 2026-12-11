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
    // AppleSMC 的 C 访问层（风扇与温度）。非 Apple 平台编译为空实现，核心库因此仍能在 Linux 上测试。
    .target(
        name: "RunvitraSMC",
        path: "Sources/RunvitraSMC",
        linkerSettings: [.linkedFramework("IOKit", .when(platforms: [.macOS]))]
    ),
    .target(
        name: "RunvitraCore",
        dependencies: ["RunvitraSMC"],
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
    .executable(name: "runvitra-fan", targets: ["RunvitraFanHelper"]),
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
            .linkedFramework("UserNotifications"),
        ]
    ),
    // 调节风扇的小工具：每次调节时经系统管理员授权以 root 运行一次，写完 SMC 就退出。
    .executableTarget(
        name: "RunvitraFanHelper",
        dependencies: ["RunvitraCore"],
        path: "Sources/RunvitraFanHelper"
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
