<!--
  简体中文：docs/index.md（英文规范文本）的翻译。docs/zh/index.html 以 mifi-forge 的界面风格排版本文
  （三个页面共用 assets/site.css 和 assets/site.js）；两者一起修改，并与英文页面保持同步。图片位于
  docs/assets/，均为演示数据截图（后缀 -zh）：绝不使用真实设备的截图。
-->

# mifi-forge

**为廉价 MSM8916 4G MiFi 随身热点带来更好的网页界面和真正的控制功能，无需更换原厂固件。**

手机优先的网页界面、短信、精确的电池页面、已连接设备的访问控制，以及 v0.2.0 新增的 Wi-Fi 中继。
无需刷机，一条命令即可撤销。

标签：原厂 Android 4.4 固件，无需刷机 · MF800 / MSM8916 · 新功能：Wi-Fi 中继 · GPL-3.0

语言：[English](../index.html) · [Português (Brasil)](../pt-br/index.html) · **中文**

## 安装

在装有 `adb` 和 `curl` 的 Linux 或 macOS 电脑上，通过 USB 运行一条命令：

```sh
git clone https://github.com/moacyrricardo/mifi-forge.git
cd mifi-forge
./install.sh --reboot
```

然后打开 **http://192.168.100.1/**，使用管理员密码登录。发布版本：
[GitHub Releases](https://github.com/moacyrricardo/mifi-forge/releases)。撤销：`./uninstall.sh`。

主图（演示数据，assets/uplink-connected-crop-zh.png）：上网来源页面，正在中继名为 “HomeNet” 的网络。

## 功能

*原厂面板缺少的功能，就在您现有的固件上。*

- **为手机设计的界面** — 手机上是底部标签栏，电脑上是侧边栏。浅色和深色主题，支持 English、
  Português (Brasil) 和中文。Wi-Fi 设置保存后会回读确认。
- **已连接设备** — 实时列表、昵称、断开连接、阻止和白名单。您正在使用的设备不会把自己锁在外面。
- **短信** — 按会话显示的收件箱和未读角标；发送和回复都经网络确认，重试时绝不重复发送。
- **电池** — 精确百分比、充电状态、功耗、剩余时间估算和 24 小时图表。
- **Wi-Fi 中继**（新）— 连接一个 2.4 GHz Wi-Fi 网络并通过热点共享。三种模式：*仅 4G*、*仅 Wi-Fi*、
  *Wi-Fi，4G 备用*，并有看门狗在需要时切回 4G。
- **一条命令撤销** — 无需刷机；`/data` 之外唯一的改动是启动脚本中一行受保护的代码，修改前会先备份。
  `./uninstall.sh` 即可恢复原厂状态。

截图（演示数据）：概览（浅色）、概览（深色）、白名单模式下的已连接设备。

## 工作原理

*与厂商应用并存，而不是取代它。*

**与厂商应用并存**
- 原厂应用继续负责 `/ajax`、4G 看门狗、指示灯、复位键和 OTA 升级。
- 启动钩子在每次开机、应用恢复其自带界面后重新应用新界面。
- **nui-api** 是运行在 `192.168.100.1:8088` 上的小型 root busybox CGI（仅限局域网，使用相同的管理员
  密码），提供短信、电池、访问控制和中继功能。

**中继的数据路径**
路径：手机 → 热点（`wlan0`，原厂 `hostapd`）→ MiFi（NAT、独立路由表）→ 家庭 Wi-Fi（`wlan1`，
客户端）→ 互联网，4G 作为备用。
- 一个 2.4 GHz 射频同时承担两项工作：热点会切换到家庭网络的信道。
- 安装时在您的电脑上修补厂商应用，使其在中继占用射频时让出控制。`/system` 中的原文件保持不变。
- 看门狗每 5 秒检测一次上游网络并重新连接，在 *Wi-Fi，4G 备用* 模式下切回 4G。
- 上游网络被视为不可信：其中的任何设备都无法主动连接热点。

## 实测

*一台设备，一个地点* — MF800-V2.4 · 一部手机连接热点 · 一台 2.4 GHz 家用路由器。

| 项目 | 结果 |
|---|---|
| 经中继的测速 | 下行 **13 Mbps** · 上行 **25 Mbps** · 空闲延迟 **11 ms** |
| 热点启用 802.11n/WMM 之前 | 约 1.5 Mbps |
| 中继时的持续运行时间 | **> 2 天**，未重启 |
| 加入一个网络 | 约 **20 秒**完成 |

实际速度取决于上游信号和信道；信号低于 −70 dBm 时页面会提醒。

## 分步安装

1. **准备工具。** `adb` 和 `curl`。中继功能还需要 JDK 17+、`openssl` 和 `python3`；缺少它们时会跳过
   中继，其余部分照常安装。
   ```sh
   sudo apt install adb curl openjdk-17-jdk-headless openssl python3
   ```
2. **运行安装程序**，用 USB 连接热点。安装程序会自行开启 USB 调试、检查设备，发现任何不符就会停止。
   可选方式（页面上可切换）：
   ```sh
   ./install.sh --reboot                # 全部
   ./install.sh --reboot --no-repeater  # 不含 Wi-Fi 中继
   ./install.sh --no-sms                # 不含短信组件
   ```
3. **打开 http://192.168.100.1/**，使用管理员密码登录。如果显示的是旧页面，请强制刷新。
4. **可选：连接一个 Wi-Fi 网络。** *上网来源* → *扫描* → *隐藏网络…*，输入名称和密码，然后点
   *加入并重启 Wi-Fi*。完整指南（英文）：
   [docs/repeater.md](https://github.com/moacyrricardo/mifi-forge/blob/main/docs/repeater.md)。

## 目前进展

已在一台插有可用 SIM 卡的 MF800-V2.4 上测试。同系列的其他主板（UZ801、UFI001C、UF896、H807）应该
可用，但尚未试过。

- ✓ 新界面，重启后保持
- ✓ 短信收发，防止重复发送
- ✓ 电池页面，实时读数和记录
- ✓ 断开 / 阻止 / 取消阻止，白名单
- ✓ `install.sh` 升级，包括中继的完整升级流程
- ✓ 中继：已连接家庭网络，运行超过 2 天，有手机通过它上网
- ✓ 中继：Wi-Fi 指示灯亮起，电池供电下可用
- ☐ 中继：切回 4G（测试期间 SIM 卡没有流量）
- ☐ 中继：上游隔离探测、子网冲突时迁移地址、防火墙守护争用
- ☐ 中继：中继时按复位键、电池供电下连续运行数小时
- ☐ `uninstall.sh` 完整流程；在从未改动过的设备上运行 `install.sh`
- ☐ 同系列的其他主板

图例：✓ 已在设备上验证 · ☐ 尚未在硬件上验证。

## 页脚

**mifi-forge**：用您现有的 MiFi 打造一台更好的 MiFi。非官方项目；设备是您的，风险也由您承担。

[GitHub](https://github.com/moacyrricardo/mifi-forge) ·
[发布版本](https://github.com/moacyrricardo/mifi-forge/releases) ·
[中继指南](https://github.com/moacyrricardo/mifi-forge/blob/main/docs/repeater.md) ·
[工作原理](https://github.com/moacyrricardo/mifi-forge/blob/main/docs/architecture.md) ·
[Spec 001：Wi-Fi 中继](https://github.com/moacyrricardo/mifi-forge/blob/main/specs/001-done-wifi-repeater.md) ·
[致谢](https://github.com/moacyrricardo/mifi-forge#prior-work-and-credits) ·
[报告问题](https://github.com/moacyrricardo/mifi-forge/issues) ·
[GPL-3.0](https://github.com/moacyrricardo/mifi-forge/blob/main/LICENSE)
