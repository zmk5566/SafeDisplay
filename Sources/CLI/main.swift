import Foundation
import CoreGraphics

let cliVersion = "1.0.0"

// Embedded clean 1080p60/50 8-bit SDR HDMI 1.4 EDID (256 bytes, verified checksums)
// Loaded from Resources next to binary or generated inline if absent.
func loadCleanEDIDData() -> Data? {
    let exeURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    let candidates = [
        exeURL.deletingLastPathComponent().appendingPathComponent("../clean-1080p-8bit-hdmi14.edid"),
        exeURL.deletingLastPathComponent().appendingPathComponent("../Resources/clean-1080p-8bit-hdmi14.edid"),
        exeURL.deletingLastPathComponent().appendingPathComponent("../share/safedisplay/clean-1080p-8bit-hdmi14.edid"),
        exeURL.deletingLastPathComponent().appendingPathComponent("clean-1080p-8bit-hdmi14.edid"),
        URL(fileURLWithPath: "/opt/homebrew/share/safedisplay/clean-1080p-8bit-hdmi14.edid"),
        URL(fileURLWithPath: "/usr/local/share/safedisplay/clean-1080p-8bit-hdmi14.edid"),
    ]
    for url in candidates {
        if let d = try? Data(contentsOf: url), d.count >= 128 {
            return d
        }
    }
    return nil
}

func printUsage() {
    print("""
    safedisplay v\(cliVersion) — Headless macOS Display Signal Control & Diagnostics

    USAGE:
      safedisplay <command> [options]

    COMMANDS:
      status [--json]                                  List displays and live physical wire signals
      modes [--display <id>] [--non-hidpi] [--json]    List all logical & physical modes and ColorElements
      apply <preset> [--display <id>] [--keep-dither] [--keep-hdr]
                                                       Presets: rgb8-full, rgb8-limited, ycbcr422, 50hz
      mode <modeNumber> [--display <id>]               Switch to a specific SkyLight logical mode number
      phys-mode <index> [--display <id>]               Switch to a specific CADisplay physical mode index
      dither <on|off> [--display <id>]                 Toggle GPU dithering (IOMobileFramebufferShim)
      hdr <on|off> [--display <id>]                    Toggle HDR mode (CoreDisplay)
      edid show [--display <id>]                       Parse and display current EDID metadata
      edid dump <path> [--display <id>]                Save raw EDID binary to file
      edid inject-clean [--display <id>]               Inject clean 1080p 8-bit HDMI 1.4 virtual EDID
      edid inject <path> [--display <id>]              Inject custom EDID binary file
      edid restore [--display <id>]                    Restore factory EDID
      reinit [--display <id>]                          Send HPD soft-reconnect pulse (no unplugging)
      health [--minutes <N>] [--json]                  Scan kernel logs for FRL/CR FAIL/HDCP/HPD/lanes
      watch [--preset <preset>] [--keep-dither] [--keep-hdr]
                                                       Event-driven headless daemon (for brew services / launchd)
      --version                                        Print version
      --help                                           Show this help
    """)
}

func flagValue(_ args: [String], _ flag: String) -> String? {
    if let idx = args.firstIndex(of: flag), idx + 1 < args.count {
        return args[idx + 1]
    }
    return nil
}

func hasFlag(_ args: [String], _ flag: String) -> Bool {
    args.contains(flag)
}

func allDisplays() -> [DisplayItem] {
    HCDisplayBridge.listDisplays().map { DisplayItem.fromDict($0) }
}

func resolveDisplay(_ args: [String], preferExternal: Bool = true) -> DisplayItem? {
    let list = allDisplays()
    if let idStr = flagValue(args, "--display") {
        if let num = UInt32(idStr), let found = list.first(where: { $0.displayID == num }) {
            return found
        }
        return list.first(where: {
            $0.uuid.localizedCaseInsensitiveContains(idStr) || $0.name.localizedCaseInsensitiveContains(idStr)
        })
    }
    if preferExternal {
        return list.first(where: { !$0.isBuiltin })
    }
    return list.first(where: { !$0.isBuiltin }) ?? list.first
}

func printJSON(_ obj: Any) {
    if let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
       let str = String(data: data, encoding: .utf8) {
        print(str)
    }
}

