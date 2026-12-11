# TaskScope

TaskScope 是一个 macOS 原生的任务管理器，按照 Windows 11 任务管理器的功能和操作习惯设计：进程、性能、应用历史记录、启动应用、用户、详细信息、服务、运行新任务；同时包含 macOS「活动监视器」的功能：CPU / 内存 / 能耗 / 磁盘 / 网络 / GPU / 缓存标签、「显示」筛选和分层显示、检查器（内存、统计、打开的文件和端口）、对进程取样、发送信号、Dock 图标和 CPU / GPU 浮动窗口。另有菜单栏（托盘）图标。它不需要管理员权限，不安装后台服务，不上传任何数据。

- 最低系统：macOS 14 Sonoma
- 技术：Swift、SwiftUI、Swift Charts；进程表使用 SwiftUI `Table`
- 每一项功能在 macOS 上怎么实现、和 Windows 有什么区别、完成到什么程度，见 [docs/feature-parity.md](docs/feature-parity.md)

## 设计原则

1. **不把「读不到」显示成 0。** 每个指标都区分四种情况：实测值（包括真实的 0）、等待首次采样、权限不足、不支持。macOS 不允许普通用户读取其他用户进程（例如 root、`_windowserver`）的 CPU 和内存，TaskScope 会显示「无权限」，不会提权去读。
2. **没有可靠来源就不显示。** 磁盘「活动时间」、逐进程被压缩内存、「能耗影响」等没有可靠来源，界面上写「不支持」，不用估算值冒充实测。逐进程网络来自系统自带的 nettop，逐进程 GPU 来自显卡驱动报告的 GPU 时间：它们是实测值，但来源不是稳定的公开接口，读不到时同样显示「不支持」。
3. **结束进程前再核对一次。** 正常退出和强制结束是两个独立动作；执行前重新核对 PID 和启动时间，目标已退出、PID 已被复用或无法确认时直接停止。
4. **默认只读。** 服务页只读；启动应用页只为 TaskScope 自己提供开关，其他项目跳转到系统设置；运行新任务不经过 shell、不以管理员身份运行。
5. **数据只在本机。** 应用历史保存在 `~/Library/Application Support/TaskScope/history.json`，菜单栏常驻和后台记录默认关闭。

## 目录结构

```
Package.swift
Sources/
  TaskScopeCore/     平台无关逻辑：CPU 差值、速率、分组、搜索排序、历史聚合、
                     提醒检测、CSV、launchctl 输出解析、结束前核对、参数拆分
  TaskScopeMac/      macOS 系统接口：libproc、sysctl、Mach、IOKit、
                     SystemConfiguration、Metal、NSWorkspace、ServiceManagement
  TaskScopeApp/      SwiftUI 应用（可执行目标）
Tests/
  TaskScopeCoreTests/  在 Linux 和 macOS 上都能运行的单元测试
  TaskScopeMacTests/   只在 macOS 上运行的集成测试（真实采样、结束进程核对等）
Resources/Info.plist  .app 的 Info.plist 模板
scripts/build-app.sh  把可执行目标打包成 TaskScope.app 并 ad-hoc 签名
scripts/make-icon.swift  用代码绘制应用图标
docs/feature-parity.md   Windows 功能对照表
.github/workflows/ci.yml GitHub Actions：Linux 跑核心测试，macOS 跑全部测试、打包、截图
```

## 在 Linux 上开发

核心库不依赖任何 Apple 框架，可以在 Linux 上编译和测试：

```bash
swift test
```

`Package.swift` 只在 macOS 上声明 `TaskScopeMac`、应用目标和集成测试，所以 Linux 上的 `swift build` / `swift test` 只涉及 `TaskScopeCore`。macOS 部分的代码在 Linux 上无法编译，需要通过 CI 验证。

## 用 GitHub Actions 编译

推送到 GitHub 后，`.github/workflows/ci.yml` 会：

1. 在 `swift:6.1` 容器里运行核心单元测试；
2. 在 `macos-15` runner 上运行全部测试（包括真实系统上的集成测试），构建通用二进制（Apple 芯片 + Intel）的 `TaskScope.app`，打包成 `TaskScope.zip`；
3. 在 lldb 下用 `--ui-snapshot` 模式启动打包好的应用（崩溃时打印全部线程的调用栈），运行应用内自检：采样、搜索、36 个排序键、「显示」筛选与分层、CSV 导出、发送信号（SIGSTOP / SIGCONT）、调整优先级、正常退出与强制结束（只针对自检自己启动的 `/bin/sleep`）、PID 复用保护、运行新任务（参数不经 shell）、启动项 / 服务 / 用户 / 历史记录、菜单栏图标、浮动窗口、Dock 图标，结果写入 `selftest.txt`；再截取每个页面、活动监视器每个标签、检查器每个标签的浅色 / 深色窗口图；
4. 上传两个构件：`TaskScope-app`（应用）和 `ui-snapshots`（截图、`selftest.txt`、导出的 CSV 和日志）；自检有任何一项失败时 CI 失败；
5. 推送 `v*` 标签（例如 `v0.1.0`）时创建 GitHub Release 并附上 zip。

## 在 Mac 上编译

需要 Xcode 15 或更新版本（Swift 5.9+）。

