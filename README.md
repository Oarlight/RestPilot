<div align="center">
  <img src="Resources/AppIcon.png" width="128" height="128" alt="RestPilot app icon">
  <h1>RestPilot</h1>
  <p>一个完全本地运行的 macOS 菜单栏休息助手。</p>
</div>

RestPilot 通过眼睛休息、站立休息和喝水提醒帮你建立更健康的工作节奏。它不需要账号、网络或云服务，所有设置和运行状态都保存在本机。

## 主要功能

- 眼睛休息与站立休息组合计划，支持多显示器全屏提示与柔和淡入淡出
- 独立喝水提醒：可自定义每日饮水总量（ml）与常用水杯，临近护眼/站立休息时自动顺路合并提示，避免连环打断；菜单栏支持一键选杯或临时输入任意毫升，达成每日目标后当天静默
- 菜单栏倒计时、暂停、重置和手动开始休息/喝水
- 自动休息可延后；跳过的护眼与站立休息按时长累计为当天欠账，欠账多时下一次休息适度延长、跳过需稍等
- 可编辑提示文字、导入图片并选择内置背景
- 锁屏、睡眠和长时间无操作时自动暂停（休息与喝水同步暂停）
- 浅色与深色暖纸外观，清晰区分护眼、站立与饮水语义色
- 可选开机启动和休息结束提示音

## 安装

从 [GitHub Releases](https://github.com/Oarlight/RestPilot/releases/latest) 下载 Universal DMG 或 App ZIP。安装包同时支持 Apple Silicon 与 Intel Mac。

打开 DMG 后将 RestPilot 拖入“应用程序”文件夹；使用 ZIP 时，解压后移动 `RestPilot.app` 即可。

RestPilot 没有 Developer ID 签名和 Apple 公证。首次运行时，请右键点击 RestPilot 并选择“打开”；如果仍被系统拦截，可前往“系统设置 → 隐私与安全性”选择“仍要打开”。

## 系统要求

- macOS 13 Ventura 或更高版本
- Swift 6.0 兼容工具链

项目仅使用 SwiftUI、AppKit、ServiceManagement 等系统框架，没有第三方运行时依赖。

## 构建与运行

```bash
swift test
zsh scripts/build-app.sh
open outputs/RestPilot.app
```

构建脚本会在 `outputs/RestPilot.app` 生成当前 Mac 架构的本地应用，并使用 ad-hoc 签名封装完整资源。该签名仅提供包完整性，不使用 Developer ID，也不会执行 Apple 公证或配置自动更新。

应用图标由 `Resources/AppIconArtwork.png` 渲染而来，修改画稿后重新生成 iconset 与 icns：

```bash
zsh scripts/build-icon.sh
```

生成 Universal Release 安装包：

```bash
zsh scripts/package-release.sh v0.1.0
```

产物包含 DMG、App ZIP 和 `SHA256SUMS.txt`，输出到 `outputs/release/v0.1.0/`。

## 持续集成与发布

- **CI**：推送到 `main` 或提交 Pull Request 时，GitHub Actions 会运行测试并构建应用包。
- **自动发布**：推送 `v*` 标签后，会自动运行测试、打包 Universal 安装包并创建 GitHub Release。
- **只打包不发布**：在 Actions 页面手动运行 Release 工作流，产物保留为 artifact。

发布新版本的步骤：

1. 修改 `Resources/Info.plist` 里的 `CFBundleShortVersionString` 和 `CFBundleVersion` 并提交。
2. 打同名标签并推送，例如版本号是 `0.1.0` 时：

```bash
git tag v0.1.0
git push origin v0.1.0
```

标签与 `Info.plist` 版本号不一致时，打包会直接失败。

## 隐私

RestPilot 不会发起网络请求，不包含分析 SDK，也不收集使用数据。你导入的背景和提示图片只保存在本机。

## 项目结构

```text
Sources/RestPilot/   应用源码
Tests/               日程、交互与视觉回归测试
Resources/           应用图标和内置背景
scripts/             本地 .app 构建与发布打包脚本
.github/workflows/    CI 与自动发布工作流
```

## 许可证

源代码和仓库内自带的图像资源均在 [MIT License](LICENSE) 下发布。
