import Foundation
import CoreGraphics
import SwiftUI

private func displayReconfigTrampoline(
    display: CGDirectDisplayID,
    flags: CGDisplayChangeSummaryFlags,
    userInfo: UnsafeMutableRawPointer?
) {
    guard let userInfo = userInfo else { return }
    let manager = Unmanaged<DisplayManager>.fromOpaque(userInfo).takeUnretainedValue()
    let added = flags.contains(.addFlag)
    let removed = flags.contains(.removeFlag)
    let setMode = flags.contains(.setModeFlag)
    let finished = !flags.contains(.beginConfigurationFlag)
    guard finished else { return }
    DispatchQueue.main.async {
        manager.handleReconfiguration(displayID: display, added: added, removed: removed, modeChanged: setMode)
    }
}

@MainActor
final class DisplayManager: ObservableObject {
    @Published var displays: [DisplayItem] = []
    @Published var selectedDisplayID: CGDirectDisplayID = 0
    @Published var logicalModes: [LogicalModeItem] = []
    @Published var physicalModes: [PhysicalModeItem] = []
    @Published var colorElements: [IOMFBColorElement] = []
    @Published var currentEDID: Data?
    @Published var parsedEDID: ParsedEDID?
    @Published var linkHealth: LinkHealthReport?
    @Published var isScanningLogs: Bool = false

    @Published var statusBanner: String = ""
    @Published var statusIsError: Bool = false
    @Published var activityLog: [String] = []

    // Persisted language & Auto-Guard settings
    @Published var appLanguage: AppLanguage {
        didSet {
            UserDefaults.standard.set(appLanguage.rawValue, forKey: "sd.appLanguage")
            if let edid = currentEDID {
                parsedEDID = ParsedEDID.parse(edid, lang: appLanguage)
            }
            if !statusIsError {
                statusBanner = L10n.t("app.ready", lang: appLanguage)
            }
        }
    }
    @Published var autoGuardEnabled: Bool {
        didSet { UserDefaults.standard.set(autoGuardEnabled, forKey: "sd.autoGuardEnabled") }
    }
    @Published var autoGuardPreset: SafePreset {
        didSet { UserDefaults.standard.set(autoGuardPreset.rawValue, forKey: "sd.autoGuardPreset") }
    }
    @Published var autoDisableDither: Bool {
        didSet { UserDefaults.standard.set(autoDisableDither, forKey: "sd.autoDisableDither") }
    }
    @Published var autoDisableHDR: Bool {
        didSet { UserDefaults.standard.set(autoDisableHDR, forKey: "sd.autoDisableHDR") }
    }

    private var knownExternalIDs: Set<CGDirectDisplayID> = []
    private var lastAutoApplyAt: [CGDirectDisplayID: Date] = [:]

    init() {
        let ud = UserDefaults.standard
        let savedLang = ud.string(forKey: "sd.appLanguage") ?? AppLanguage.system.rawValue
        let initialLang = AppLanguage(rawValue: savedLang) ?? .system
        self.appLanguage = initialLang
        self.autoGuardEnabled = ud.object(forKey: "sd.autoGuardEnabled") as? Bool ?? true
        let savedPreset = ud.string(forKey: "sd.autoGuardPreset") ?? SafePreset.rgb8Full.rawValue
        self.autoGuardPreset = SafePreset(rawValue: savedPreset) ?? .rgb8Full
        self.autoDisableDither = ud.object(forKey: "sd.autoDisableDither") as? Bool ?? true
        self.autoDisableHDR = ud.object(forKey: "sd.autoDisableHDR") as? Bool ?? true
        self.statusBanner = L10n.t("app.ready", lang: initialLang)

        refreshAll()
        self.knownExternalIDs = Set(displays.filter { !$0.isBuiltin }.map { $0.displayID })

        let ptr = Unmanaged.passUnretained(self).toOpaque()
        HCDisplayBridge.registerReconfigCallback(displayReconfigTrampoline, userInfo: ptr)
        appendLog(t("log.started"))
    }

    func t(_ key: String) -> String {
        L10n.t(key, lang: appLanguage)
    }

