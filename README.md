# SafeDisplay

A lightweight macOS display output controller, EDID override utility, and HDMI link diagnostic tool — available as both a **macOS GUI / menu bar app** and a **headless CLI (`safedisplay`)**.

[中文说明](#中文说明) · [Why SafeDisplay](#why-safedisplay) · [How It Works](#how-it-works) · [macOS APIs Used](#macos-apis-used) · [CLI & Headless Mode](#cli--headless-mode) · [Homebrew](#homebrew)

![SafeDisplay Interface](docs/screenshot.png)

---

## Why SafeDisplay

When outputting HDMI from an Apple Silicon Mac (especially USB-C / Thunderbolt → HDMI adapters on MacBook Air / MacBook Pro) to live-event switchers (such as Analog Way Aquilon), LED processors, capture cards, projectors, or conference-room matrices, you frequently run into **No Signal**, **intermittent blackouts**, or **flickering** — even when macOS System Settings displays a seemingly harmless `1920 × 1080 @ 60 Hz`.

And frustratingly, another Mac plugged into the exact same HDMI cable often works without issues.

### What We Found in macOS Kernel & WindowServer Logs

Inspecting real `WindowServer` (`com.apple.SkyLight:display`) and Apple Silicon Display Coprocessor (`DCPEXT` / `IOAV`) kernel logs during repeated HDMI dropouts revealed five causes that macOS System Settings completely hides:

1. **Silent 10-bit Deep Color output**: Even when System Settings shows `1080p 60Hz`, macOS negotiates `<CADisplayMode 1920 x 1080 fmt:RGB_10bit range:full>` (or `YCbCr444_10bit range:limited`), increasing HDMI bandwidth and breaking compatibility with many switchers, extenders, and cables.
2. **HiDPI 2x secretly driving a 4K wire signal**: Selecting a "1080p" scaled mode often transmits a physical `3840 × 2160` signal over the wire (`Scale=2`), overloading marginal cables or matrices.
3. **HDMI 2.1 FRL training failures & `CR FAIL`**: Newer Apple Silicon DCP firmware + HDMI 2.1 converter chips aggressively attempt **HDMI 2.1 Fixed Rate Link (FRL)** training, hitting `Autonomous mode FRL training timed out`, `CR FAIL: no LANEx_CR_DONE`, and repeated HPD drop/reconnect loops — whereas older Macs or HDMI 2.0 adapters fall straight back to stable TMDS.
4. **2-lane USB-C hub bottlenecks**: Multi-port USB-C hubs with USB 3.0 ports split the 4 high-speed lanes in half (`asking for 2 lanes`), starving the DisplayPort Alt Mode link.
5. **HDCP handshake retries & GPU dithering**: Repeated `HDCP Startup Failed` / `abortHDCPNegotiation` / `Bcaps` read errors trigger HPD timeout mitigations, and temporal GPU dithering can cause visible flicker on certain panels/processors.

---

## How SafeDisplay Solves It

Without asking the FOH / AV rack engineer to change console settings, SafeDisplay gives you direct control from the Mac side:

- **Inspect the real wire signal**: Displays logical vs. physical wire pixels, exact refresh rate, `CADisplay` bit depth (`8-bit` / `10-bit`), color encoding (`RGB` / `YCbCr`), HDR state, and GPU dithering status — with inline warnings when macOS negotiates a risky mode.
- **One-click safe presets**:
  - `rgb8-full` — `1920×1080 @ 60Hz`, 1x non-HiDPI, 8-bit RGB Full SDR
  - `rgb8-limited` — `1920×1080 @ 60Hz`, 1x non-HiDPI, 8-bit RGB Limited SDR (broadcast / switcher standard)
  - `ycbcr422` — `1920×1080 @ 60Hz`, 1x non-HiDPI, 8-bit YCbCr 4:2:2 Limited SDR (lowest bandwidth failsafe)
  - `50hz` — `1920×1080 @ 50Hz`, 1x non-HiDPI, 8-bit RGB Limited SDR (50Hz LED / PAL switchers)
- **Expose all hidden display modes**: Lists every low-level logical mode (with a 1x non-HiDPI filter) and every physical `CADisplayMode` / `IOMobileFramebuffer` `ColorElement`.
- **Disable GPU dithering & HDR**: Direct toggles without requiring root.
- **Local virtual EDID override**: Parses the connected display's raw EDID (highlighting Deep Color, HDMI 2.1 FRL, and HDR metadata blocks), backs up the factory EDID, and lets you inject a clean `1080p60/50 8-bit SDR HDMI 1.4` virtual EDID locally (with one-click restore).
- **Soft HPD reconnect**: Re-handshakes the display link without physically unplugging the cable.
- **Event-driven Auto-Guard**: Uses `CGDisplayRegisterReconfigurationCallback` (zero polling) to automatically lock external displays into your chosen preset on hotplug.
- **Kernel link health scanner**: Scans recent `DCPEXT` / `IOAV` / `IOAccessoryManager` logs to count FRL timeouts, `CR FAIL`, HDCP errors, HPD drops, and detect 2-lane vs. 4-lane USB-C adapters.
- **Multi-language UI**: Follow System, English, 简体中文, 繁體中文, 日本語 (instant switching, no restart).

> **Physical-layer note**: Software fixes 10-bit Deep Color, HiDPI 4K scaling, HDR, dithering, and OS-level EDID negotiation. If your USB-C dock only allocates 2 DP lanes or its converter chip triggers HDMI 2.1 FRL link-training failures before EDID is read, pairing SafeDisplay with a dedicated 4-lane video-only USB-C → HDMI 2.0 cable/adapter resolves the physical bottleneck completely.

---

## macOS APIs Used

SafeDisplay talks directly to macOS frameworks in user space (no kext, no root required):

| Capability | Framework | APIs / Properties |
|---|---|---|
| Display enumeration & hotplug events | `CoreGraphics` | `CGGetActiveDisplayList`, `CGDisplayIsBuiltin`, `CGDisplayCopyAllDisplayModes`, `CGDisplayRegisterReconfigurationCallback` |
| Display UUID & metadata | `ColorSync` / `CoreDisplay` | `CGDisplayCreateUUIDFromDisplayID`, `CoreDisplay_DisplayCreateInfoDictionary` |
| Logical mode switching (1x / HiDPI / Hz) | `SkyLight` (private) | `SLSGetCurrentDisplayMode`, `SLSGetDisplayModeDescriptionOfLength`, `SLSBeginDisplayConfiguration`, `SLSConfigureDisplayMode`, `SLSCompleteDisplayConfiguration` |
| Physical wire modes (8/10-bit, RGB/YCbCr) | `QuartzCore` (private) | `CADisplay` (`displays`, `availableModes`, `currentMode`, `setCurrentMode:`, `setColorMode:`), `CADisplayMode` (`bitDepth`, `colorMode`, `hdrMode`, `colorModeIsYCbCr`, `isVRR`) |
| HDR toggle | `CoreDisplay` (private) | `CoreDisplay_Display_SupportsHDRMode`, `CoreDisplay_Display_IsHDRModeEnabled`, `CoreDisplay_Display_SetHDRModeEnabled` |
| GPU dithering & ColorElements inspection | `IOKit` | `IOMobileFramebufferShim` (`enableDither` via `IORegistryEntrySetCFProperty`, `ColorElements`, `DisplayAttributes`) |
| EDID read, virtual EDID override & HPD reset | `IOKit` (private IOAV) | `IOAVServiceCreateWithService`, `IOAVServiceCopyEDID`, `IOAVServiceSetVirtualEDIDMode`, `IOAVControllerCreateWithService`, `IOAVControllerForceHotPlugDetect` on `DCPAVServiceProxy` / `DCPAVControllerProxy` |
| Kernel link diagnostics | Unified Logging | `/usr/bin/log show` querying `DCPEXT` / `IOAV` / `IOAccessoryManager` events |

---

## CLI & Headless Mode

The `safedisplay` CLI shares the same Objective-C/Swift core engine without launching any GUI or Dock icon, making it suitable for SSH, scripts, automation, and `brew services`:

```bash
# Inspect connected displays and real physical wire formats
safedisplay status
safedisplay status --json

# List all logical & physical modes (optionally 1x non-HiDPI only)
safedisplay modes --non-hidpi

# Apply a safe preset to the connected external display
safedisplay apply rgb8-full
safedisplay apply rgb8-limited
safedisplay apply ycbcr422
safedisplay apply 50hz

# Individual controls
safedisplay mode 25
safedisplay phys-mode 0
safedisplay dither off
safedisplay hdr off
safedisplay reinit

# Local EDID inspection, backup & override
safedisplay edid show
safedisplay edid dump ./factory.edid
safedisplay edid inject-clean
safedisplay edid restore

# Scan kernel logs for FRL / CR FAIL / HDCP / HPD / DP lanes
safedisplay health --minutes 15

# Run event-driven headless watcher (zero polling)
safedisplay watch --preset rgb8-full
```

---

## Build from Source

Requires macOS 14+ (Apple Silicon recommended) and Xcode Command Line Tools (`clang` + `swiftc`).

```bash
./scripts/build.sh
```

Outputs:
- `dist/SafeDisplay.app` — macOS GUI & menu bar app (includes embedded CLI at `Contents/Resources/bin/safedisplay`)
- `dist/safedisplay` — headless CLI binary

To create release archives and SHA-256 checksums for Homebrew:

```bash
./scripts/package-release.sh 1.0.0
```

---

## Homebrew

Ready-to-publish templates are included in `Homebrew/`:

- **Formula (headless CLI, built from source, supports `brew services`)**: `Homebrew/Formula/safedisplay.rb`
  ```bash
  brew tap zmk5566/tap
  brew install safedisplay

  # Optional: run headless auto-guard on login
  brew services start safedisplay
  ```
- **Cask (GUI app + automatically symlinks `safedisplay` CLI to PATH)**: `Homebrew/Casks/safedisplay.rb`
  ```bash
  brew install --cask zmk5566/tap/safedisplay
  ```

---

## 中文说明

### 为什么开发 SafeDisplay？

在用 Apple Silicon Mac（特别是没有原生 HDMI 口、需要经由 USB-C 转接的 MacBook Air）接现场控台（如 Analog Way Aquilon）、LED 处理器、采集卡、投影仪或会议室矩阵时，经常会出现**对端收不到信号、反复黑屏重连或画面闪烁**——而 macOS“系统设置 → 显示器”里却只显示 `1920 × 1080 @ 60 Hz`，根本看不出原因，也调不了任何底层参数。

### 我们从真实系统与内核日志里定位到的问题

在排查 M4 Mac 外接 `AQL_HDMI` 频繁掉线的 `WindowServer` 与内核 `DCPEXT / IOAV` 日志时，发现了几个系统设置完全隐藏的元凶：

1. **偷偷输出 `10-bit` 深色深**：界面看着是普通 1080p60，实际协商的是 `fmt:RGB_10bit range:full` 或 `YCbCr444_10bit range:limited`，带宽更高、对专业控台/长线兼容性差。
2. **HiDPI 2x 偷偷发送 4K 物理信号**：逻辑上显示 1080p，线缆实际传输 3840×2160。
3. **HDMI 2.1 FRL 训练失败与时钟恢复失败（`CR FAIL`）**：新芯片与新系统固件看到支持 FRL 的转接头会反复尝试 FRL 链路训练并超时掉线，而老款 Mac 或旧转接头直接走 TMDS 反而很稳。
4. **多合一 USB-C 扩展坞只分给视频 2 lanes**：带 USB 3.0 口的扩展坞会占走一半高速通道。
5. **HDCP 握手失败循环 & GPU 抖动（Dithering）**：触发 HPD 掉线重连或局部闪烁。

### SafeDisplay 如何解决

在不要求控台修改任何设置的前提下，从 Mac 本机提供完整控制与诊断：
- **实时透视真实物理信号**：直接展示逻辑分辨率、线缆物理像素、精确 Hz、底层 8/10-bit、RGB/YCbCr、HDR 与 GPU 抖动状态，并自动标出高风险项。
- **一键稳妥预设**：`rgb8-full`、`rgb8-limited`、`ycbcr422`（最低带宽保命档）、`50hz`（国内 50Hz 控台/LED）。
- **暴露全部系统隐藏模式**：可按 1x 非 HiDPI 筛选并切换任意逻辑/物理模式。
- **独立关闭 GPU 抖动与 HDR**，并支持**原生 HPD 软重连**（无需拔插线）。
- **本机虚拟 EDID 覆写**：解析并备份原厂 EDID，一键注入剥离了 Deep Color / HDR / HDMI 2.1 FRL 的纯净 `1080p60/50 8-bit HDMI 1.4` EDID，随时可一键还原。
- **内核链路健康诊断**：一键统计近几分钟内的 FRL 失败、CR FAIL、HDCP 报错、HPD 掉线和 DP 通道数（2 lanes / 4 lanes）。
- **图形界面 + 菜单栏 + 无头命令行（`safedisplay`）**：一套核心代码，支持多语言即时切换（跟随系统 / 简体中文 / English / 繁體中文 / 日本語），并附带 Homebrew Formula（含 `brew services` 无头后台守护）与 Cask 发布模板。

## License

MIT