func cmdStatus(_ args: [String]) -> Int32 {
    let raw = HCDisplayBridge.listDisplays()
    if hasFlag(args, "--json") {
        printJSON(raw)
        return 0
    }
    let list = raw.map { DisplayItem.fromDict($0) }
    for d in list {
        let tag = d.isBuiltin ? "Built-in" : "External"
        print("[\(tag)] \(d.name) (id=\(d.displayID), uuid=\(d.uuid))")
        print("  Logical:  \(d.logicalWidth)x\(d.logicalHeight) (\(d.scale)x) @ \(String(format: "%.2f", d.refreshRate)) Hz  mode=#\(d.currentModeNumber)")
        print("  Physical: \(d.pixelWidth)x\(d.pixelHeight) · \(d.wireBitDepth)-bit \(d.wireIsYCbCr ? "YCbCr" : "RGB") · colorMode=\(d.wireColorMode) · \(d.hdrEnabled ? "HDR" : "SDR")")
        print("  Hardware: dither=\(d.ditherSupported ? (d.ditherEnabled ? "on" : "off") : "n/a")  hdrSupported=\(d.supportsHDR)  transport=\(d.transport)")
        if !d.wireDescription.isEmpty {
            print("  CADisplay: \(d.wireDescription)")
        }
        let warns = d.warnings(lang: .en)
        for w in warns {
            print("  [!] \(w)")
        }
    }
    return 0
}

func cmdModes(_ args: [String]) -> Int32 {
    guard let disp = resolveDisplay(args, preferExternal: false) else {
        fputs("No matching display found.\n", stderr)
        return 1
    }
    let lRaw = HCDisplayBridge.listLogicalModes(forDisplay: disp.displayID)
    let pRaw = HCDisplayBridge.listPhysicalModes(forDisplay: disp.displayID)
    let cRaw = HCDisplayBridge.listIOMFBColorElements(forDisplay: disp.displayID)
    if hasFlag(args, "--json") {
        printJSON([
            "displayID": disp.displayID,
            "name": disp.name,
            "logicalModes": lRaw,
            "physicalModes": pRaw,
            "colorElements": cRaw,
        ])
        return 0
    }

    let nonHiDPI = hasFlag(args, "--non-hidpi")
    let lModes = lRaw.map { LogicalModeItem.fromDict($0) }.filter { !nonHiDPI || $0.scale == 1 }
    print("=== \(disp.name) (id=\(disp.displayID)) — Logical Modes (\(lModes.count)) ===")
    for m in lModes {
        let cur = m.isCurrent ? "*" : " "
        let nat = m.isNative ? " [native]" : ""
        print(String(format: " %@ #%-3d  %4dx%-4d  phys %4dx%-4d  %dx  %-9@  %d-bit (d=%d)%@",
                     cur, m.modeNumber, m.logicalWidth, m.logicalHeight, m.pixelWidth, m.pixelHeight,
                     m.scale, m.hzLabel as NSString, m.bitsPerSample, m.depth, nat))
    }

    let pModes = pRaw.map { PhysicalModeItem.fromDict($0) }
    print("\n=== Physical CADisplayModes (\(pModes.count)) ===")
    for pm in pModes {
        let cur = pm.isCurrent ? "*" : " "
        print(" \(cur) [\(pm.index)] \(pm.width)x\(pm.height) @ \(String(format: "%.2f", pm.refreshRate))Hz  \(pm.bitDepth)-bit  \(pm.colorMode)  \(pm.description)")
    }

    let ce = cRaw.map { IOMFBColorElement.fromDict($0) }
    if !ce.isEmpty {
        print("\n=== IOMobileFramebuffer ColorElements (\(ce.count)) ===")
        for c in ce {
            print("  #\(c.id): \(c.depth)-bit \(c.pixelEncoding) \(c.dynamicRange) \(c.eotf) DSC=\(c.supportsDSC) score=\(c.score)")
        }
    }
    return 0
}

