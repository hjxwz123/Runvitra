// swift-tools-version:5.9
//
// TaskScope 的 Swift Package。
//
// - TaskScopeCore：平台无关的逻辑（CPU 差值、速率、分组、筛选排序、历史聚合、
//   CSV、launchctl 输出解析、结束进程前的身份核对等）。在 Linux 上可以 `swift test`。
// - TaskScopeMac：macOS 系统接口（libproc、Mach、IOKit、SystemConfiguration、
//   NSWorkspace、ServiceManagement）。只在 macOS 上参与构建。
// - TaskScope：SwiftUI 应用本体（可执行目标），由 scripts/build-app.sh 打包成 .app。

import PackageDescription

var products: [Product] = [
    .library(name: "TaskScopeCore", targets: ["TaskScopeCore"]),
]

var targets: [Target] = [
    .target(
        name: "TaskScopeCore",
        path: "Sources/TaskScopeCore"
    ),
    .testTarget(
        name: "TaskScopeCoreTests",
        dependencies: ["TaskScopeCore"],
        path: "Tests/TaskScopeCoreTests"
    ),
]

#if os(macOS)
products += [
    .library(name: "TaskScopeMac", targets: ["TaskScopeMac"]),
    .executable(name: "TaskScope", targets: ["TaskScope"]),
]
targets += [
    .target(
        name: "TaskScopeMac",
        dependencies: ["TaskScopeCore"],
        path: "Sources/TaskScopeMac",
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
        name: "TaskScope",
        dependencies: ["TaskScopeCore", "TaskScopeMac"],
        path: "Sources/TaskScopeApp",
        linkerSettings: [
            .linkedFramework("Charts"),
            .linkedFramework("UserNotifications"),
        ]
    ),
    .testTarget(
        name: "TaskScopeMacTests",
        dependencies: ["TaskScopeMac", "TaskScopeCore"],
        path: "Tests/TaskScopeMacTests"
    ),
]
#endif

let package = Package(
    name: "TaskScope",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets
)
