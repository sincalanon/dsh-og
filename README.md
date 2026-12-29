<p align="center">
  <img src="docs/assets/brand/logo-circle-512.png" width="128" alt="DSH Go 标志">
</p>

<h1 align="center">DSH Go · Windows 桌面版</h1>

<p align="center">
  在 Windows 上用原生界面驱动 DeepSeek Harness（DSH）和 Claude Code、Codex 等编码 Agent，<br>
  自带 Node 22 与加密局域网网关，装好即用，手机也能扫码接入同一台电脑。
</p>

<p align="center">
  <a href="https://github.com/sincalanon/dsh-og/releases/latest"><img alt="Windows x64" src="https://img.shields.io/badge/Windows-10%20%2F%2011%20x64-4B67B4?style=flat-square&logo=windows&logoColor=white&labelColor=2B3245"></a>
  <a href="https://github.com/sincalanon/dsh-og/releases/latest"><img alt="Android 8+" src="https://img.shields.io/badge/Android-8%2B-4B67B4?style=flat-square&logo=android&logoColor=white&labelColor=2B3245"></a>
  <a href="LICENSE"><img alt="许可证 AGPL-3.0" src="https://img.shields.io/badge/%E8%AE%B8%E5%8F%AF%E8%AF%81-AGPL--3.0-4B67B4?style=flat-square&labelColor=2B3245"></a>
  <a href="https://github.com/sincalanon/dsh-og/issues"><img alt="问题反馈" src="https://img.shields.io/badge/%E9%97%AE%E9%A2%98%E5%8F%8D%E9%A6%88-Issues-4B67B4?style=flat-square&logo=github&logoColor=white&labelColor=2B3245"></a>
</p>

<a id="download"></a>
<p align="center">
  <a href="https://github.com/sincalanon/dsh-og/releases/latest"><img alt="下载 Windows 安装包" src="https://img.shields.io/badge/GitHub%20Releases-%E4%B8%8B%E8%BD%BD%20Windows%20%E5%AE%89%E8%A3%85%E5%8C%85-4B67B4?style=for-the-badge&logo=windows&logoColor=white&labelColor=2B3245"></a>&emsp;<a href="https://github.com/sincalanon/dsh-og/stargazers"><img alt="GitHub Star 数" src="https://img.shields.io/github/stars/sincalanon/dsh-og?style=for-the-badge&logo=github&label=Star&color=4B67B4&labelColor=2B3245"></a>
</p>

<p align="center">
  <img src="docs/assets/windows-desktop-zh.webp" width="100%" alt="DSH Go Windows 桌面版：左侧对话、蜂巢、设备、Agent 导航和会话列表，右侧新对话页与快捷任务、桌宠 Deepy">
</p>

## Windows 版能做什么

- **一个窗口管所有 Agent**：内置 DSH 对话，也能一键安装并切换到本机的 Claude Code、Codex、Antigravity、Gemini CLI、OpenCode、Qwen Code、Goose、Pi 以及自定义 ACP。在**模型渠道**里填一次 API Key，兼容的后端共用。
- **原生对话体验**：选工作区（如「在 xxx 中」）、切换 Agent、模式和改动范围，干活中途随时插话或排队；流式交互卡片、HTML 小应用、语音输入都在。
- **会话管理**：左侧按「全部 / 运行中 / 待确认 / 未读」筛选，`Ctrl K` 全文搜索对话；支持全文搜索的主机连聊天内容也一起搜。
- **蜂巢**：把这台电脑、其他电脑和手机上的 Agent 放进同一张图，拉房间分工协作或各自作答，需要拍板的命令统一收口到**等你决定**。
- **设备**：电脑自带加密局域网网关，手机扫码即可配对，把这台 Windows 当作手机的远程主机。
- **插件、连接器和 MCP**：内置插件市场，支持飞书、企业微信、钉钉、Notion、Linear 等连接器和自定义 MCP 服务器（可从 Codex / Claude Code 导入）。
- **桌宠和主题**：Deepy 干活时敲代码、做完翻跟头、闲下来打盹；六套主题色可选。

## 安装