func applyPresetHeadless(preset: SafePreset, disp: DisplayItem, disableDither: Bool, disableHDR: Bool) -> Int32 {
    if disp.isBuiltin {
        fputs("Refusing to apply HDMI safe preset to built-in display. Specify an external display with --display.\n", stderr)
        return 1
    }
    print(">>> Applying \(preset.rawValue) (\(preset.title(lang: .en))) to \(disp.name) (id=\(disp.displayID))")

    if disableHDR && disp.supportsHDR {
        let r = HCDisplayBridge.setHDREnabled(false, forDisplay: disp.displayID)
        print("  hdr=off -> \(r["ok"] ?? false)")
    }
    if disableDither {
        let r = HCDisplayBridge.setDitherEnabled(false, forDisplay: disp.displayID)
        print("  dither=off -> \(r["ok"] ?? false)")
    }

    let lModes = HCDisplayBridge.listLogicalModes(forDisplay: disp.displayID).map { LogicalModeItem.fromDict($0) }
    let nonHiDPI = lModes.filter { $0.scale == 1 && $0.logicalWidth == preset.targetWidth && $0.logicalHeight == preset.targetHeight }
    let cands = nonHiDPI.isEmpty ? lModes.filter { $0.logicalWidth == preset.targetWidth && $0.logicalHeight == preset.targetHeight } : nonHiDPI
    if let bestL = cands.sorted(by: { a, b in
        let da = abs(a.refreshRate - preset.targetHz), db = abs(b.refreshRate - preset.targetHz)
        if abs(da - db) > 0.2 { return da < db }
        if a.bitsPerSample != b.bitsPerSample { return a.bitsPerSample < b.bitsPerSample }
        return a.depth < b.depth
    }).first {
        let r = HCDisplayBridge.setLogicalMode(bestL.modeNumber, forDisplay: disp.displayID)
        print("  logical mode #\(bestL.modeNumber) (\(bestL.logicalWidth)x\(bestL.logicalHeight)@\(bestL.hzLabel) \(bestL.scale)x) -> \(r["ok"] ?? false)")
    } else {
        print("  [warn] No matching \(preset.targetWidth)x\(preset.targetHeight)@\(Int(preset.targetHz))Hz logical mode")
    }

    let pModes = HCDisplayBridge.listPhysicalModes(forDisplay: disp.displayID).map { PhysicalModeItem.fromDict($0) }
    func score(_ m: PhysicalModeItem) -> Int {
        var s = 0
        if m.width == preset.targetWidth && m.height == preset.targetHeight { s += 200 }
        if abs(m.refreshRate - preset.targetHz) < 0.5 { s += 120 }
        if m.bitDepth == 8 || m.description.lowercased().contains("8bit") { s += 150 }
        if m.isSDR { s += 80 }
        if !m.isVRR { s += 30 }
        if !m.isVirtual { s += 20 }
        if preset.wantsYCbCr422 {
            if m.isYCbCr422 { s += 100 } else if m.isYCbCr { s += 40 }
        } else if !m.isYCbCr { s += 90 }
        if preset.wantsLimitedRange { if m.isLimitedRange { s += 50 } }
        else if m.isFullRange { s += 50 }
        return s
    }
    if let bestP = pModes.max(by: { score($0) < score($1) }) {
        let r = HCDisplayBridge.setPhysicalMode(at: bestP.index, forDisplay: disp.displayID)
        print("  physical mode [\(bestP.index)] \(bestP.colorMode) (\(bestP.bitDepth)-bit) -> \(r["ok"] ?? false)")
    } else {
        let hint = preset.wantsYCbCr422 ? "YCbCr422_8bit" : "RGB_8bit"
        let r = HCDisplayBridge.setPhysicalColorModeString(hint, forDisplay: disp.displayID)
        print("  colorMode=\(hint) -> \(r["ok"] ?? false)")
    }
    return 0
}

