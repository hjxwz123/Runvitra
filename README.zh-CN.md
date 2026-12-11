<div align="center">

<img src="assets/logo/icon.svg" width="132" height="132" alt="Runvitra 应用图标">

# Runvitra

**macOS 原生任务管理器：Windows 11 任务管理器的清晰布局、「活动监视器」的全部信息，<br>以及安静、精致的 Mac 原生设计。**

[![CI](https://github.com/hjxwz123/Runvitra/actions/workflows/ci.yml/badge.svg)](https://github.com/hjxwz123/Runvitra/actions/workflows/ci.yml)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)
![Swift 6.1](https://img.shields.io/badge/Swift-6.1-F05138?logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/SwiftUI-Swift%20Charts-0A84FF)
![Universal](https://img.shields.io/badge/Apple%20%E8%8A%AF%E7%89%87%20%2B%20Intel-%E9%80%9A%E7%94%A8%E4%BA%8C%E8%BF%9B%E5%88%B6-5E5CE6)
![No root](https://img.shields.io/badge/%E6%8F%90%E6%9D%83%E6%9C%8D%E5%8A%A1-%E6%97%A0-34C759)

[English](README.md) · **简体中文**

</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.png">
  <img src="docs/images/hero-light.png" alt="Runvitra 的进程页和性能页">
</picture>

## 为什么用 Runvitra

- **熟悉**：七个页面和「运行新任务」对话框覆盖 Windows 11 任务管理器的功能：进程、性能、应用历史、启动项、用户、详细信息和服务。外观是 Mac 原生的：分组侧栏、设备磁贴、安静的数据条，配色跟随系统的浅色和深色模式。
- **完整**：单独的「活动监视器」页提供 CPU、内存、能耗、磁盘、网络、GPU 和缓存七个标签，包括逐进程的被压缩内存、Mach 端口数和收发包数。「显示」筛选（含「过去 12 小时内的应用」）、分层显示、检查器、对进程取样、Spindump、系统诊断、发送信号、Dock 图标实时图和 CPU / GPU 浮动窗口也都在这一页。
- **诚实**：每个数字要么是实测值，要么明确标出「等待采样」「无权限」或「不支持」。读不到的值绝不显示成 0，也不用估算值冒充实测。来自 `top` 等系统工具的数值会注明来源。
- **默认安全**：只用公开接口。没有私有框架、内核扩展，也没有常驻的提权服务。Spindump 和系统诊断每次开始时都由 macOS 的标准对话框请求管理员密码。正常退出和强制退出是两个独立动作，发送任何信号前都会再核对一次 PID 和启动时间。
- **数据不出本机**：Runvitra 没有任何网络请求代码，历史记录保存在 `~/Library/Application Support/Runvitra`。

## 功能

| 页面 | 内容 |
| --- | --- |
| **进程** | 按应用、后台进程和 macOS 系统进程分组。辅助进程只在 .app 包路径能证明归属时才并入应用。顶部是整机概览条；列包括 CPU、内存、磁盘、网络、GPU 和**监听端口**，单元格里有浅色数据条；支持搜索、排序、右键菜单、退出和强制退出。 |
| **性能** | 顶部一排设备磁贴（CPU、内存、每块磁盘、每个网络接口、GPU），各带实时小曲线；点选后显示图表和详细数据。速率和累计量分开显示，整机指标和逐进程指标也分开。 |
| **应用历史** | Runvitra 自己采集到的各应用 CPU 时间、磁盘、网络和能耗。可以选时间范围或清空，暂停采集时页面顶部会提示。 |
| **启动项** | 能可靠识别的 launchd 登录项和代理。Runvitra 自己的开机启动在「设置 › 常规」里开关（可选登录时只在菜单栏运行）；其他项跳转到「系统设置 › 登录项与扩展」。 |
| **用户** | 区分已登录的用户和只拥有后台进程的系统账号，按用户汇总资源。 |
| **详细信息** | 以 PID 为中心的平铺表格，列出父进程、启动时间、nice、架构、路径和**端口**。右侧检查器有概览、内存、统计、文件和端口四个标签。 |
| **服务** | 列出 launchd 服务和状态，分用户和系统两个范围，只读。 |
| **活动监视器** | 七个标签，每个都有活动监视器的列和底部汇总图；另有「显示」筛选、分层显示、对进程取样、Spindump、系统诊断、发送信号和浮动窗口。 |
| **菜单栏** | 托盘图标有四种样式：图标、CPU 百分比、CPU 加内存、CPU 小图。点开是实时曲线和占用最高的进程。 |

<details>
<summary><b>活动监视器功能对照：哪些已实现，哪些 macOS 不允许</b></summary>

| 活动监视器 | Runvitra |
| --- | --- |
| CPU 标签：% CPU、CPU 时间、线程、空闲唤醒、GPU、种类、PID、用户 | ✅ |
| 内存标签：内存、被压缩内存、Mach 端口、可清除内存、实际内存、虚拟内存、峰值内存，以及内存压力图 | ✅。被压缩内存、端口和可清除内存来自系统自带的 `top` |
| 能耗标签：能耗分数、CPU 功耗和能耗、阻止睡眠、沙盒 | ✅。能耗分数是 `top` 报告的 POWER 值。苹果没有公开「能耗影响」的算法，所以不把它叫作「能耗影响」 |
| 磁盘、网络标签：字节数、包数、速率，以及数据 / IO、数据 / 包图表 | ✅。逐进程网络来自系统自带的 `nettop` |
| GPU 标签、GPU 历史记录窗口 | ✅。数据是显卡驱动报告的逐客户端 GPU 时间 |
| 缓存标签 | ✅。通过 `AssetCacheManagerUtil` 读取 |
| 「显示」菜单：所有进程、分层、我的、系统、其他用户、活跃、不活跃、有窗口、使用 GPU、所选进程 | ✅ |
| 「显示」菜单：过去 12 小时内的应用 | ✅ 由 Runvitra 自己记录；已退出的应用列出最后运行时间，并注明这 12 小时里 Runvitra 实际记录了多久 |
| 检查器、对进程取样、发送信号、退出和强制退出 | ✅（限自己的进程） |
| Spindump、系统诊断 | ✅ 每次都请求管理员密码 |
| Dock 图标实时图；CPU 使用率、CPU 历史记录、GPU 历史记录窗口 | ✅ |
| App Nap、「需要高性能 GPU」、最近挂起 | ❌ 没有公开接口 |

每项功能的 macOS 实现方式、限制和验证状态，见 [docs/feature-parity.md](docs/feature-parity.md)。

</details>

## 截图

<table>
  <tr>
    <td width="50%"><img src="docs/images/performance.png" alt="性能页"><br><sub><b>性能</b>：设备磁贴带实时小曲线，下面是图表和详细数据</sub></td>
    <td width="50%"><img src="docs/images/memory.png" alt="活动监视器内存标签"><br><sub><b>内存标签</b>：每个进程的被压缩内存和 Mach 端口数</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/recent-apps.png" alt="过去 12 小时内的应用"><br><sub><b>过去 12 小时</b>：正在运行的应用，以及 Runvitra 记录期间退出的应用</sub></td>
    <td width="50%"><img src="docs/images/inspector.png" alt="进程检查器"><br><sub><b>检查器</b>：概览、内存、统计、打开的文件和端口</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/ports.png" alt="按端口搜索"><br><sub><b>端口</b>：输入 <code>:3000</code>，找到正在监听该端口的进程</sub></td>
    <td width="50%"><img src="docs/images/menubar.png" alt="菜单栏面板"><br><sub><b>菜单栏</b>：实时概览和占用最高的进程</sub></td>
  </tr>
</table>

## 诚实的数据

macOS 只允许普通权限的应用读取自己进程的资源用量。Runvitra 不提权；其他用户的进程借助系统自带的 `top`（macOS 允许它读取所有进程）显示 CPU、内存、线程、被压缩内存和端口数，悬停提示会注明来源。两者都读不到的照实标出：

| 显示 | 含义 |
| --- | --- |
| `12.5%`、`0 B/s` | 实测值。0 就是真实的 0 |
| 等待采样 | 速率要两次采样才能算出，第一次结果还没到 |
| 无权限 | 进程属于其他用户（例如 root、`_windowserver`），而且没有系统工具报告这一项（例如磁盘 I/O） |
| 不支持 | 这台 Mac 上没有可靠的公开数据来源 |

## 安装

1. 从 [Releases](https://github.com/hjxwz123/Runvitra/releases) 下载 `Runvitra.zip`。没有打标签的提交，可以在对应 [CI 运行](https://github.com/hjxwz123/Runvitra/actions)的 `Runvitra-app` 构件里下载。
2. 解压后把 **Runvitra.app** 拖到「应用程序」。
3. 应用只做了临时签名，没有经过苹果公证，第一次打开会被拦下。打开「系统设置 › 隐私与安全性」，点「仍要打开」。

Runvitra 不能放进 App Sandbox：沙盒会阻止读取其他进程的信息，也不允许运行 `launchctl`。

## 从源码编译

需要 macOS 14 或更新版本，以及 Xcode 15 或更新版本（Swift 5.9+）。

```bash
swift test                          # 单元测试和集成测试
./scripts/build-app.sh              # 生成 build/Runvitra.app（通用二进制）
ARCHS=arm64 ./scripts/build-app.sh  # 只构建 Apple 芯片版本，更快
open build/Runvitra.app
```

也可以用 Xcode 打开 `Package.swift`，运行 `Runvitra` 目标。可选环境变量：`VERSION`、`BUILD_NUMBER`、`BUNDLE_ID`、`CODESIGN_IDENTITY`。用 Developer ID 签名后，再执行 `xcrun notarytool submit` 完成公证。

**在 Linux 上**可以单独编译和测试平台无关的核心库，没有 Mac 也能改逻辑：

```bash
swift test   # 只包含 RunvitraCore：CPU 差值、分组、搜索排序、端口、历史、CSV……
```

## 快捷键

| 按键 | 作用 |
| --- | --- |
| <kbd>⌘1</kbd> … <kbd>⌘8</kbd> | 切换页面（⌘8 是活动监视器） |
| <kbd>⌘N</kbd> | 运行新任务 |
| <kbd>⌘E</kbd> / <kbd>⌥⌘E</kbd> | 退出 / 强制退出（会确认） |
| <kbd>⌘I</kbd> | 检查所选进程 |
| <kbd>⌘R</kbd> | 立即刷新（暂停更新时也可用） |
| <kbd>⇧⌘S</kbd> | 把当前快照导出为 CSV |
| <kbd>⌥⌘T</kbd> | 窗口置顶 |
| <kbd>⌥⌘1</kbd> / <kbd>⌥⌘2</kbd> / <kbd>⌥⌘3</kbd> | CPU 使用率 / CPU 历史记录 / GPU 历史记录浮动窗口 |

## 权限

| 功能 | 需要的权限 |
| --- | --- |
| 进程列表；整机 CPU、内存、磁盘、网络、GPU | 不需要 |
| 自己进程的 CPU、内存、磁盘 I/O、端口、打开的文件 | 不需要 |
| 所有进程的 CPU、内存、线程、被压缩内存、Mach 端口数（`top`） | 不需要 |
| 其他用户进程的磁盘 I/O、监听端口、打开的文件 | 需要 root。Runvitra 不提权，显示「无权限」 |
| 退出自己的进程、向它发送信号、调低优先级 | 不需要 |
| 逐进程网络字节数和包数（`nettop`） | 不需要，nettop 能看到所有用户的进程 |
| Spindump、系统诊断 | 管理员密码，每次由 macOS 弹窗请求 |
| 登录时打开 Runvitra | 不需要，macOS 可能要求在「登录项与扩展」里批准 |
| 读取「登录时打开」列表 | 「自动化 › 系统事件」，点按钮后才请求 |
| CPU / 内存提醒 | 通知权限，开启提醒时才请求 |

## 架构

```mermaid
flowchart LR
    subgraph Core["RunvitraCore · 可在 Linux 上编译"]
        direction TB
        M[指标引擎<br/>CPU 差值 · 速率]
        Q[分组 · 搜索 · 排序]
        H[历史 · 提醒 · CSV]
        S[安全核对<br/>PID + 启动时间]
    end
    subgraph Mac["RunvitraMac · macOS 系统接口"]
        direction TB
        P[libproc · sysctl · Mach]
        I[IOKit · Metal · SystemConfiguration]
        T[top · nettop · launchctl · NSWorkspace]
    end
    App["RunvitraApp<br/>SwiftUI · Swift Charts"]
    Mac --> Core
    App --> Core
    App --> Mac
```

## 测试与 CI

每次推送都会运行 [`.github/workflows/ci.yml`](.github/workflows/ci.yml)：

1. **Linux**：在 `swift:6.1` 容器里运行核心单元测试。
2. **macOS 15**：运行全部测试，包括在真实系统上的集成测试，然后构建通用二进制的 `Runvitra.app`。
3. **自检**：在 `lldb` 下以 `--ui-snapshot` 模式启动打包好的应用，由它自己逐项操作，共 80 多项检查。覆盖采样、`top` 与 `nettop` 数据、全部排序键、筛选、端口、CSV、信号、优先级、正常退出与强制退出、PID 复用保护、不经 shell 运行任务、启动项与开机启动、服务、用户、历史记录与「过去 12 小时内的应用」、Spindump 与系统诊断（CI 机器上用无密码 `sudo`）、菜单栏图标、浮动窗口、Dock 图标和设置。
4. **截图**：每个页面、标签和检查器面板都截取浅色和深色两张，连同 `selftest.txt` 一起上传。任何一项检查失败，CI 就失败。
5. **发布**：推送 `v*` 标签时创建 GitHub Release，并附上打包好的应用。

## 隐私

Runvitra 不发起任何网络请求，也不收集统计数据。它运行的系统工具（`top`、`nettop`、`launchctl`、`sample`、`AssetCacheManagerUtil`，以及按需运行的 `spindump`、`sysdiagnose`）只读取本机信息，报告只保存在你选择的位置。开机启动、「关闭主窗口后继续在菜单栏运行」和后台记录历史默认都是**关闭**的。

## 目录结构

```
Sources/RunvitraCore   平台无关逻辑（Linux 和 macOS）
Sources/RunvitraMac    libproc、Mach、IOKit、top、nettop、launchd、管理员授权、NSWorkspace
Sources/RunvitraApp    SwiftUI 应用、菜单栏、浮动窗口、CI 自检
Tests/                  核心单元测试和 macOS 集成测试
assets/logo             图标源文件（SVG），由 scripts/logo.py 渲染成 iconset
docs/feature-parity.md  Windows 11 任务管理器与活动监视器功能对照
```