1. 打开 [Releases](https://github.com/sincalanon/dsh-og/releases/latest)，下载 `dsh-go-windows-x64-*-setup.exe`（一键安装，装到当前用户目录，无需管理员权限）；不想安装可以下 `dsh-go-windows-x64-*.zip`，解压后运行 `dsh_go.exe`。
2. 首次打开按向导走：**这台电脑**（检测并安装 DSH / Claude Code / Codex 等 Agent）→ **偏好** → **手机**（可跳过）→ **开始**。
3. 系统要求：Windows 10 1809 及以上 / Windows 11，x64。安装包自带 Node 22 和 VC++ 运行库。

> **左下角为什么显示「没有设备在线」？** 左下角是这台电脑的网关状态：上面是电脑名，下面统计的是**已配对、且当前在线的其他设备**（手机或另一台电脑），不是这台电脑自己。圆点灰色只表示还没有设备连进来，本机 Agent 照常可用（对话顶部「已连接 · 这台电脑」才是本机状态）。到 **设备** 页用手机 DSH Go 扫码配对后，这里会变成「N 台设备在线」。

## 其他平台

- **Android（8.0+）**：Releases 里的 `arm64` APK，内置 DSH 引擎，可本机运行或连这台电脑。
- iOS、鸿蒙、macOS、Linux 的构建方式保留在源码中，见 [docs/design/desktop.md](docs/design/desktop.md)、[app/ios/README.md](app/ios/README.md)、[app/ohos/README.md](app/ohos/README.md)。

<details>
<summary><b>从源码构建 Windows 安装包</b></summary>
<br>

需要 Flutter 3.47.7、Visual Studio 2022（含「使用 C++ 的桌面开发」）、Python 3 和 Inno Setup 6：

```powershell
git clone https://github.com/sincalanon/dsh-og.git; cd dsh-og
cd app; flutter pub get --enforce-lockfile; cd ..
./tooling/build-desktop.ps1 -Out dist
```

产物在 `dist/`：`dsh-go-windows-x64-<版本>-setup.exe` 和便携 zip。也可以在 GitHub Actions 里手动运行 **Build installers** 工作流，同时产出 Windows 安装包和 Android APK。

</details>

<details>
<summary><b>常见问题</b></summary>
<br>

- **是 DeepSeek 官方出的吗？收费吗？** 不是。这是免费开源的社区客户端，基于 [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness)；模型请求直连你自己配的提供方，按提供方计费。
- **一定要装 DSH 吗？** 不用。向导里装任意一个 Agent 就能开始，也可以之后在 **Agent** 页再装。
- **隐私怎么处理？** 模型请求只发给你自己配的提供方；匿名统计可在 **设置 › 隐私与分享** 关闭，绝不含对话、提示词、密钥或文件。

</details>

## 隐私与风险提示

AI 回答和工具执行可能出错，也可能被网页或文件里的内容误导；Agent 的命令会动到真实文件。重要资料请先备份，需要拍板的操作请在「等你决定」里确认。软件按「现状」提供，无担保条款见 [LICENSE](LICENSE)。

## 品牌标志

<p align="center">
  <img src="docs/assets/brand/logo-app-icon.webp" width="220" alt="圆形应用图标：微笑的渐变鲸鱼">&emsp;
  <img src="docs/assets/brand/logo-fullbody.webp" width="220" alt="主标志：跃起的电路纹鲸鱼">
</p>
<p align="center">
  <img src="docs/assets/brand/logo-banner.webp" width="520" alt="横幅标志：彩色流线鲸鱼侧影">
</p>
<p align="center"><sub>应用图标 · 主标志 · 横幅标志（原图见 <a href="docs/assets/brand">docs/assets/brand</a>）</sub></p>

## 授权与致谢

- **代码许可**：主体采用 [AGPL-3.0](LICENSE)，`sdk/` 和 `examples/` 采用 **MIT**，第三方声明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
- **标志**：本仓库使用的鲸鱼标志在 [docs/assets/brand](docs/assets/brand)，见下方「品牌标志」。
- **上游**：本项目复刻自 [ccch1mneyyy/dsh-Go](https://github.com/ccch1mneyyy/dsh-Go)，感谢原作者 [ccch1mneyyy](https://github.com/ccch1mneyyy)；另致谢 [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness)、[ds-harness-remote](https://github.com/liguobao/ds-harness-remote)。
- 问题和建议请提到 [Issues](https://github.com/sincalanon/dsh-og/issues)。

<p align="center"><sub>本项目是社区开发的非官方客户端，与 DeepSeek 没有关联，也不代表 DeepSeek。</sub></p>
