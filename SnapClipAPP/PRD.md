# SnapClipAPP 产品需求文档（PRD）

> **产品名称**：SnapClip（备份目录：`SnapClipAPP`）  
> **平台与形态**：macOS 12+ 原生顶部菜单栏极简截屏轻应用（Swift + AppKit，零系统侵入）  
> **当前版本**：v1.0（Bundle ID：`com.flowingice.snapclip`，已安装于 `/Applications/SnapClip.app`）  
> **文档日期**：2026-11-30  

---

## 1. 产品概述

### 1.1 产品定位
**SnapClip** 是一款专为 macOS 高频截图用户（设计师、产品、开发者等）打造的**顶部菜单栏「一键截屏直入剪贴板」极简工具**。它不产生冗余桌面截图文件、不占用底部 Dock 栏，只需左键单击顶部菜单栏图标即可呼出系统原生交互式截图准星，框选或选窗后画面直接进入剪贴板，随时 `⌘V` 粘贴到微信、Figma、文档或聊天工具中。

### 1.2 核心痛点与解决思路
| 痛点 | macOS 原生方式局限 | SnapClip 解决方案 |
| :--- | :--- | :--- |
| 记不住复杂组合快捷键 | 系统自带“截图到剪贴板”需要按 `⌃⇧⌘4` 四个键，单手难按、极易忘 | 顶部菜单栏常驻图标，**左键单击一下**直接开截，零记忆成本 |
| 截完图桌面堆满临时文件 | 默认 `⇧⌘4` 会把每张临时截图存到桌面，事后还要手动清理 | 调用原生 `/usr/sbin/screencapture -ic`，截图**只进剪贴板、不落盘** |
| 截取悬停菜单/气泡来不及点 | 直接截图无法捕获需要鼠标悬停或展开的下拉菜单 | 右键菜单内置 **「延时 3 秒截图（进剪贴板）」**，留足准备时间 |
| 菜单栏图标千篇一律 | 多数工具图标固定，难以与个人菜单栏审美统一 | 支持**一键更换自定义图标**（自动适配浅/深色菜单栏），也可随时一键恢复 |
| 后台常驻占用底部 Dock | 普通 App 常驻会占 Dock 和 `⌘Tab` 列表 | 纯顶部菜单栏轻应用（`LSUIElement = true` + `.accessory`），彻底隐身后台 |

### 1.3 核心设计原则
1. **极简无打扰**：无主窗口、无弹窗广告、无多余设置面板，点完即截、截完即粘贴。
2. **安全零侵入**：完全基于原生 AppKit 与系统自带 `/usr/sbin/screencapture` 命令，不修改系统文件、不要求关闭 SIP。
3. **原生视觉融合**：所有菜单栏图标均按 Template 模板图渲染，自动跟随 macOS 浅色/深色壁纸与菜单栏反色。

---

## 2. 产品架构与交互流程

```mermaid
flowchart LR
    Tray["顶部菜单栏 SnapClip 图标<br/>(悬停提示操作说明)"] -->|左键单击| CapNow["立即截图<br/>screencapture -ic"]
    Tray -->|右键单击| Menu["右键功能菜单"]
    Menu --> CapNow2["区域 / 窗口截图（进剪贴板）<br/>screencapture -ic"]
    Menu --> CapDelay["延时 3 秒截图（进剪贴板）<br/>screencapture -ic -T 3"]
    Menu --> PickIcon["更换自定义图标…<br/>(NSOpenPanel 选图)"]
    Menu --> ResetIcon["恢复相机图标"]
    Menu --> Quit["退出 SnapClip (⌘Q)"]

    CapNow --> Guard{"防重复触发锁<br/>isCapturing"}
    CapNow2 --> Guard
    CapDelay --> Guard
    Guard -->|空闲| SysCap["后台线程调用系统原生截图<br/>框选区域 / 空格切窗口 / Esc取消"]
    SysCap --> Clip["图片写入系统剪贴板<br/>可直接 ⌘V 粘贴"]
    Guard -->|截图中| Ignore["忽略重复点击"]
```

---

## 3. 核心功能需求规格（v1.0 已实现）

### 3.1 纯顶部菜单栏轻应用形态
- **隐身后台运行**：在 `Info.plist` 中设置 `LSUIElement = true`，并在启动代码显式设置 `app.setActivationPolicy(.accessory)`，彻底隐藏底部 Dock 图标且不出现在 `⌘Tab` 应用切换列表中。
- **悬停操作提示（Tooltip）**：鼠标停留在菜单栏图标上时，自动显示两行指引文案：
  - `左键：一键截屏到剪贴板`
  - `右键：更多选项 / 更换图标`
- **左右键分离交互**：通过 `sendAction(on: [.leftMouseUp, .rightMouseUp])` 精细区分鼠标事件——左键直接截图，右键临时挂载并弹出菜单，避免干扰左键直截体验。

### 3.2 一键区域 / 窗口截图（直入剪贴板）
- **触发方式**：左键单击菜单栏图标，或右键菜单点击 **「区域 / 窗口截图（进剪贴板）」**。
- **底层机制**：在后台 `userInitiated` 并发队列调用系统原生 `/usr/sbin/screencapture -ic`：
  - **框选区域**：拖动鼠标框选屏幕任意区域，松手即复制到剪贴板。
  - **窗口截图**：进入准星状态后按 **空格键（Space）** 切换为相机图标，点击任意应用窗口即可精准截取整个窗口（含原生阴影）到剪贴板。
  - **随时取消**：按 `Esc` 键直接退出截图，不污染剪贴板。
- **防重复并发保护**：内置 `isCapturing` 状态锁，当一次截图尚未结束时再次点击会被安全忽略，防止同时拉起多个系统截图进程。

