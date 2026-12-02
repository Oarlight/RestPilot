<div align="center">
  <img src="Resources/AppIcon.png" width="108" height="108" alt="RestPilot 图标" />
  <h1>RestPilot</h1>
  <p>安静、纯本地的 macOS 菜单栏休息与喝水提醒助手。</p>
  <p>
    <a href="https://github.com/Oarlight/RestPilot/releases/latest"><img src="https://img.shields.io/github/v/release/Oarlight/RestPilot?style=flat-square&color=DF6A34" alt="最新版本" /></a>
    <img src="https://img.shields.io/badge/macOS-13%2B%20Universal-333333?style=flat-square" alt="macOS 13+ Universal" />
    <a href="LICENSE"><img src="https://img.shields.io/github/license/Oarlight/RestPilot?style=flat-square" alt="MIT License" /></a>
  </p>
  <p>
    <strong><a href="https://github.com/Oarlight/RestPilot/releases/latest">下载最新安装包 (.dmg)</a></strong>
    &nbsp;·&nbsp;
    <a href="README.md">English</a> | 简体中文
  </p>
</div>

<p align="center">
  <img src="docs/screenshots/water-overlay.jpg" width="49%" alt="独立喝水全屏与自定义毫升输入" />
  <img src="docs/screenshots/eye-overlay-dark.jpg" width="49%" alt="深色柔雾护眼全屏" />
</p>

<table>
  <tr>
    <td align="center" width="44%">
      <img src="docs/screenshots/menu-popover.png" width="260" alt="菜单栏弹窗" />
    </td>
    <td align="center" width="56%">
      <img src="docs/screenshots/pre-break-notice.png" width="380" alt="15 秒顶部轻预告" />
      <br /><br />
      <sub>全屏前 15 秒顶部轻预告，不抢键盘焦点，可随时延后或跳过。</sub>
    </td>
  </tr>
</table>

## 特点

- **柔和不突兀的全屏休息** — 默认桌面实时毛玻璃，顺着当前屏幕亮度柔和过渡（不刺眼、不死黑），并带 15 秒顶部轻预告。
- **真正独立的喝水提醒** — 独立全屏强感知，自动与护眼/站立错峰防连弹；支持常用水杯一键记账、回车确认和旁边直接输入任意毫升。
- **贴合直觉的锁屏与离开逻辑** — 休息中锁屏继续自然走完；工作中短离开自动重置新一轮计时，午休等长离场（≥ 30 分钟）自动清零旧欠账。
- **克制的休息欠账** — 忙时跳过的时长会在不忙时适度多休一点补足，随时可直接延后或跳过，不强锁。
- **纯本地原生** — 仅使用 SwiftUI 与 AppKit，零账号、零联网、零第三方依赖。

## 下载与安装

**Homebrew：**

```bash
brew install --cask oarlight/tap/restpilot
```

**或直接下载安装包：**

1. 前往 [**GitHub Releases**](https://github.com/Oarlight/RestPilot/releases/latest) 下载 **`RestPilot-v*-macos-universal.dmg`**（Apple Silicon & Intel 通用）。
2. 打开 DMG，将 **RestPilot** 拖入「应用程序」文件夹即可直接运行。

> [!NOTE]
> 应用未做 Apple 商业公证，首次打开若被系统拦截，在终端执行一行命令即可放行：
> ```bash
> xattr -cr /Applications/RestPilot.app
> ```
> 或前往「系统设置 → 隐私与安全性」点击「仍要打开」。

<details>
<summary><strong>从源码构建（开发者）</strong></summary>

需要 macOS 13+ 与 Swift 6.0+ 工具链：

```bash
swift test
zsh scripts/build-app.sh
open outputs/RestPilot.app
```

</details>

## 隐私与许可

所有设置、饮水记录与自定义图片只保存在你的 Mac 本地，应用不会发起任何网络请求。

基于 [MIT License](LICENSE) 开源。