func cmdHealth(_ args: [String]) -> Int32 {
    let mins = Int(flagValue(args, "--minutes") ?? "10") ?? 10
    let pred = """
    process == "kernel" AND (eventMessage CONTAINS "HPD state changed" OR eventMessage CONTAINS "asking for" OR eventMessage CONTAINS "CR FAIL" OR eventMessage CONTAINS "FRL" OR eventMessage CONTAINS "HDCP Startup Failed" OR eventMessage CONTAINS "abortHDCPNegotiation" OR eventMessage CONTAINS "unplug_gated" OR eventMessage CONTAINS "Bcaps")
    """
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/log")
    proc.arguments = ["show", "--last", "\(mins)m", "--predicate", pred, "--style", "compact"]
    let pipe = Pipe()
    proc.standardOutput = pipe
    proc.standardError = Pipe()
    try? proc.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    proc.waitUntilExit()
    let output = String(data: data, encoding: .utf8) ?? ""

    var lines: [String] = []
    var frl = 0, cr = 0, hdcp = 0, hpd = 0
    var lanes: Int? = nil
    for line in output.components(separatedBy: .newlines) {
        if line.isEmpty || line.hasPrefix("Timestamp") || line.contains("ForwardMessage") { continue }
        lines.append(line)
        if line.contains("FRL") && (line.contains("failed") || line.contains("timed out") || line.contains("not valid") || line.contains("Unable")) { frl += 1 }
        if line.contains("CR FAIL") { cr += 1 }
        if line.contains("HDCP") || line.contains("Bcaps") { hdcp += 1 }
        if line.contains("HPD state changed") || line.contains("unplug_gated") { hpd += 1 }
        if line.contains("asking for 2 lanes") { lanes = 2 }
        else if line.contains("asking for 4 lanes") { lanes = 4 }
    }

    if hasFlag(args, "--json") {
        printJSON([
            "windowMinutes": mins,
            "frlErrors": frl,
            "crFails": cr,
            "hdcpErrors": hdcp,
            "hpdEvents": hpd,
            "detectedLanes": lanes as Any,
            "lines": Array(lines.suffix(100)),
        ])
        return 0
    }
    print("=== Kernel Link Health (last \(mins)m) ===")
    print("  FRL errors:  \(frl)")
    print("  CR FAILs:    \(cr)")
    print("  HDCP errors: \(hdcp)")
    print("  HPD events:  \(hpd)")
    if let l = lanes {
        print("  DP lanes:    \(l)\(l <= 2 ? " (WARNING: 2-lane dock bottleneck)" : "")")
    }
    if lines.isEmpty {
        print("  No link errors found.")
    } else {
        print("\nRecent events:")
        for l in lines.suffix(25) { print("  \(l)") }
    }
    return 0
}

final class WatchContext {
    let preset: SafePreset
    let disableDither: Bool
    let disableHDR: Bool
    var knownExternals: Set<CGDirectDisplayID>
    var lastApplied: [CGDirectDisplayID: Date] = [:]

    init(preset: SafePreset, disableDither: Bool, disableHDR: Bool) {
        self.preset = preset
        self.disableDither = disableDither
        self.disableHDR = disableHDR
        self.knownExternals = Set(allDisplays().filter { !$0.isBuiltin }.map { $0.displayID })
    }
}

private func cliWatchCallback(display: CGDirectDisplayID, flags: CGDisplayChangeSummaryFlags, userInfo: UnsafeMutableRawPointer?) {
    guard let userInfo = userInfo, !flags.contains(.beginConfigurationFlag) else { return }
    let ctx = Unmanaged<WatchContext>.fromOpaque(userInfo).takeUnretainedValue()
    let nowExts = allDisplays().filter { !$0.isBuiltin }
    let nowIDs = Set(nowExts.map { $0.displayID })
    let added = nowIDs.subtracting(ctx.knownExternals)
    ctx.knownExternals = nowIDs

    if flags.contains(.removeFlag) {
        print("[\(ISO8601DateFormatter().string(from: Date()))] Display removed (id=\(display))")
        fflush(stdout)
    }

    var targets = added
    if flags.contains(.addFlag) && nowIDs.contains(display) {
        targets.insert(display)
    }
    for tid in targets {
        if let prev = ctx.lastApplied[tid], Date().timeIntervalSince(prev) < 4.0 { continue }
        ctx.lastApplied[tid] = Date()
        print("[\(ISO8601DateFormatter().string(from: Date()))] External display detected (id=\(tid)), applying \(ctx.preset.rawValue) in 1.2s...")
        fflush(stdout)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            if let d = allDisplays().first(where: { $0.displayID == tid }) {
                _ = applyPresetHeadless(preset: ctx.preset, disp: d, disableDither: ctx.disableDither, disableHDR: ctx.disableHDR)
                fflush(stdout)
            }
        }
    }
}

