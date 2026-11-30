# SnapTools

一套极简、原生、无侵入的 **macOS 顶部菜单栏轻应用合集**，均使用原生 SwiftUI + AppKit 开发，不占底部 Dock 栏、不占 `⌘Tab` 切换列表，无需关闭 SIP 或修改系统文件。

## 包含工具

| 工具 | 简介 | 目录 |
| --- | --- | --- |
| **SnapCenter** | 一键将当前窗口居中并按自定义尺寸 / 常用预设缩放，支持按软件记住专属尺寸与多显示器 | [SnapCenterApp](./SnapCenterApp) |
| **SnapClip** | 左键单击菜单栏一键框选或选窗截屏，画面直接进剪贴板，不在桌面留垃圾文件 | [SnapClipAPP](./SnapClipAPP) |
| **SnapFinder** | 高仿原生 Finder 风格的置顶多标签文件窗，支持置顶、锁位置、拖拽文件到设计软件 | [SnapFinderApp](./SnapFinderApp) |
| **SnapTranslate** | 苹果系统离线双向划词 / 快捷键 / 截图即时翻译，浮层贴合原文正下方，免费不上传隐私 | [SnapTranslateApp](./SnapTranslateApp) |

## 本地编译

每个子目录下都包含对应的源码、使用说明（`README.md`）以及一键打包脚本（`build_app.sh`）。进入任意工具目录运行脚本即可在本地编译生成 `.app`：

```bash
cd SnapCenterApp
./build_app.sh
```

> 正式打包好的通用架构（Apple Silicon + Intel）安装包将陆续发布在右侧的 **Releases** 页面中。