    func f(_ key: String, _ args: CVarArg...) -> String {
        let template = L10n.t(key, lang: appLanguage)
        return String(format: template, arguments: args)
    }

    var selectedDisplay: DisplayItem? {
        displays.first(where: { $0.displayID == selectedDisplayID }) ?? displays.first
    }

    var externalDisplays: [DisplayItem] {
        displays.filter { !$0.isBuiltin }
    }

    func appendLog(_ msg: String, isError: Bool = false) {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        let line = "[\(df.string(from: Date()))] \(msg)"
        activityLog.insert(line, at: 0)
        if activityLog.count > 120 {
            activityLog.removeLast(activityLog.count - 120)
        }
        statusBanner = msg
        statusIsError = isError
    }

    func refreshAll() {
        let raw = HCDisplayBridge.listDisplays()
        let parsed = raw.map { DisplayItem.fromDict($0) }
            .sorted { lhs, rhs in
                if lhs.isBuiltin != rhs.isBuiltin { return !lhs.isBuiltin }
                return lhs.displayID < rhs.displayID
            }
        self.displays = parsed

        if !parsed.contains(where: { $0.displayID == selectedDisplayID }) {
            self.selectedDisplayID = parsed.first?.displayID ?? 0
        }
        refreshSelectedDetails()
    }

    func refreshSelectedDetails() {
        guard let sel = selectedDisplay else {
            logicalModes = []
            physicalModes = []
            colorElements = []
            currentEDID = nil
            parsedEDID = nil
            return
        }
        let did = sel.displayID
        self.logicalModes = HCDisplayBridge.listLogicalModes(forDisplay: did)
            .map { LogicalModeItem.fromDict($0) }
            .sorted { a, b in
                if a.logicalWidth != b.logicalWidth { return a.logicalWidth > b.logicalWidth }
                if a.logicalHeight != b.logicalHeight { return a.logicalHeight > b.logicalHeight }
                if a.scale != b.scale { return a.scale < b.scale }
                return a.refreshRate > b.refreshRate
            }
        self.physicalModes = HCDisplayBridge.listPhysicalModes(forDisplay: did)
            .map { PhysicalModeItem.fromDict($0) }
        self.colorElements = HCDisplayBridge.listIOMFBColorElements(forDisplay: did)
            .map { IOMFBColorElement.fromDict($0) }
        if let edid = HCDisplayBridge.readEDID(forDisplay: did) {
            self.currentEDID = edid
            self.parsedEDID = ParsedEDID.parse(edid, lang: appLanguage)
        } else {
            self.currentEDID = nil
            self.parsedEDID = nil
        }
    }

    func selectDisplay(_ id: CGDirectDisplayID) {
        selectedDisplayID = id
        refreshSelectedDetails()
    }