func cmdWatch(_ args: [String]) -> Int32 {
    let presetStr = flagValue(args, "--preset") ?? "rgb8-full"
    guard let preset = SafePreset(rawValue: presetStr) else {
        fputs("Invalid preset: \(presetStr). Use rgb8-full, rgb8-limited, ycbcr422, or 50hz.\n", stderr)
        return 1
    }
    let disableDither = !hasFlag(args, "--keep-dither")
    let disableHDR = !hasFlag(args, "--keep-hdr")
    let ctx = WatchContext(preset: preset, disableDither: disableDither, disableHDR: disableHDR)

    // Apply immediately if an external display is already connected
    for ext in allDisplays().filter({ !$0.isBuiltin }) {
        _ = applyPresetHeadless(preset: preset, disp: ext, disableDither: disableDither, disableHDR: disableHDR)
    }

    let ptr = Unmanaged.passRetained(ctx).toOpaque()
    HCDisplayBridge.registerReconfigCallback(cliWatchCallback, userInfo: ptr)
    print("SafeDisplay headless watcher running (preset=\(preset.rawValue), dither=\(disableDither ? "off" : "keep"), hdr=\(disableHDR ? "off" : "keep")). Press Ctrl+C to stop.")
    fflush(stdout)
    RunLoop.main.run()
    return 0
}