```bash
swift test                       # 全部测试
./scripts/build-app.sh           # 生成 build/TaskScope.app（通用二进制）
ARCHS=arm64 ./scripts/build-app.sh   # 只构建 Apple 芯片，速度更快
open build/TaskScope.app
```

也可以用 Xcode 直接打开 `Package.swift` 调试 `TaskScope` 目标。直接运行可执行文件（不是 .app）时没有 Bundle ID，系统通知和「登录时启动 TaskScope」会自动停用，其余功能正常。

可选环境变量：`VERSION`、`BUILD_NUMBER`、`BUNDLE_ID`（默认 `com.taskscope.TaskScope`，发布前建议改成你自己的反向域名）、`CODESIGN_IDENTITY`（默认 `-`，即 ad-hoc 签名）。

## 安装（给 Mac 用户）

CI 产出的应用是 ad-hoc 签名、未经 Apple 公证的。第一次打开时：

1. 解压 `TaskScope.zip`，把 `TaskScope.app` 拖到「应用程序」；
2. 双击打开，系统会提示无法验证开发者；
3. 打开「系统设置 › 隐私与安全性」，在页面下方点「仍要打开」，再确认一次。

如果要正式分发，需要用 Developer ID 证书签名并公证（`CODESIGN_IDENTITY="Developer ID Application: …" ./scripts/build-app.sh`，然后 `xcrun notarytool submit`）。

TaskScope 不能放进 App Sandbox：沙盒会阻止读取其他进程的信息和运行 `launchctl`。

## 权限

| 功能 | 需要的权限 |
| --- | --- |
| 进程列表、整机 CPU/内存/磁盘/网络/GPU | 无 |
| 自己进程的 CPU、内存、磁盘 I/O | 无 |
| 其他用户进程的 CPU、内存、磁盘 I/O | 需要 root，TaskScope 不提权，显示「无权限」 |
| 结束 / 调整自己的进程 | 无 |
| 结束他人的进程、提高优先级 | 需要管理员权限，TaskScope 不提供 |
| 读取「登录时打开」列表 | 首次使用时授权「自动化 › 系统事件」（只在点击按钮后请求） |
| 系统通知（CPU/内存提醒） | 开启提醒时请求通知授权 |
| 逐进程网络（nettop） | 无（nettop 能看到所有用户进程的收发字节数） |
| 打开的文件、私有 / 共享内存、对进程取样 | 只对自己的进程可用，其他用户的进程显示「无权限」 |

## 使用提示

- **菜单栏图标**：TaskScope 运行时显示在菜单栏，点按查看 CPU、内存、网络、磁盘和占用最高的进程；在「设置 › 菜单栏」选择显示内容（图标 / CPU 百分比 / CPU 和内存 / CPU 历史小图）或隐藏。默认关闭主窗口即退出；开启「关闭主窗口后继续在菜单栏运行」后会留在菜单栏。
- **活动监视器**：侧栏「macOS › 活动监视器」（⌘8）。⌘I 检查所选进程；「停止」按钮可选退出或强制退出；「更多」菜单里有发送信号、清除 CPU 历史记录和浮动窗口；「显示」菜单切换筛选和分层显示。
- **浮动窗口与 Dock 图标**：「窗口」菜单 ⌥⌘1 / ⌥⌘2 / ⌥⌘3 打开 CPU 使用率、CPU 历史记录、GPU 历史记录；Dock 图标可改为实时 CPU、内存、网络或磁盘图。
- **CPU 百分比**：默认「全部核心合计 100%」（与 Windows 相同）。在「设置 › 常规」可以切换成「单核 100%」（与活动监视器相同）。
- **更新速度**：工具栏「更多」菜单或「显示」菜单。暂停时按 ⌘R 刷新一次。
- **可选列**：在进程表或详细信息表的表头上点右键。
- **结束任务**：选中后按 ⌘E（或在表格中按 Delete）。普通应用会收到正常的退出请求；后台进程和强制结束需要确认。
- **应用历史记录**：页面顶部会显示是否正在记录，以及所选时间范围内 TaskScope 实际采集了多长时间。

## 在真机上需要人工确认的事项

CI 能确认编译、单元测试和系统接口返回的数据，以下交互需要在真机上看一遍：

- 进程表刷新时搜索框输入、选中行、滚动位置、展开的应用组不被打断；
- 大量进程（500+）时表格滚动和刷新是否流畅（如果不流畅，再把进程表局部换成 AppKit 的 `NSOutlineView`）；
- VoiceOver 朗读表格单元格和「无权限 / 不支持」说明；
- 「登录时打开」读取的授权流程；`SMAppService` 开关 TaskScope 登录项；
- GPU 利用率、逐进程 GPU 时间、CPU 功耗（Apple 芯片）和电池信息（CI 虚拟机没有真实 GPU 和电池）；
- 「对进程取样」的保存面板流程、系统通知授权。

## 隐私

TaskScope 没有任何网络请求代码，不收集统计数据。它调用的系统工具（nettop、launchctl、sample、AssetCacheManagerUtil）都只在本机运行、只读取信息。设置保存在 UserDefaults，应用历史保存在本机文件，可以在「设置 › 隐私」中找到，在「应用历史记录」页清空。