    func handleReconfiguration(displayID: CGDirectDisplayID, added: Bool, removed: Bool, modeChanged: Bool) {
        refreshAll()
        let currentExternals = Set(displays.filter { !$0.isBuiltin }.map { $0.displayID })
        let newlyAdded = currentExternals.subtracting(knownExternalIDs)
        knownExternalIDs = currentExternals

        if removed {
            appendLog(f("log.disconnected", displayID))
        }

        if autoGuardEnabled {
            var targets = newlyAdded
            if added && currentExternals.contains(displayID) {
                targets.insert(displayID)
            }
            for targetID in targets {
                if let last = lastAutoApplyAt[targetID], Date().timeIntervalSince(last) < 4.0 {
                    continue
                }
                lastAutoApplyAt[targetID] = Date()
                selectedDisplayID = targetID
                let name = displays.first(where: { $0.displayID == targetID })?.name ?? "External"
                appendLog(f("log.connectedAuto", name, autoGuardPreset.title(lang: appLanguage)))
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                    guard let self = self else { return }
                    self.refreshAll()
                    guard self.displays.contains(where: { $0.displayID == targetID }) else { return }
                    self.applyPreset(self.autoGuardPreset, to: targetID, disableDither: self.autoDisableDither, disableHDR: self.autoDisableHDR)
                }
            }
        }
    }

    func applyPreset(_ preset: SafePreset, to displayID: CGDirectDisplayID? = nil, disableDither: Bool = true, disableHDR: Bool = true) {
        guard let targetID = displayID ?? selectedDisplay?.displayID,
              let disp = displays.first(where: { $0.displayID == targetID }) else {
            appendLog(t("log.noTarget"), isError: true)
            return
        }
        if disp.isBuiltin {
            appendLog(t("log.builtinGuard"), isError: true)
            return
        }

        var notes: [String] = []

        if disableHDR && disp.supportsHDR {
            let r = HCDisplayBridge.setHDREnabled(false, forDisplay: targetID)
            if (r["ok"] as? NSNumber)?.boolValue == true { notes.append(t("log.hdrOff")) }
        }

        if disableDither {
            let r = HCDisplayBridge.setDitherEnabled(false, forDisplay: targetID)
            if (r["ok"] as? NSNumber)?.boolValue == true { notes.append(t("log.ditherOff")) }
        }

        let lModes = HCDisplayBridge.listLogicalModes(forDisplay: targetID).map { LogicalModeItem.fromDict($0) }
        if let bestLogical = pickBestLogicalMode(lModes, width: preset.targetWidth, height: preset.targetHeight, hz: preset.targetHz) {
            let r = HCDisplayBridge.setLogicalMode(bestLogical.modeNumber, forDisplay: targetID)
            if (r["ok"] as? NSNumber)?.boolValue == true {
                notes.append("\(bestLogical.logicalWidth)×\(bestLogical.logicalHeight)@\(bestLogical.hzLabel) 1x")
            }
        } else {
            notes.append(f("log.modeNotFound", preset.targetWidth, preset.targetHeight, Int(preset.targetHz)))
        }

        let pModes = HCDisplayBridge.listPhysicalModes(forDisplay: targetID).map { PhysicalModeItem.fromDict($0) }
        if let bestPhys = pickBestPhysicalMode(pModes, preset: preset) {
            let r = HCDisplayBridge.setPhysicalMode(at: bestPhys.index, forDisplay: targetID)
            if (r["ok"] as? NSNumber)?.boolValue == true {
                notes.append(bestPhys.colorMode)
            }
        } else {
            let hint = preset.wantsYCbCr422 ? "YCbCr422_8bit" : "RGB_8bit"
            let r = HCDisplayBridge.setPhysicalColorModeString(hint, forDisplay: targetID)
            if (r["ok"] as? NSNumber)?.boolValue == true {
                notes.append(hint)
            }
        }

        appendLog(f("log.appliedPreset", disp.name, preset.title(lang: appLanguage), notes.joined(separator: " · ")))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.refreshAll()
        }
    }

    private func pickBestLogicalMode(_ modes: [LogicalModeItem], width: Int, height: Int, hz: Double) -> LogicalModeItem? {
        let nonHiDPI = modes.filter { $0.scale == 1 && $0.logicalWidth == width && $0.logicalHeight == height }
        let candidates = nonHiDPI.isEmpty ? modes.filter { $0.logicalWidth == width && $0.logicalHeight == height } : nonHiDPI
        guard !candidates.isEmpty else { return nil }
        return candidates.sorted { a, b in
            let da = abs(a.refreshRate - hz)
            let db = abs(b.refreshRate - hz)
            if abs(da - db) > 0.2 { return da < db }
            if a.bitsPerSample != b.bitsPerSample { return a.bitsPerSample < b.bitsPerSample }
            if a.depth != b.depth { return a.depth < b.depth }
            return a.scale < b.scale
        }.first
    }

    private func pickBestPhysicalMode(_ modes: [PhysicalModeItem], preset: SafePreset) -> PhysicalModeItem? {
        guard !modes.isEmpty else { return nil }
        func score(_ m: PhysicalModeItem) -> Int {
            var s = 0
            if m.width == preset.targetWidth && m.height == preset.targetHeight { s += 200 }
            if abs(m.refreshRate - preset.targetHz) < 0.5 { s += 120 }
            if m.bitDepth == 8 || m.description.lowercased().contains("8bit") { s += 150 }
            if m.isSDR { s += 80 }
            if !m.isVRR { s += 30 }
            if !m.isVirtual { s += 20 }
            if preset.wantsYCbCr422 {
                if m.isYCbCr422 { s += 100 }
                else if m.isYCbCr { s += 40 }
            } else {
                if !m.isYCbCr { s += 90 }
            }
            if preset.wantsLimitedRange {
                if m.isLimitedRange { s += 50 }
            } else {
                if m.isFullRange { s += 50 }
            }
            return s
        }
        return modes.max(by: { score($0) < score($1) })
    }

    func setLogicalMode(_ mode: LogicalModeItem) {
        guard let disp = selectedDisplay else { return }
        let r = HCDisplayBridge.setLogicalMode(mode.modeNumber, forDisplay: disp.displayID)
        let ok = (r["ok"] as? NSNumber)?.boolValue ?? false
        appendLog(ok ? f("log.switchedLogical", mode.modeNumber) : (r["message"] as? String ?? t("log.opDone")), isError: !ok)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.refreshAll() }
    }

    func setPhysicalMode(_ mode: PhysicalModeItem) {
        guard let disp = selectedDisplay else { return }
        let r = HCDisplayBridge.setPhysicalMode(at: mode.index, forDisplay: disp.displayID)
        let ok = (r["ok"] as? NSNumber)?.boolValue ?? false
        appendLog(ok ? f("log.switchedPhysical", mode.description) : (r["message"] as? String ?? t("log.opDone")), isError: !ok)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in self?.refreshAll() }
    }

    func toggleHDR(_ enabled: Bool) {
        guard let disp = selectedDisplay else { return }
        let r = HCDisplayBridge.setHDREnabled(enabled, forDisplay: disp.displayID)
        let ok = (r["ok"] as? NSNumber)?.boolValue ?? false
        appendLog(ok ? t(enabled ? "log.hdrSetOn" : "log.hdrSetOff") : (r["message"] as? String ?? t("log.opDone")), isError: !ok)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.refreshAll() }
    }

    func toggleDither(_ enabled: Bool) {
        guard let disp = selectedDisplay else { return }
        let r = HCDisplayBridge.setDitherEnabled(enabled, forDisplay: disp.displayID)
        let ok = (r["ok"] as? NSNumber)?.boolValue ?? false
        appendLog(ok ? t(enabled ? "log.ditherSetOn" : "log.ditherSetOff") : (r["message"] as? String ?? t("log.opDone")), isError: !ok)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.refreshAll() }
    }

    func forceHPDReinit() {
        guard let disp = selectedDisplay else { return }
        let r = HCDisplayBridge.forceHotPlugReinit(forDisplay: disp.displayID)
        let ok = (r["ok"] as? NSNumber)?.boolValue ?? false
        appendLog(ok ? t("log.hpdSent") : (r["message"] as? String ?? t("log.opDone")), isError: !ok)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.refreshAll() }
    }

    func backupCurrentEDID() {
        guard let disp = selectedDisplay, let data = currentEDID else {
            appendLog(t("log.noEDID"), isError: true)
            return
        }
        let dir = backupDirectoryURL()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmmss"
        let safeName = disp.name.replacingOccurrences(of: "[^A-Za-z0-9_.-]+", with: "_", options: .regularExpression)
        let url = dir.appendingPathComponent("\(df.string(from: Date()))_\(safeName).edid")
        do {
            try data.write(to: url)
            appendLog(f("log.edidBackedUp", data.count, url.lastPathComponent))
        } catch {
            appendLog(f("log.edidBackupFail", error.localizedDescription), isError: true)
        }
    }

    func injectBuiltInCleanEDID() {
        guard let disp = selectedDisplay else { return }
        if currentEDID != nil {
            backupCurrentEDID()
        }
        guard let cleanData = loadBundledCleanEDID() else {
            appendLog(t("log.cleanEDIDMissing"), isError: true)
            return
        }
        let r = HCDisplayBridge.applyVirtualEDID(cleanData, forDisplay: disp.displayID)
        let ok = (r["ok"] as? NSNumber)?.boolValue ?? false
        appendLog(ok ? f("log.edidInjected", cleanData.count) : (r["message"] as? String ?? t("log.opDone")), isError: !ok)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.refreshAll() }
    }

    func injectCustomEDIDFile(url: URL) {
        guard let disp = selectedDisplay else { return }
        do {
            let data = try Data(contentsOf: url)
            let r = HCDisplayBridge.applyVirtualEDID(data, forDisplay: disp.displayID)
            let ok = (r["ok"] as? NSNumber)?.boolValue ?? false
            appendLog(ok ? f("log.edidInjected", data.count) : (r["message"] as? String ?? t("log.opDone")), isError: !ok)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.refreshAll() }
        } catch {
            appendLog(f("log.customEDIDFail", error.localizedDescription), isError: true)
        }
    }

    func restoreFactoryEDID() {
        guard let disp = selectedDisplay else { return }
        let r = HCDisplayBridge.restoreFactoryEDID(forDisplay: disp.displayID)
        let ok = (r["ok"] as? NSNumber)?.boolValue ?? false
        appendLog(ok ? t("log.edidRestored") : (r["message"] as? String ?? t("log.opDone")), isError: !ok)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.refreshAll() }
    }

    func scanKernelLinkHealth(minutes: Int = 10) {
        guard !isScanningLogs else { return }
        isScanningLogs = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let pred = """
            process == "kernel" AND (eventMessage CONTAINS "HPD state changed" OR eventMessage CONTAINS "asking for" OR eventMessage CONTAINS "CR FAIL" OR eventMessage CONTAINS "FRL" OR eventMessage CONTAINS "HDCP Startup Failed" OR eventMessage CONTAINS "abortHDCPNegotiation" OR eventMessage CONTAINS "unplug_gated" OR eventMessage CONTAINS "Bcaps")
            """
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/log")
            proc.arguments = ["show", "--last", "\(minutes)m", "--predicate", pred, "--style", "compact"]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = Pipe()
            var output = ""
            do {
                try proc.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                output = String(data: data, encoding: .utf8) ?? ""
            } catch {
                output = "Log read error: \(error.localizedDescription)"
            }

            var filtered: [String] = []
            var frl = 0, cr = 0, hdcp = 0, hpd = 0
            var lanes: Int? = nil

            for line in output.components(separatedBy: .newlines) {
                if line.isEmpty || line.hasPrefix("Timestamp") || line.contains("ForwardMessage") { continue }
                filtered.append(line)
                if line.contains("FRL") && (line.contains("failed") || line.contains("timed out") || line.contains("not valid") || line.contains("Unable")) {
                    frl += 1
                }
                if line.contains("CR FAIL") { cr += 1 }
                if line.contains("HDCP") || line.contains("Bcaps") { hdcp += 1 }
                if line.contains("HPD state changed") || line.contains("unplug_gated") { hpd += 1 }
                if line.contains("asking for 2 lanes") { lanes = 2 }
                else if line.contains("asking for 4 lanes") { lanes = 4 }
            }

            let report = LinkHealthReport(
                timestamp: Date(),
                windowMinutes: minutes,
                frlErrors: frl,
                crFails: cr,
                hdcpErrors: hdcp,
                hpdEvents: hpd,
                detectedLanes: lanes,
                lines: Array(filtered.suffix(120))
            )

            DispatchQueue.main.async {
                guard let self = self else { return }
                self.linkHealth = report
                self.isScanningLogs = false
                self.appendLog(self.f("log.scanDone", minutes, filtered.count))
            }
        }
    }

    private func backupDirectoryURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("SafeDisplay/EDIDBackups", isDirectory: true)
    }

    private func loadBundledCleanEDID() -> Data? {
        if let url = Bundle.main.url(forResource: "clean-1080p-8bit-hdmi14", withExtension: "edid"),
           let data = try? Data(contentsOf: url) {
            return data
        }
        let sibling = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Resources/clean-1080p-8bit-hdmi14.edid")
        return try? Data(contentsOf: sibling)
    }
}