### 3.3 延时 3 秒截图（直入剪贴板）
- **触发方式**：右键菜单点击 **「延时 3 秒截图（进剪贴板）」**。
- **底层机制**：调用 `/usr/sbin/screencapture -ic -T 3`，等待 3 秒后再弹出截图准星。
- **典型场景**：用于截取下拉菜单、右键菜单、鼠标悬停 Tooltip、临时气泡提示等需要提前展开状态的界面元素。

### 3.4 菜单栏图标自定义与三级回退机制
SnapClip 具备灵活的菜单栏图标系统，所有图标均自动启用 `isTemplate = true` 以适配 macOS 浅色/深色模式：
- **更换自定义图标**：
  - 右键菜单点击 **「更换自定义图标…」**，弹出系统原生文件选择框（`NSOpenPanel`），支持选择 `png`、`jpg`、`jpeg`、`svg` 格式（推荐透明底 PNG）。
  - 选中后自动拷贝保存至 `~/.config/snapclip/custom_icon.png`，缩放为 `18 × 18 pt` 模板图并立即生效，重启后自动持久保留。
- **恢复相机图标**：
  - 右键菜单点击 **「恢复相机图标」**，删除本地 `custom_icon.png` 并将 `UserDefaults` 标记 `useCameraDefaultIcon = true`，立即切回系统自带 SF Symbols 相机取景框图标（`camera.viewfinder`）。
- **三级图标加载优先级**：
  1. **用户自定义图标**（未启用相机默认标记且 `~/.config/snapclip/custom_icon.png` 存在）：以 `18 × 18 pt` 模板图显示。
  2. **安装包内置图标**（未启用相机默认标记且 App 包内 `Resources/trayTemplate.png` / `@2x` 存在）：以 `22 × 22 pt` 模板图显示（当前安装包默认内置带框自定义剪贴图标 `trayTemplate_framed`）。
  3. **系统默认兜底图标**：使用 SF Symbols `camera.viewfinder`；若极端环境下不可用，则回退为 `📷` 文字图标。

### 3.5 安全退出
- 右键菜单点击 **「退出 SnapClip」**（菜单快捷键 `⌘Q`）即可彻底结束进程，释放全部内存。

---

## 4. 操作与按键速查表

| 操作 / 按键 | 功能说明 |
| :--- | :--- |
| **左键单击菜单栏图标** | 立即开启区域/窗口截图（完成后直接进剪贴板） |
| **右键单击菜单栏图标** | 打开功能菜单（立即截图、延时 3 秒、换图标、恢复图标、退出） |
| 截图态按 **鼠标拖拽** | 自由框选屏幕任意区域并复制到剪贴板 |
| 截图态按 **`Space`（空格）** | 切换为「单窗口精准截图」模式（点击目标窗口即可） |
| 截图态按 **`Esc`** | 取消本次截图 |
| 截图完成后 **`⌘V`** | 在任意软件中直接粘贴刚截取的图片 |

---

## 5. 技术规格、配置路径与源码结构

### 5.1 技术规格
- **开发语言与框架**：原生 Swift + Cocoa / AppKit（无第三方依赖、单文件精简实现，共 154 行核心代码）。
- **最低系统要求**：macOS 12.0+（`LSMinimumSystemVersion = 12.0`）。
- **架构与体积**：Intel (`x86_64`) + Apple Silicon (`arm64`) **双架构通用版（Universal Binary）**，适配所有 Intel 与 M 系列芯片 Mac，免装 Rosetta，内存占用极低。
- **权限依赖**：依赖 macOS 系统「屏幕录制（Screen Recording）」权限（首次截屏时由系统引导授权）。

### 5.2 本地配置与持久化路径
- **偏好设置**：`~/Library/Preferences/com.flowingice.snapclip.plist`（记录 `useCameraDefaultIcon` 图标开关及系统面板位置）。
- **自定义图标存储**：`~/.config/snapclip/custom_icon.png`。

### 5.3 备份文件夹（`SnapClipAPP`）目录结构
```text
SnapClipAPP/
├── PRD.md                            # 本产品需求文档
├── README.md                         # 通俗安装、使用与开机自启说明
├── SnapClip.app/                     # 完整可运行的 macOS 安装包（自 /Applications 备份）
├── build_app.sh                      # 一键重新编译与签名打包脚本
└── Sources/                          # 完整源码与菜单栏图标素材备份
    ├── main.swift                    # 核心源码（154 行，AppDelegate 与截图/图标逻辑）
    ├── Info.plist                    # 应用元数据（LSUIElement=true、Bundle ID 等）
    ├── trayTemplate_framed.png       # 当前打包内置图标（带框 1x）
    ├── trayTemplate_framed@2x.png    # 当前打包内置图标（带框 2x）
    ├── trayTemplate.png              # 备用无框图标（1x）
    └── trayTemplate@2x.png           # 备用无框图标（2x）
```

---

## 6. 后续迭代规划（v1.1+ 候选方向）

- **全局快捷键支持**：允许在任意软件中通过单手/双键自定义快捷键直接触发“截图进剪贴板”与“延时 3 秒截图”。
- **开机自启一键开关**：在右键菜单中内置“登录时自动启动”勾选开关（或配套标准 LaunchAgent 脚本），无需手动去系统设置添加。
- **可选“同时保存到指定文件夹”**：在右键菜单增加开关，支持按需开启“进剪贴板的同时自动留档”，并可与 SnapFinder 联动浏览。
- **截图后轻量反馈提示**：截图成功写入剪贴板后，菜单栏图标短暂闪烁勾号（✓）或轻量 HUD 提示，确认已复制成功。
