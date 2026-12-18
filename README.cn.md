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
- **多层防误锁守卫**：支持键鼠活跃宽限期（倒计时中操作自动放弃锁屏）、演示/全屏视频防休眠断言（含进程白名单）、通话麦克风/摄像头占用检测、受信任 Wi-Fi、受信任蓝牙耳机/音频外设、受保护应用白名单（前台/运行中）以及自动锁屏生效时段。
- **锁屏前倒计时与误锁自感知**：锁屏前弹出可交互倒计时条（移动鼠标/按键或点击取消并可设冷静期）；检测到短时间内多次疑似误锁时，浮窗顶部给出轻量阈值放宽建议。
- **多条件情景模式**：按 Wi-Fi SSID、外接显示器、已连接音频/扩展坞、供电状态（电源/电池）及生效时段自动切换阈值、解锁方式与暂停策略，并支持进入场景时自动执行指定脚本。
- **媒体联动与防篡改告警**：锁屏自动暂停/恢复最多 10 款主流播放器与浏览器（Music、Apple TV、QuickTime、Spotify、VLC、Safari、Chrome、Arc、Edge、Brave），支持锁屏静音、离座非蓝牙解锁静默摄像头抓拍（内置画廊预览 + Telegram/企微/ntfy 推图）、警示音、可选自动二次锁屏及离座断电告警。

### 自动化联动、备份同步与一键体检
- **多脚本引擎与 8 渠道消息推送**：支持自定义参数/环境变量、超时强杀、冷却去重与执行历史；支持 Bark、Telegram、飞书、钉钉、企业微信、PushDeer、ntfy、Webhook 推送及免打扰时段、自定义模板。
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
