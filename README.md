<div align="center">

<img src="assets/logo/icon-512.png" width="132" height="132" alt="Runvitra 应用图标">

# Runvitra

**macOS 任务管理器：任务管理器的操作习惯和「活动监视器」的全部信息，<br>合在一个安静、精致的界面里。**

[![Release](https://img.shields.io/github/v/release/hjxwz123/Runvitra?label=%E7%89%88%E6%9C%AC)](https://github.com/hjxwz123/Runvitra/releases/latest)
[![CI](https://github.com/hjxwz123/Runvitra/actions/workflows/ci.yml/badge.svg)](https://github.com/hjxwz123/Runvitra/actions/workflows/ci.yml)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)
![Swift 6.1](https://img.shields.io/badge/Swift-6.1-F05138?logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/SwiftUI-Canvas-0A84FF)
![Universal](https://img.shields.io/badge/Apple%20%E8%8A%AF%E7%89%87%20%2B%20Intel-%E9%80%9A%E7%94%A8%E4%BA%8C%E8%BF%9B%E5%88%B6-5E5CE6)
![不安装常驻提权服务](https://img.shields.io/badge/%E5%B8%B8%E9%A9%BB%E6%8F%90%E6%9D%83%E6%9C%8D%E5%8A%A1-%E6%97%A0-34C759)
[![License: AGPL-3.0](https://img.shields.io/badge/%E8%AE%B8%E5%8F%AF%E8%AF%81-AGPL--3.0-A42E2B)](LICENSE)

[官网](https://hjxwz123.github.io/Runvitra/) · [下载](https://github.com/hjxwz123/Runvitra/releases/latest) · [更新日志](CHANGELOG.md)

**简体中文** · [English](README.en.md)

</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.png">
  <img src="docs/images/hero-light.png" alt="Runvitra 的进程页和性能页">
</picture>

## 为什么用 Runvitra

- **一个进程页看全部**：任务管理器的「进程」「详细信息」和活动监视器的七个标签合成一页。顶部一排实时磁贴（概览、CPU、内存、能耗、磁盘、网络、GPU）既显示整机数值，也是切换列的「透镜」；同一张表可以按类型分组、平铺或显示进程树，检查器在右侧。
- **完整**：逐进程的被压缩内存、Mach 端口数、收发包数、监听端口；「过去 12 小时内的应用」、对进程取样、Spindump、系统诊断、发送信号、Dock 图标实时图和浮动窗口；另有**风扇转速、温度和风扇调节**。
- **诚实**：每个数字要么是实测值，要么明确标出「等待采样」「无权限」或「不支持」。读不到的值绝不显示成 0，也不用估算值冒充实测。
- **常驻但安静**：点关闭按钮只关窗口，Runvitra 留在菜单栏继续工作，从菜单栏图标退出。切页、关窗或被遮挡时，整机和逐进程数据继续按所选速度及透镜的采集周期更新，只暂停不可见主界面的重绘。暂停历史记录不影响实时监控，恢复后不补记跨暂停区间的增量。进程表用原生 AppKit 表格，只重绘数值变了的单元格。默认每 2 秒更新一次，可以在设置里改。
- **默认安全**：没有内核扩展，不安装常驻提权服务。只有用户主动启用温控曲线时，风扇助手才会在曲线生效期间持续运行。Spindump 和系统诊断每次都由 macOS 的标准对话框请求管理员密码。风扇调节也一样，除非开启「免密码调节风扇」：授权一次，Runvitra 安装一个只接受风扇命令、只允许管理员账户使用的小助手。正常退出和强制退出是两个独立动作，发送任何信号前都会再核对一次 PID 和启动时间。
- **数据不出本机**：不收集统计数据，历史记录只保存在 `~/Library/Application Support/Runvitra`。唯一的网络请求是「检查更新」：只在你点按（或开启自动检查）时向 GitHub 查询一次最新版本，不发送本机数据。
- **跟你的 Mac 一致**：用系统的侧栏和工具栏，红绿灯在侧栏顶端，不压任何内容。浅色 / 深色默认跟随系统，也可以固定；强调色可选。界面有简体中文和英文，默认跟随 macOS 的语言，也可以在设置里选择。

## 功能

| 页面 | 内容 |
| --- | --- |
| **进程** | 七个透镜切换列、默认排序和底部汇总图；三种排列：按类型分组（汇总包内辅助进程和能确认宿主的系统 WebKit 网页内容、图形与网络进程）、平铺列表、进程树。列包括 CPU 趋势小图、内存、磁盘、网络、GPU、**监听端口**、PID、父进程等 40 多项；筛选菜单对应活动监视器的「显示」菜单；右侧检查器有概览、内存、统计、文件和端口四个标签。 |
| **性能** | 一排设备磁贴（CPU、内存、GPU、风扇、每块磁盘、每个网络接口、内容缓存），各带实时小曲线；点选后显示图表和详细数据。速率和累计量分开，整机指标和逐进程指标也分开。 |
| **风扇** | 每个风扇的当前、最低、最高和目标转速，自动 / 手动，以及温度传感器的最高和平均值。支持自动、固定、全速和可拖动的温控曲线。固定转速松手即提交；可保存多套预设，独立配置或联动多个风扇，在菜单栏直接切换。 |
| **应用历史** | Runvitra 自己采集到的各应用 CPU 时间、磁盘、网络和能耗。可以选时间范围或清空，工具条上显示是否在记录、实际采集了多久。 |
| **启动项** | 能可靠识别的 launchd 登录项和代理。Runvitra 自己的开机启动在「设置 › 通用」里开关（可选登录时只在菜单栏运行）；其他项跳转到「系统设置 › 登录项与扩展」。 |
| **用户** | 区分已登录的用户和只拥有后台进程的系统账号，按用户汇总资源。 |
| **服务** | 列出 launchd 服务和状态，分用户和系统两个范围，只读。 |
| **设置** | 在主窗口里（<kbd>⌘,</kbd>）。界面语言（跟随系统 / English / 简体中文）、外观（跟随系统 / 浅色 / 深色，九种强调色、四款内置图标或本地 PNG、JPEG、HEIC、TIFF、ICNS、WebP 图片，用于应用内及运行中的程序坞图标）、开机启动与关闭窗口后的行为、更新速度、菜单栏图标和程序坞图标、免密码调节风扇、应用历史、提醒和检查更新。自定义图片只在本机处理和保存；访达仍显示应用包内的默认图标。 |
| **关于** | 版本号、检查更新，以及仓库、问题反馈和许可证的链接。 |
| **菜单栏** | 托盘图标有四种样式：图标、CPU 百分比、CPU 加内存、CPU 小图。点开是 CPU、内存、网络、磁盘小磁贴、风扇转速与模式切换、电池和占用最高的进程，以及「打开 Runvitra」「设置」「退出」。 |
| **电池** | 按实际电量填充、按电量着色的电池图标（接通电源绿色；使用电池时一半以上绿色、一半以下黄色、低于 20% 橙色、低于 10% 红色），充电时带闪电，接通电源但没有充电（优化电池充电、充电上限）时带插头。是否在充电以电池控制器报告的实际电流为准，插拔电源后立即更新；能耗视图还显示电池功率、循环次数和温度。 |

<details>
<summary><b>活动监视器功能对照：哪些已实现，哪些 macOS 不允许</b></summary>

| 活动监视器 | Runvitra |
| --- | --- |
| CPU 标签：% CPU、CPU 时间、线程、空闲唤醒、GPU、种类、PID、用户 | ✅ |
| 内存标签：内存、被压缩内存、Mach 端口、可清除内存、实际内存、峰值内存，以及内存压力图 | ✅。被压缩内存、端口和可清除内存来自系统自带的 `top`。**有意不显示虚拟内存**：它是进程保留的地址空间（包括所有进程共用的系统共享缓存），Apple 芯片上普通应用就有几百 GB 甚至超过 1 TB，和实际用掉的内存无关 |
| 能耗标签：能耗分数、CPU 功耗和能耗、阻止睡眠、沙盒 | ✅。能耗分数是 `top` 报告的 POWER 值。苹果没有公开「能耗影响」的算法，所以不把它叫作「能耗影响」 |
| 磁盘、网络标签：字节数、包数、速率，以及数据 / IO、数据 / 包图表 | ✅。逐进程网络来自系统自带的 `nettop` |
| GPU 标签、GPU 历史记录窗口 | ✅。数据是显卡驱动报告的逐客户端 GPU 时间 |
| 缓存标签 | ✅ 在性能页的「内容缓存」磁贴，通过 `AssetCacheManagerUtil` 读取 |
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
    <td width="50%"><img src="docs/images/memory.png" alt="进程页的内存透镜"><br><sub><b>内存透镜</b>：每个进程的被压缩内存和 Mach 端口数，底部是内存压力</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/recent-apps.png" alt="过去 12 小时内的应用"><br><sub><b>过去 12 小时</b>：正在运行的应用，以及 Runvitra 记录期间退出的应用</sub></td>
    <td width="50%"><img src="docs/images/inspector.png" alt="进程检查器"><br><sub><b>检查器</b>：在进程页右侧，有概览、内存、统计、打开的文件和端口</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/ports.png" alt="按端口搜索"><br><sub><b>端口</b>：输入 <code>:3000</code>，找到正在监听该端口的进程</sub></td>
    <td width="50%"><img src="docs/images/menubar.png" alt="菜单栏面板"><br><sub><b>菜单栏</b>：实时概览和占用最高的进程</sub></td>
  <tr>
    <td width="50%"><img src="docs/images/settings.png" alt="设置页的外观"><br><sub><b>设置</b>：外观跟随系统或固定浅色 / 深色，强调色可选</sub></td>
    <td width="50%"><img src="docs/images/about.png" alt="关于页"><br><sub><b>关于</b>：版本号、检查更新，以及仓库、问题反馈和许可证</sub></td>
  </tr>
</table>

## 诚实的数据

macOS 只允许普通权限的应用读取自己进程的资源用量。Runvitra 不提权；其他用户的进程借助系统自带的 `top`（macOS 允许它读取所有进程）显示 CPU、内存、线程、被压缩内存和端口数。两者都读不到的照实标出。进程表里用符号表示（悬停可以看到原因），检查器和其他页面写出文字：

| 显示 | 含义 |
| --- | --- |
| `12.5%`、`0 B/s` | 实测值。0 就是真实的 0 |
| `…` | 等待采样：速率要两次采样才能算出 |
| 🔒 | 无权限：进程属于其他用户（例如 root、`_windowserver`），而且没有系统工具报告这一项（例如磁盘 I/O） |
| `—` | 不支持：这台 Mac 上没有可靠的公开数据来源 |

## 安装

1. 从[最新版本](https://github.com/hjxwz123/Runvitra/releases/latest)下载 `Runvitra.zip`，并用版本说明里的 SHA-256 核对。没有打标签的提交，可以在对应 [CI 运行](https://github.com/hjxwz123/Runvitra/actions)的 `Runvitra-app` 构件里下载。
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
swift test   # 只包含 RunvitraCore：CPU 差值、分组、搜索排序、端口、历史、CSV、版本比较……
```

## 快捷键

| 按键 | 作用 |
| --- | --- |
| <kbd>⌘1</kbd> … <kbd>⌘7</kbd> | 切换页面（⌘7 关于） |
| <kbd>⌘,</kbd> | 设置 |
| <kbd>⌘F</kbd> | 搜索 |
| <kbd>⌘N</kbd> | 运行新任务 |
| <kbd>⌘E</kbd> / <kbd>⌥⌘E</kbd> | 退出 / 强制退出（会确认） |
| <kbd>⌘I</kbd> | 显示或隐藏检查器 |
| <kbd>⌘W</kbd> | 关闭窗口，Runvitra 留在菜单栏 |
| <kbd>⌘Q</kbd> | 退出 Runvitra |
| <kbd>⌘R</kbd> | 立即刷新（暂停更新时也可用） |
| <kbd>⇧⌘S</kbd> | 把当前快照导出为 CSV |
| <kbd>⌥⌘T</kbd> | 窗口置顶 |
| <kbd>⌥⌘1</kbd> / <kbd>⌥⌘2</kbd> / <kbd>⌥⌘3</kbd> | CPU 使用率 / CPU 历史记录 / GPU 历史记录浮动窗口 |

## 风扇调节

- **性能 › 风扇**：点「自动」或「最高」立即提交。选「固定」会显示滑块，松开后提交；连续按方向键只提交最后的值。无需再点「应用」，但这不会绕过系统授权。固定、全速是一次性设置，不会随温度上升自动加速；用完请恢复系统自动。
- **管理预设 › 新建预设**：可以将各风扇设为自动、固定或曲线。联动时按每台风扇自己的最低和最高转速换算，例如 50% 是两者的中点。拖动曲线节点或通过步进按钮精调，末点固定为全速。「保存」只保存方案，不会启动调速。
- **切换**：在风扇页或菜单栏的「风扇模式」中选择预设、均衡曲线、强冷曲线或全速。「全部恢复自动」交还系统。曲线需要在「设置 › 通用」授权安装当前版本的免密码助手。有菜单栏常驻时关闭主窗口不停止曲线；睡眠、退出、失联或温度异常会尝试恢复自动并核验，不在唤醒或重启时自动接管。
- **限制**：曲线采用可识别的实时传感器中的最高温，不一定与温度图的全部传感器汇总相同。硬件读写使用未公开的 SMC 接口，部分机型不支持。曲线的保护逻辑只做过模拟验证，无法保证助手自身崩溃、被强制结束或硬件拒写时能恢复。若提示未能确认交还，请立即检查转速并恢复系统自动，不要与其他风扇工具同时使用。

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
| 风扇转速和温度 | 不需要 |
| 调节风扇 | 管理员密码，每次由 macOS 弹窗请求；随应用打包的 `runvitra-fan` 写完就退出，不常驻。开启「免密码调节风扇」后：授权一次，把 `runvitra-fan` 安装为 `/Library/PrivilegedHelperTools` 里 root 所有的 setuid 助手。它只接受风扇命令、只允许管理员账户使用。曲线模式下助手在会话期间运行；停止后可在「设置 › 通用」里移除 |
| 登录时打开 Runvitra | 不需要，macOS 可能要求在「登录项与扩展」里批准 |
| 读取「登录时打开」列表 | 「自动化 › 系统事件」，点按钮后才请求 |
| CPU / 内存提醒 | 通知权限，开启提醒时才请求 |
| 检查更新 | 网络，只访问 `api.github.com`；点按「检查更新」或开启自动检查时才连接 |

## 架构

```mermaid
flowchart LR
    subgraph Core["RunvitraCore · 可在 Linux 上编译"]
        direction TB
        M[指标引擎<br/>CPU 差值 · 速率]
        Q[分组 · 搜索 · 排序]
        H[历史 · 提醒 · CSV · 版本]
        S[安全核对<br/>PID + 启动时间]
    end
    subgraph Mac["RunvitraMac · macOS 系统接口"]
        direction TB
        P[libproc · sysctl · Mach]
        I[IOKit · Metal · SystemConfiguration]
        T[top · nettop · launchctl · NSWorkspace]
    end
    SMC["RunvitraSMC · runvitra-fan<br/>风扇与温度"]
    App["RunvitraApp<br/>SwiftUI · AppKit 表格 · Canvas"]
    Mac --> Core
    App --> Core
    App --> Mac
    SMC --> Core
```

## 测试与 CI

每次推送都会运行 [`.github/workflows/ci.yml`](.github/workflows/ci.yml)：

1. **Linux**：在 `swift:6.1` 容器里运行核心单元测试。
2. **macOS 26**（Xcode 26）：运行全部测试，包括在真实系统上的集成测试，然后构建通用二进制的 `Runvitra.app`。
3. **自检**：在 `lldb` 下以 `--ui-snapshot` 模式启动打包好的应用，由它自己逐项操作，共 100 多项检查。覆盖采样、`top` 与 `nettop` 数据、全部排序键、筛选、端口、CSV、信号、优先级、正常退出与强制退出、PID 复用保护、不经 shell 运行任务、启动项与开机启动、服务、用户、历史记录与「过去 12 小时内的应用」、Spindump 与系统诊断、风扇助手以及免密码助手的安装、使用和移除（CI 机器上用无密码 `sudo`）、页眉按钮的真实点按、关闭窗口后在后台运行再重新打开、外观切换、英文界面（没有缺少译文的文字）、设置页、检查更新、菜单栏图标、浮动窗口和 Dock 图标，并记录 Runvitra 自身在前台和后台的内存占用。
4. **截图**：每个页面、透镜、排列方式、检查器面板和设置分类都截取浅色和深色、中文和英文，另有最小窗口尺寸下的每个页面，连同 `selftest.txt` 一起上传。CI 虚拟机没有风扇，风扇页用标明「预览数据」的模拟值截图检查布局。任何一项检查失败，CI 就失败。
5. **发布**：推送 `v*` 标签时按该版本号打包，创建 GitHub Release，附上 `Runvitra.zip`、它的 SHA-256 和 `docs/releases/<标签>.md` 里的版本说明。
6. **官网**：`site/` 在 `main` 上有改动时，由 `.github/workflows/pages.yml` 发布到 GitHub Pages。

## 隐私

Runvitra 不收集统计数据，也不上传任何本机信息。唯一的网络请求是检查更新：向 `api.github.com` 查询本仓库最新的正式版本，请求里只有通用的 `User-Agent: Runvitra`，不会自动下载或安装；自动检查默认**关闭**。它运行的系统工具（`top`、`nettop`、`launchctl`、`sample`、`AssetCacheManagerUtil`，以及按需运行的 `spindump`、`sysdiagnose`）只读取本机信息，报告只保存在你选择的位置。开机启动默认**关闭**。关闭窗口后在菜单栏继续运行和后台记录默认**开启**；启用应用历史且未暂停时，关窗仍按所选速度统计。可在设置中关闭，已有的明确选择会保留。

## 目录结构

```
Sources/RunvitraCore   平台无关逻辑（Linux 和 macOS）
Sources/RunvitraMac    libproc、Mach、IOKit、top、nettop、launchd、管理员授权、NSWorkspace
Sources/RunvitraSMC    读写 SMC 的 C 代码（风扇、温度）
Sources/RunvitraFanHelper  runvitra-fan：单次调节与受监护的曲线会话
Sources/RunvitraApp    SwiftUI 应用、菜单栏、浮动窗口、CI 自检
Tests/                  核心单元测试和 macOS 集成测试
assets/logo             默认图标预览（PNG）和经典图标源文件（SVG）；scripts/logo.py --png 生成 iconset 和备选预览
docs/feature-parity.md  Windows 11 任务管理器与活动监视器功能对照
docs/releases           版本说明，每个标签一个文件
site/                   官网（静态 HTML，发布到 GitHub Pages）
```

## 许可证

[AGPL-3.0](LICENSE)

Copyright © 2026 hjxwz123

## 致谢

感谢 [LINUX DO](https://linux.do) 社区。
