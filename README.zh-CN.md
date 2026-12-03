# Windows 清理助手

> **语言：** English ([English README](README.md)) | 简体中文

一个安全、通用的 PowerShell 脚本：扫描并清理 Windows 常见垃圾与缓存，包括
浏览器/Steam 缓存、临时文件、崩溃转储、缩略图缓存、微信/QQ/剪映日志、
GPU 着色器缓存、包管理器缓存（含 conda）、更新器残留、旧版启动器版本、
系统日志与转储等。

![扫描报告](assets/scan-report.png)

若不便于手动输入命令，可直接双击 `一键清理.bat`（将其与 windows-cleanup.ps1 置于同一目录）：

* [1] 只扫描 - 查看可清理内容，不删除任何文件
* [2] 快速清理 - 删除 100% 垃圾（SAFE 项）
* [3] 深度清理 - 额外删除可再生的缓存（SAFE + ASK 项）
* [4] 管理员深度清理 - 包含系统级项目（会弹出 UAC 确认）
* [5] 整盘扫描 - 只读报告任意磁盘（需要 Python）
* [6] 系统维护 - TRIM、组件存储清理、启动项审计（需 UAC）
* [7] 体检报告 - 固态 SMART、文件过滤驱动、剩余空间（只读）
* [0] 退出

![一键菜单](assets/menu.png)
![清理前后磁盘空间对比](assets/disk-before-after.png)

所有可清理项目分为三类：

| 类别 | 含义 | 删除方式 |
| --- | --- | --- |
| SAFE | 100% 无用、可自动再生的内容 | `-Clean` |
| ASK | 可再生的但可能有用的内容 | `-Clean -Yes` |
| ADMIN | 系统级，需要管理员权限 | 管理员环境下 `-Clean -Yes` |

默认仅执行扫描，不删除任何文件。**在添加 `-Clean` 参数之前，不会删除任何内容。**

## 使用方法

```powershell
# 仅报告可清理内容（不做任何修改）
powershell -ExecutionPolicy Bypass -File windows-cleanup.ps1 -Scan

# 删除 SAFE 项（浏览器缓存、临时文件、崩溃转储、缩略图等）
powershell -ExecutionPolicy Bypass -File windows-cleanup.ps1 -Clean

# 同时删除 ASK 项（包缓存、更新器残留、回收站等）
powershell -ExecutionPolicy Bypass -File windows-cleanup.ps1 -Clean -Yes
```

系统级（ADMIN）项目需要在管理员 PowerShell 中运行：
右键点击"Windows PowerShell"或"终端"图标 → 选择"以管理员身份运行"，
然后再执行上面的命令。

## 先看清盘里有什么

`windows-cleanup.ps1` 只清理固定的常见垃圾路径。想知道某个盘**实际**被什么占满
（顶层目录大小、像缓存的目录、同款软件的多个旧版本、盘根散落的安装包、回收站
还剩什么），先跑旁边的只读扫描器：

```powershell
python scan-drive.py D:
python scan-drive.py D: --min-mb 200   # 只列出 200 MB 以上的条目
python scan-drive.py --self-check      # 校验版本号排序与回收站记录解析
```

输出包含：顶层目录大小、像缓存/日志的目录、同款软件的多个旧版本、**全盘大体积
安装包与压缩包**（程序装完一年还占着 4 GB 的安装包通常就在这里现形）、盘根散落
的大文件，以及回收站里还剩什么。扫描器只读、不删除任何文件，也不跟随目录联接
（junction）。扫描器需要
Python 3.7+；`windows-cleanup.ps1` 本身仍然只依赖系统自带的 Windows PowerShell。

## 系统维护与体检（system-tune.ps1）

`system-tune.ps1` 负责所有“不是垃圾”的维护动作：

```powershell
# 只读体检：固态 SMART、TRIM 状态、文件过滤驱动、存储错误、启动项、空间与内存
powershell -ExecutionPolicy Bypass -File system-tune.ps1 -Report

# 管理员维护（菜单 [6]）：垃圾清理、两个分区 ReTrim、DISM 组件存储清理、
# 关闭快速启动、按需调整页面文件
powershell -ExecutionPolicy Bypass -File system-tune.ps1 -Apply
```

`-Apply` 需要管理员权限，内部直接复用 `windows-cleanup.ps1 -Clean -Yes`，
不重复实现删除逻辑；不会碰用户数据、驱动、安全软件、反作弊或系统服务。
页面文件大小在下次重启后生效。

这份体检报告也是排查“磁盘为什么 100%”最快的入口：它会列出固态温度、磨损度、
每个 I/O 都要经过的文件过滤驱动，以及最近的 `stornvme` / `disk` 错误。

## 清理内容

