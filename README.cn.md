# BLEUnlock

[![CI](https://github.com/kriskongx/BLEUnlock/actions/workflows/test.yml/badge.svg)](https://github.com/kriskongx/BLEUnlock/actions/workflows/test.yml)
[![Release](https://img.shields.io/github/v/release/kriskongx/BLEUnlock)](https://github.com/kriskongx/BLEUnlock/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/kriskongx/BLEUnlock/total.svg)](https://github.com/kriskongx/BLEUnlock/releases)
[![macOS](https://img.shields.io/badge/macOS-12.0%2B%20Universal-blue)](#运行要求)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

[English](README.md) | **简体中文**

**BLEUnlock** 是一款原生 macOS 菜单栏工具，利用 iPhone、Apple Watch、AirPods 或其他低功耗蓝牙（BLE）设备的信号距离，在你离开工位时自动锁屏、回到工位时自动解锁或唤醒 Mac——**无需在手机端安装任何 App**。

> 本项目基于 Takeshi Sone 开源的 [ts1/BLEUnlock](https://github.com/ts1/BLEUnlock)（MIT 协议）持续演进，全面重构为原生 SwiftUI 控制中心体验，并新增自适应解锁、多层防误锁守卫、情景模式、自动化联动与应用内升级。

---

## 核心特性

### 靠近解锁与信号精度
- **自适应解锁（Watch → 密码）**：靠近时优先触发系统原生 Apple Watch 解锁，若在设定等待时间（`3–8 秒`）内未解锁则自动回退输入钥匙串密码；未检测到已监控手表时直接走密码快速通道。同时支持纯密码、仅 Apple Watch、仅唤醒不解锁模式。
- **多设备协同与单设备校准**：支持同时监控多台设备，灵活配置「任意 / 全部」解锁与锁定逻辑、设备角色（双向 / 仅解锁 / 仅锁定）、自定义别名、单设备 RSSI 偏移，以及 **2 步交互式距离校准向导**。
- **一键场景预设与 30 分钟信号波动图**：提供 **办公标准 / 居家宽松 / 高安全·仅锁屏** 一键预设；内置 `1 / 5 / 15 / 30 分钟` 实时 RSSI 曲线（叠加解锁/锁屏事件竖线标记、冻结查看与 CSV 导出）。
- **UUID 轮换同步与合盖保护**：结合 MAC 映射自动追踪 Apple 隐私轮换 UUID；笔记本合盖且无外接显示器时自动跳过解锁；密码连续失败触发防锁死熔断保护。

### 智能防误锁与情景模式
- **锁屏结果确认**：BLEUnlock 发起锁屏后会检查 macOS 会话状态。直接锁屏在 2 秒后仍未确认且条件仍满足时重试一次，4 秒内未确认会提醒并记录。屏保模式最多等 10 秒，不强制锁屏。只有确认成功后才执行对应的锁屏联动。
- **多层防误锁守卫**：支持键鼠活跃宽限期（倒计时中操作自动放弃锁屏）、演示/全屏视频防休眠断言（含进程白名单）、通话麦克风/摄像头占用检测、受信任 Wi-Fi、受信任蓝牙耳机/音频外设、受保护应用白名单（前台/运行中）以及自动锁屏生效时段。
- **锁屏前倒计时与误锁自感知**：锁屏前弹出可交互倒计时条（移动鼠标/按键或点击取消并可设冷静期）；检测到短时间内多次疑似误锁时，浮窗顶部给出轻量阈值放宽建议。
- **多条件情景模式**：按 Wi-Fi SSID、外接显示器、已连接音频/扩展坞、供电状态（电源/电池）及生效时段自动切换阈值、解锁方式与暂停策略，并支持进入场景时自动执行指定脚本。
- **媒体联动与防篡改告警**：锁屏自动暂停/恢复最多 10 款主流播放器与浏览器（Music、Apple TV、QuickTime、Spotify、VLC、Safari、Chrome、Arc、Edge、Brave），支持锁屏静音、离座非蓝牙解锁静默摄像头抓拍（内置画廊预览 + Telegram/企微/ntfy/邮件推图）、警示音、可选自动二次锁屏及离座断电告警。

### 自动化联动、备份同步与一键体检
- **多脚本引擎与 9 渠道消息推送**：支持自定义参数/环境变量、超时强杀、冷却去重与执行历史；支持 Bark、Telegram、飞书、钉钉、企业微信、PushDeer、ntfy、邮件 (SMTP，支持 HTML 卡片排版)、Webhook 推送及免打扰时段、自定义模板。
- **周汇报与 AI 智能分析**：按近 7 / 15 / 30 天汇总离座时长、解锁趋势与安全/脚本健康度，支持按周定时推送与可选 OpenAI 兼容 / Claude API 脱敏智能分析。
- **原生快捷指令（AppIntents）与 URL Scheme**：macOS 13+ 原生支持快捷指令（情景模式与脚本支持动态下拉选择），提供完整 `bleunlock://` 指令集与只读 `status.json` 输出（方便 Raycast / SketchyBar 集成）。
- **统一配置备份中心**：集成「本地 JSON 导入导出」「iCloud Drive / 本地同步目录自动备份」与「WebDAV 云端加密备份（AES-256-CBC + HMAC-SHA256、恢复前差异对比、可选保留本机设备）」。
- **一键体检与应用内在线更新**：诊断窗口顶部内置「一键体检」，直接定位缺失权限、钥匙串拦截或防锁原因并提供一键修复；支持脱敏诊断包 `.zip` 导出与带 SHA-256 校验的应用内 DMG 自动升级。

---

## 运行要求

- **macOS 12.0 (Monterey) 及以上** —— Universal 双架构（Apple Silicon + Intel）
- 原生快捷指令（AppIntents）需要 **macOS 13.0 (Ventura) 及以上**
- 支持低功耗蓝牙（BLE）的 Mac
- iPhone、Apple Watch、AirPods 或其他周期性发送 BLE 广播的蓝牙设备

---

## 安装方式

### 方式一：下载 Release 安装包（推荐）
1. 前往 [GitHub Releases](https://github.com/kriskongx/BLEUnlock/releases/latest) 下载 `BLEUnlock-vX.Y.Z.dmg`。
2. 打开镜像，将 `BLEUnlock.app` 拖入 `/Applications`（应用程序）目录。
3. 后续版本可在菜单栏打开 **关于 BLEUnlock → 点击版本号** 直接在线检查并自动校验 SHA-256 安装升级。

> **首次打开系统拦截说明**：由于本项目未购买付费 Apple Developer ID 进行公证，首次打开若 macOS 提示「无法验证开发者」或「已损坏」，将 App 拖入 `/Applications` 后在终端执行一次：
> ```bash
> xattr -rd com.apple.quarantine /Applications/BLEUnlock.app
> ```
> 随后重新打开，并在 **系统设置 → 隐私与安全性** 中按提示放行即可。

### 方式二：本地源码编译并持久化签名
需要已安装 Xcode / Xcode Command Line Tools：
```bash
git clone https://github.com/kriskongx/BLEUnlock.git
cd BLEUnlock

# 运行单元测试与双语本地化一致性校验
./build.sh --test

# 编译 Universal Release，优先使用本机 Apple 证书签名、安装到 /Applications 并自动启动
./build.sh -i
```
`./build.sh -i` 会自动优先使用本机 `Developer ID Application` / `Apple Development` 证书签名（避免每次重编重复申请辅助功能与钥匙串权限），并在安装完成后自动清理 `build/` 目录。

---

## 快速上手与权限说明

首次启动会自动弹出 **3 步引导向导**，带你完成权限检查、设备勾选与解锁方式配置；也可以在「解锁与锁定」顶部直接点选 **办公标准 / 居家宽松 / 高安全·仅锁屏** 快速预设。

### 信号学习与模拟调参

1. 监控设备后，打开 **设置 → 解锁与锁定 → 信号图**，选中设备和时间范围，点击 **模拟调参**。
2. 拖动阈值或修改锁屏延迟，对比同一段历史信号下的靠近、远离、失联和暂缓次数。回放只估算信号条件和防锁状态，不会锁屏、解锁或运行脚本。
3. 本机信号学习默认开启，按设备、情景和信号偏移分别保存样本。至少积累 12 个在座和 4 个离座样本且信号可区分时，才可能提供建议。可暂停全部学习或重置当前组，样本不随配置备份。
4. 点击 **预览建议** 只更新草稿。确认 **应用参数** 后，当前情景或全局设置中所有监控设备共用的阈值和延迟才会改变。配置未发生其他变化时可撤销上次应用。

### 回座简报

右键点击菜单栏中的 BLEUnlock 图标，选择 **回座简报** 即可查看近 7 天的时间线。打开 **偏好设置 → 通用与安全 → 记录与联动 → 回座简报 → 管理**，可预览普通和异常简报、调整离座时长门槛，或改为仅异常时弹出。

- 简报默认开启。监控设备持续远离或达到失联条件后开始记录，系统确认解锁后再展示。只唤醒屏幕不会弹出简报。离座时如果 Mac 已锁定，时间线会注明这一点。
- 普通简报默认离座满 5 分钟弹出，8 秒后关闭。较短的已完成记录仍可在历史中查看。锁屏未确认、非蓝牙解锁告警、离座断电、脚本或自动备份失败等提醒不受时长限制，需手动确认。
- 设备仍在远处时发生异常解锁，简报会等设备返回。若锁屏从未得到确认且没有后续解锁，失败记录仅在回座后的历史中显示。
- 可分别开关浮窗中的安全、电源、备份、脚本、媒体和今日统计。时间线仅记录 BLEUnlock 观察到的事件，离座时间根据蓝牙信号估算。跨午夜的时长按本地日期分摊。
- 历史仅存本机，最多保留 7 天、512 次离座，每次最多 128 条事件。简报不保存设备名、脚本内容、输出或文件路径，配置备份仅包含展示设置。**清空简报** 不影响最近事件记录。

### 所需权限

| 权限项 | 用途 | 说明 |
| --- | --- | --- |
| **蓝牙** | 扫描设备与监测信号距离 | 核心运行必需权限。 |
| **辅助功能** | 靠近自动解锁与 Apple Watch 唤醒触发 | 使用密码、Watch 或自适应解锁时必需。 |
| **钥匙串** | 锁屏下静默读取密码 / WebDAV 凭据 | 系统弹窗时请务必点击 **始终允许**，避免锁屏后阻塞。 |
| **定位（Wi-Fi）** | 受信任 Wi-Fi 与 Wi-Fi 情景模式 | 可选；macOS 限制必须授权定位才能读取当前 Wi-Fi 名称。 |
| **自动化** | 锁屏自动暂停音乐 / 浏览器媒体 | 可选；仅对你在弹窗中勾选的应用请求授权。 |
| **摄像头** | 离座非蓝牙解锁静默抓拍 | 可选；仅在开启抓拍开关时请求授权。 |

---

## URL Scheme 与快捷指令

可通过终端、Raycast、Alfred 或快捷指令调用 `bleunlock://`（macOS 13+ 也可直接在系统「快捷指令」App 中搜索 BLEUnlock 原生动作）：

| 指令 | 功能 |
| --- | --- |
| `bleunlock://lock` | 立即锁定屏幕 |
| `bleunlock://pause?minutes=30` | 暂停自动锁屏（`0` 表示暂停至手动恢复） |
| `bleunlock://resume` | 恢复自动锁屏 |
| `bleunlock://toggle-pause` | 切换暂停 / 恢复状态 |
| `bleunlock://passive?on=1` | 开关被动扫描模式（`0` / `1` 或不传参切换） |
| `bleunlock://profile?name=Office` | 切换指定情景模式（`default` 恢复默认配置） |
| `bleunlock://run-script?name=sync.sh` | 触发指定自定义脚本 |
| `bleunlock://webdav-backup` | 立即执行一次 WebDAV 备份 |
| `bleunlock://status` | 刷新 `status.json` 并复制状态 JSON 到剪贴板 |

---

## 安全提示

BLEUnlock 基于公开、未加密的 BLE 广播信号强度（RSSI）判断距离。在极端场景下，近距离攻击者可能利用专用硬件伪造静态蓝牙 MAC 地址触发靠近解锁；且蓝牙广播不包含手机自身是否已解锁的状态。

- **高安全环境建议**：直接使用 **高安全·仅锁屏** 预设（关闭靠近自动解锁，仅保留离开自动锁屏），或使用 **Apple Watch** 解锁模式，由 macOS 原生完成手表安全校验。

---

## 常见问题排查

1. **没有自动解锁或没有自动锁屏？** 打开 **菜单栏 → 运行日志与诊断**，顶部的 **一键体检** 会直接标出缺失权限、钥匙串拦截、合盖保护或命中的防锁条件，并提供一键修复按钮。
2. **开启后蓝牙鼠标卡顿或影响个人热点？** 在 **通用与安全 → 蓝牙与扫描** 中开启 **被动扫描模式**。
3. **系统升级后扫描不到任何设备？** 在终端重启系统蓝牙守护进程：
   ```bash
   sudo pkill bluetoothd
   ```

---

## 开源协议

MIT License — 详见 [LICENSE](LICENSE)。基于 [ts1/BLEUnlock](https://github.com/ts1/BLEUnlock)。
