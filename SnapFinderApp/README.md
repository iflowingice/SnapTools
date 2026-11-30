# SnapFinderApp 使用说明

**SnapFinderApp** 是一款高仿原生 macOS Finder 风格的**置顶多标签文件窗（纯菜单栏轻应用）**，无需关闭系统安全保护（SIP），也不修改任何系统文件。

## 核心功能

1. **顶部菜单栏轻应用**：
   - 隐藏底部 Dock 图标，仅在屏幕右上角系统菜单栏显示 📁 图标。
   - **左键单击**：一键切换显示 / 隐藏窗口；点窗口左上角红叉只隐藏到后台，保留全部标签页和状态。
   - **右键单击**：可切换显隐，或彻底退出 SnapFinder。
2. **📌 置顶 + 🔒 锁位置**：
   - 点「**置顶**」让窗口始终浮在所有软件最上层。
   - 点「**锁位置**」彻底锁死窗口位置与大小（鼠标拖不动，防误碰）；解锁后可自由移动并自动记住位置。
3. **原生 Finder 体验**：
   - 左侧毛玻璃「个人收藏」+ 自定义「常用文件夹」；顶部 `< >` 历史导航；平铺多标签页（`⌘T` 新建，重启自动恢复）；列表（`名称 | 修改日期 | 大小 | 种类` 点击排序）与缩略图网格双视图；支持直接拖拽文件到设计软件。

## 安装位置与开机自启

- **已安装位置**：`/Applications/SnapFinderApp.app`
- **开机自启配置文件**：`~/Library/LaunchAgents/com.flowingice.SnapFinderApp.plist`
- 如需**取消开机自启**，删除上述 plist 文件即可（或在终端运行 `launchctl bootout gui/$(id -u) ~/Library/LaunchAgents/com.flowingice.SnapFinderApp.plist && rm ~/Library/LaunchAgents/com.flowingice.SnapFinderApp.plist`）。

## 开发者二次更新

修改源码后，运行 `./build_app.sh` 重新编译，再拷贝覆盖 `/Applications/SnapFinderApp.app` 即可。