* SAFE：用户临时文件、Squirrel/Electron 安装器临时目录（更新早已装完、
  却一直留着的 `.nupkg` + `app.7z`）、浏览器缓存（Edge / Chrome / Brave /
  Firefox）、Steam 内置浏览器缓存、崩溃转储、缩略图缓存、WebCache、
  MATLAB ServiceHost 旧版本、微信/QQ 日志与崩溃信息、剪映运行时缓存、
  NVIDIA / DirectX 着色器缓存、用户级错误报告（WER）、QQ频道 / 网易直播伴侣
  （日志、网页缓存、媒体 SDK 日志）/ 汽水音乐 / Riot 客户端 / CNKI E-Study /
  Epic 启动器 / 微信 webview profile 缓存。
* ASK：uv / npm / pip / Unity / cargo / Gradle 缓存、Hugging Face 与 Ollama
  模型权重、WPS 文档崩溃恢复点、conda 包缓存（自动调用
  `conda clean --all`）、游戏 scratch 缓存、微信内置浏览器缓存与小程序
  插件包（检测到微信进程运行时自动跳过）、WPS 插件组件、浏览器
  Service Worker 数据、更新器残留安装包（含抖音 app_shell_cache）、
  旧版启动器版本、QQ 自带 Chromium 旧版本、夸克网盘更新器残留、回收站。
* ADMIN：Windows 临时文件、Windows 更新下载缓存、CBS 日志、系统错误报告
  （WER）、Visual Studio 安装包缓存、系统 Package Cache、Logitech G HUB
  缓存、天美游戏更新包残留、小米小爱服务缓存、Windows 更新回滚残留
  （LastGood.Tmp）。内核/内存转储（Minidump / MEMORY.DMP 等）刻意
  不清理：它们是蓝屏/卡死后唯一的现场证据。

## 安全设计

* 浏览器与 Steam 缓存按固定目录名精确匹配（Cache、Code Cache、GPUCache 等），
  不触碰书签、密码、Cookie、历史记录与本地存储。
* 聊天数据零接触：微信/QQ 只清理 log、crashinfo 与缓存目录，
  FileStorage、xwechat_files 等聊天记录目录不在清理范围。
* 微信内嵌浏览器运行时只清 HTTP 缓存与小程序插件包；radium 的 users、
  web、mmkv、locales 等引擎与会话数据一律不碰，且微信运行时（含
  WeChatAppEx 进程）会自动跳过相关项，避免表情搜索/内置浏览器/小程序
  渲染空白、需重启微信才恢复。
* 临时目录与系统日志（Temp、CBS、WER、Minidump 等）只清空内容、保留目录本身。
* conda 包缓存通过 `conda clean --all` 清理，找不到 conda 时自动跳过，
  不直接删除目录。
* 被程序占用的文件自动跳过并给出提示；关闭相应程序后重新运行即可。
* 若目录因只读属性或 ACL 不给 DELETE 权限而删不掉（部分软件装旧版本时就是这样），
  脚本会退化为逐个文件删除并清除只读位，整个过程仍然不会进入目录联接的目标。

## 刻意不清理的内容

下面这些在体积报告里很像垃圾，但属于功能数据，脚本一律不碰，确认取舍后再手工处理：

* `C:\Windows\WinSxS`（组件存储）：交给 DISM；清理后会丢失已装更新的回滚数据。
* 应用内容库：Autodesk Revit/CAD 的样板与族库、Adobe Camera Raw 配置、NVIDIA NGX
  （DLSS 模型）。删掉后相应功能失效，需重装应用或驱动才能恢复。
* 驱动厂商留下的驱动备份与驱动安装包：用于回滚驱动。
* 内核/内存转储（Minidump、LiveKernelReports、MEMORY.DMP）：蓝屏与卡死唯一的现场证据。
* `pagefile.sys` / `swapfile.sys`、聊天记录与收发文件、项目资料、游戏本体与源码。
* `conda clean` 报告为"使用中"的包：它们被硬链接进各环境，删目录会破坏环境。
* 因所属程序正在运行而跳过的项目（微信、Steam、浏览器等）。

## 说明

* 支持 Windows 10 / 11，兼容 Windows PowerShell 5.1 和 PowerShell 7+。
* 仅使用环境变量，未对用户名进行硬编码，可适配任意用户环境。
* 删除的文件不会进入回收站（回收站本身的清空除外）。
* 删除 GPU 着色器缓存（NVIDIA DXCache/GLCache、D3DSCache）后，首次启动游戏
  需要重新编译着色器，加载稍慢属正常现象。
* 删除系统 Package Cache / VS 安装包缓存后，部分程序在修复或卸载时需要
  重新下载安装器。
* 删除 ASK 档的模型权重（Hugging Face、Ollama）与 WPS 恢复点不可逆：
  模型要重新下载，WPS 会丢失未保存文档的恢复机会。

## 许可证

本项目基于 [MIT 许可证](LICENSE) 发布。