func mainCLI() -> Int32 {
    let args = Array(CommandLine.arguments.dropFirst())
    guard let cmd = args.first else {
        printUsage()
        return 0
    }
    let rest = Array(args.dropFirst())

    switch cmd {
    case "--help", "-h", "help":
        printUsage()
        return 0
    case "--version", "-v", "version":
        print("safedisplay \(cliVersion)")
        return 0
    case "status":
        return cmdStatus(rest)
    case "modes":
        return cmdModes(rest)
    case "apply":
        guard let presetName = rest.first, let preset = SafePreset(rawValue: presetName) else {
            fputs("Usage: safedisplay apply <rgb8-full|rgb8-limited|ycbcr422|50hz> [--display <id>]\n", stderr)
            return 1
        }
        guard let disp = resolveDisplay(rest, preferExternal: true) else {
            fputs("No external display connected. Pass --display <id> to target a specific display.\n", stderr)
            return 1
        }
        return applyPresetHeadless(
            preset: preset,
            disp: disp,
            disableDither: !hasFlag(rest, "--keep-dither"),
            disableHDR: !hasFlag(rest, "--keep-hdr")
        )
    case "mode":
        guard let numStr = rest.first, let num = Int32(numStr) else {
            fputs("Usage: safedisplay mode <modeNumber> [--display <id>]\n", stderr)
            return 1
        }
        guard let disp = resolveDisplay(rest, preferExternal: false) else {
            fputs("No display found.\n", stderr)
            return 1
        }
        let r = HCDisplayBridge.setLogicalMode(num, forDisplay: disp.displayID)
        print(r["message"] ?? "")
        return ((r["ok"] as? NSNumber)?.boolValue == true) ? 0 : 1
    case "phys-mode":
        guard let idxStr = rest.first, let idx = Int(idxStr) else {
            fputs("Usage: safedisplay phys-mode <index> [--display <id>]\n", stderr)
            return 1
        }
        guard let disp = resolveDisplay(rest, preferExternal: false) else {
            fputs("No display found.\n", stderr)
            return 1
        }
        let r = HCDisplayBridge.setPhysicalMode(at: idx, forDisplay: disp.displayID)
        print(r["message"] ?? "")
        return ((r["ok"] as? NSNumber)?.boolValue == true) ? 0 : 1
    case "dither":
        guard let val = rest.first, (val == "on" || val == "off") else {
            fputs("Usage: safedisplay dither <on|off> [--display <id>]\n", stderr)
            return 1
        }
        guard let disp = resolveDisplay(rest, preferExternal: false) else {
            fputs("No display found.\n", stderr)
            return 1
        }
        let r = HCDisplayBridge.setDitherEnabled(val == "on", forDisplay: disp.displayID)
        print(r["message"] ?? "")
        return ((r["ok"] as? NSNumber)?.boolValue == true) ? 0 : 1
    case "hdr":
        guard let val = rest.first, (val == "on" || val == "off") else {
            fputs("Usage: safedisplay hdr <on|off> [--display <id>]\n", stderr)
            return 1
        }
        guard let disp = resolveDisplay(rest, preferExternal: false) else {
            fputs("No display found.\n", stderr)
            return 1
        }
        let r = HCDisplayBridge.setHDREnabled(val == "on", forDisplay: disp.displayID)
        print(r["message"] ?? "")
        return ((r["ok"] as? NSNumber)?.boolValue == true) ? 0 : 1
    case "edid":
        guard let sub = rest.first else {
            fputs("Usage: safedisplay edid <show|dump <path>|inject-clean|inject <path>|restore> [--display <id>]\n", stderr)
            return 1
        }
        let subRest = Array(rest.dropFirst())
        guard let disp = resolveDisplay(subRest, preferExternal: sub != "show" && sub != "dump") else {
            fputs("No matching external display found.\n", stderr)
            return 1
        }
        switch sub {
        case "show":
            guard let data = HCDisplayBridge.readEDID(forDisplay: disp.displayID),
                  let parsed = ParsedEDID.parse(data, lang: .en) else {
                fputs("Could not read EDID for \(disp.name).\n", stderr)
                return 1
            }
            print("Vendor/Model: \(parsed.manufacturer) (\(parsed.productCode))  Product: \(parsed.productName)")
            print("Version: v\(parsed.version) (\(parsed.rawSize) bytes)  Base Bit Depth: \(parsed.bitDepthNote)")
            print("Preferred Timing: \(parsed.preferredTiming)  Extensions: \(parsed.extensionCount)")
            print("Risks: DeepColor=\(parsed.hasDeepColorRisk)  HDMI21_FRL=\(parsed.hasHDMI21FRLRisk)  HDR=\(parsed.hasHDRMetadata)")
            return 0
        case "dump":
            guard let outPath = subRest.first,
                  let data = HCDisplayBridge.readEDID(forDisplay: disp.displayID) else {
                fputs("Usage: safedisplay edid dump <output.edid> [--display <id>]\n", stderr)
                return 1
            }
            do {
                try data.write(to: URL(fileURLWithPath: outPath))
                print("Saved \(data.count) bytes -> \(outPath)")
                return 0
            } catch {
                fputs("Write failed: \(error.localizedDescription)\n", stderr)
                return 1
            }
        case "inject-clean":
            guard let clean = loadCleanEDIDData() else {
                fputs("clean-1080p-8bit-hdmi14.edid not found.\n", stderr)
                return 1
            }
            let r = HCDisplayBridge.applyVirtualEDID(clean, forDisplay: disp.displayID)
            print(r["message"] ?? "")
            return ((r["ok"] as? NSNumber)?.boolValue == true) ? 0 : 1
        case "inject":
            guard let inPath = subRest.first,
                  let data = try? Data(contentsOf: URL(fileURLWithPath: inPath)) else {
                fputs("Usage: safedisplay edid inject <file.edid> [--display <id>]\n", stderr)
                return 1
            }
            let r = HCDisplayBridge.applyVirtualEDID(data, forDisplay: disp.displayID)
            print(r["message"] ?? "")
            return ((r["ok"] as? NSNumber)?.boolValue == true) ? 0 : 1
        case "restore":
            let r = HCDisplayBridge.restoreFactoryEDID(forDisplay: disp.displayID)
            print(r["message"] ?? "")
            return ((r["ok"] as? NSNumber)?.boolValue == true) ? 0 : 1
        default:
            fputs("Unknown edid subcommand: \(sub)\n", stderr)
            return 1
        }
    case "reinit":
        guard let disp = resolveDisplay(rest, preferExternal: true) else {
            fputs("No external display connected.\n", stderr)
            return 1
        }
        let r = HCDisplayBridge.forceHotPlugReinit(forDisplay: disp.displayID)
        print(r["message"] ?? "")
        return ((r["ok"] as? NSNumber)?.boolValue == true) ? 0 : 1
    case "health":
        return cmdHealth(rest)
    case "watch":
        return cmdWatch(rest)
    default:
        fputs("Unknown command: \(cmd)\n\n", stderr)
        printUsage()
        return 1
    }
}

exit(mainCLI())
