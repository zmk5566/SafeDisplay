import SwiftUI
import UniformTypeIdentifiers

enum DetailTab: String, CaseIterable, Identifiable {
    case modes
    case physical
    case health

    var id: String { rawValue }

    func title(lang: AppLanguage) -> String {
        switch self {
        case .modes: return L10n.t("tab.modes", lang: lang)
        case .physical: return L10n.t("tab.physical", lang: lang)
        case .health: return L10n.t("tab.health", lang: lang)
        }
    }

    var icon: String {
        switch self {
        case .modes: return "display"
        case .physical: return "slider.horizontal.3"
        case .health: return "waveform.path.ecg"
        }
    }
}

struct ContentView: View {
    @ObservedObject var manager: DisplayManager
    @State private var selectedTab: DetailTab = .modes
    @State private var onlyNonHiDPI: Bool = false
    @State private var modeSearch: String = ""
    @State private var logWindowMinutes: Int = 10
    @State private var showEDIDImporter: Bool = false

    private var lang: AppLanguage { manager.appLanguage }

    var body: some View {
        HStack(spacing: 0) {
            sidebarView
                .frame(width: 265)
            Divider()
            detailView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 960, minHeight: 640)
        .fileImporter(
            isPresented: $showEDIDImporter,
            allowedContentTypes: [.data],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                manager.injectCustomEDIDFile(url: url)
            }
        }
    }

    private var sidebarView: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text(manager.f("sidebar.displays", manager.displays.count))
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.top, 14)

                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(manager.displays) { d in
                            let warns = d.warnings(lang: lang)
                            let isSelected = (manager.selectedDisplayID == d.displayID)
                            Button {
                                manager.selectDisplay(d.displayID)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: d.isBuiltin ? "laptopcomputer" : "tv")
                                        .font(.title3)
                                        .foregroundStyle(isSelected ? Color.white : (d.isBuiltin ? Color.secondary : Color.accentColor))
                                        .frame(width: 24)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 5) {
                                            Text(d.name)
                                                .fontWeight(.medium)
                                                .foregroundStyle(isSelected ? Color.white : Color.primary)
                                                .lineLimit(1)
                                            if !d.isBuiltin {
                                                Text(manager.t("sidebar.externalBadge"))
                                                    .font(.caption2)
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(isSelected ? Color.white.opacity(0.22) : Color.accentColor.opacity(0.18))
                                                    .foregroundStyle(isSelected ? Color.white : Color.accentColor)
                                                    .cornerRadius(4)
                                            }
                                        }
                                        Text("\(String(d.logicalWidth))×\(String(d.logicalHeight)) @ \(Int(d.refreshRate.rounded()))Hz · \(d.wireBitDepth)-bit")
                                            .font(.caption)
                                            .foregroundStyle(isSelected ? Color.white.opacity(0.85) : Color.secondary)
                                    }
                                    Spacer()
                                    if !warns.isEmpty {
                                        Image(systemName: "exclamationmark.triangle.fill")
                                            .foregroundStyle(isSelected ? Color.yellow : Color.orange)
                                            .help(warns.joined(separator: "\n"))
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(isSelected ? Color.accentColor : Color.clear)
                                .cornerRadius(8)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                }
            }
            .frame(maxHeight: .infinity)
            .background(Color(nsColor: .underPageBackgroundColor))

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(manager.t("sidebar.autoGuard"), systemImage: "shield.checkered")
                        .font(.subheadline.bold())
                    Spacer()
                    Toggle("", isOn: $manager.autoGuardEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                if manager.autoGuardEnabled {
                    Picker(manager.t("sidebar.autoPreset"), selection: $manager.autoGuardPreset) {
                        ForEach(SafePreset.allCases) { p in
                            Text(p.title(lang: lang)).tag(p)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)

                    HStack(spacing: 12) {
                        Toggle(manager.t("sidebar.autoDither"), isOn: $manager.autoDisableDither)
                            .controlSize(.small)
                        Toggle(manager.t("sidebar.autoHDR"), isOn: $manager.autoDisableHDR)
                            .controlSize(.small)
                    }
                }

                Divider()

                HStack(spacing: 6) {
                    Image(systemName: "globe")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker(manager.t("lang.label"), selection: $manager.appLanguage) {
                        ForEach(AppLanguage.allCases) { l in
                            Text(l.nativeName).tag(l)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                }

                HStack {
                    Button {
                        manager.refreshAll()
                        manager.appendLog(manager.t("log.refreshed"))
                    } label: {
                        Label(manager.t("sidebar.refresh"), systemImage: "arrow.clockwise")
                    }
                    .controlSize(.small)

                    Spacer()

                    Text("v1.0.0")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .background(Color(nsColor: .controlBackgroundColor))
        }
    }

    @ViewBuilder
    private var detailView: some View {
        VStack(spacing: 0) {
            if let disp = manager.selectedDisplay {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(disp.name)
                                .font(.title2.bold())
                                .lineLimit(1)
                            Text("ID: \(disp.displayID)")
                                .font(.caption.monospaced())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.secondary.opacity(0.15))
                                .cornerRadius(4)
                            if disp.isBuiltin {
                                Text(manager.t("sidebar.builtinBadge"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Text(manager.t("sidebar.externalType"))
                                    .font(.caption.bold())
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        Text("UUID: \(disp.uuid) · Vendor 0x\(String(format: "%04X", disp.vendor)) · Model 0x\(String(format: "%04X", disp.model))")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    Picker("", selection: $selectedTab) {
                        ForEach(DetailTab.allCases) { tab in
                            Label(tab.title(lang: lang), systemImage: tab.icon).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 340)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(Color(nsColor: .windowBackgroundColor))

                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        switch selectedTab {
                        case .modes:
                            modesTab(disp)
                        case .physical:
                            physicalAndEDIDTab(disp)
                        case .health:
                            linkHealthTab(disp)
                        }
                    }
                    .padding(16)
                }
            } else {
                ContentUnavailableView(manager.t("sidebar.noDisplay"), systemImage: "display.trianglebadge.exclamationmark")
            }

            Divider()

            HStack(spacing: 8) {
                Circle()
                    .fill(manager.statusIsError ? Color.red : Color.green)
                    .frame(width: 8, height: 8)
                Text(manager.statusBanner)
                    .font(.caption)
                    .lineLimit(1)
                Spacer()
                if manager.externalDisplays.isEmpty {
                    Text(manager.t("status.waitingExternal"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(manager.f("status.externalCount", manager.externalDisplays.count))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(nsColor: .controlBackgroundColor))
        }
    }

    // MARK: - Tab 1: Modes & Presets
    @ViewBuilder
    private func modesTab(_ disp: DisplayItem) -> some View {
        let warns = disp.warnings(lang: lang)
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 20) {
                    signalMetric(
                        manager.t("modes.logicalRes"),
                        "\(String(disp.logicalWidth)) × \(String(disp.logicalHeight))",
                        sub: disp.scale >= 2 ? manager.f("modes.scaleHiDPI", disp.scale) : manager.t("modes.scaleNative")
                    )
                    signalMetric(
                        manager.t("modes.physicalPixels"),
                        "\(String(disp.pixelWidth)) × \(String(disp.pixelHeight))",
                        sub: String(format: "%.2f Hz", disp.refreshRate)
                    )
                    signalMetric(
                        manager.t("modes.colorDepth"),
                        "\(disp.wireBitDepth)-bit \(disp.wireIsYCbCr ? "YCbCr" : "RGB")",
                        sub: disp.wireColorMode
                    )
                    signalMetric(
                        manager.t("modes.hdrDither"),
                        disp.hdrEnabled ? manager.t("modes.hdrOn") : manager.t("modes.sdr"),
                        sub: disp.ditherSupported
                            ? (disp.ditherEnabled ? manager.t("modes.ditherOn") : manager.t("modes.ditherOff"))
                            : manager.t("modes.ditherUnknown")
                    )
                }

                if !disp.wireDescription.isEmpty {
                    Text(manager.f("modes.caWireLabel", disp.wireDescription))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                if !warns.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(warns, id: \.self) { w in
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                Text(w)
                                    .font(.caption)
                            }
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12))
                    .cornerRadius(6)
                }
            }
            .padding(4)
        } label: {
            Label(manager.t("modes.signalTitle"), systemImage: "antenna.radiowaves.left.and.right")
        }

        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(SafePreset.allCases) { preset in
                        Button {
                            manager.applyPreset(preset, to: disp.displayID)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(preset.title(lang: lang))
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                Text(preset.subtitle(lang: lang))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(Color(nsColor: .controlBackgroundColor))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                            )
                            .cornerRadius(8)
                        }
                        .buttonStyle(.plain)
                        .disabled(disp.isBuiltin)
                    }
                }

                Divider()

                HStack(spacing: 16) {
                    Toggle(manager.t("modes.toggleDither"), isOn: Binding(
                        get: { disp.ditherEnabled },
                        set: { manager.toggleDither($0) }
                    ))
                    .disabled(!disp.ditherSupported)

                    Toggle(manager.t("modes.toggleHDR"), isOn: Binding(
                        get: { disp.hdrEnabled },
                        set: { manager.toggleHDR($0) }
                    ))
                    .disabled(!disp.supportsHDR)

                    Spacer()

                    Button {
                        manager.forceHPDReinit()
                    } label: {
                        Label(manager.t("modes.hpdReset"), systemImage: "bolt.horizontal.circle")
                    }
                    .disabled(disp.isBuiltin)
                    .help(manager.t("modes.hpdHelp"))
                }
            }
            .padding(4)
        } label: {
            Label(manager.t(disp.isBuiltin ? "modes.presetsTitleBuiltin" : "modes.presetsTitleExt"), systemImage: "sparkles")
        }

        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Toggle(manager.t("modes.onlyNonHiDPI"), isOn: $onlyNonHiDPI)
                    Spacer()
                    TextField(manager.t("modes.searchPlaceholder"), text: $modeSearch)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 260)
                }

                let filtered = manager.logicalModes.filter { m in
                    if onlyNonHiDPI && m.scale != 1 { return false }
                    if modeSearch.trimmingCharacters(in: .whitespaces).isEmpty { return true }
                    let q = modeSearch.lowercased()
                    let text = "\(m.logicalWidth)x\(m.logicalHeight) \(m.pixelWidth)x\(m.pixelHeight) \(m.hzLabel) \(m.scale)x \(m.bitsPerSample)bit".lowercased()
                    return text.contains(q)
                }

                if filtered.isEmpty {
                    Text(manager.t("modes.noMatch"))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 12)
                } else {
                    VStack(spacing: 4) {
                        ForEach(filtered) { m in
                            HStack {
                                Image(systemName: m.isCurrent ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(m.isCurrent ? Color.accentColor : Color.secondary.opacity(0.4))
                                Text("\(String(m.logicalWidth)) × \(String(m.logicalHeight))")
                                    .font(.system(.body, design: .monospaced).weight(m.isCurrent ? .bold : .regular))
                                    .frame(width: 115, alignment: .leading)
                                Text(manager.f("modes.physPrefix", m.pixelWidth, m.pixelHeight))
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 130, alignment: .leading)
                                Text(m.hzLabel)
                                    .font(.caption.monospaced())
                                    .frame(width: 65, alignment: .leading)
                                Text(m.scale >= 2 ? "\(m.scale)x HiDPI" : manager.t("modes.native1x"))
                                    .font(.caption)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background((m.scale == 1 ? Color.green : Color.blue).opacity(0.14))
                                    .foregroundStyle(m.scale == 1 ? Color.green : Color.blue)
                                    .cornerRadius(4)
                                Text("\(m.bitsPerSample)-bit (d=\(m.depth))")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                if m.isNative {
                                    Text("Native")
                                        .font(.caption2)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.secondary.opacity(0.15))
                                        .cornerRadius(3)
                                }
                                Spacer()
                                Button(manager.t(m.isCurrent ? "modes.current" : "modes.switch")) {
                                    manager.setLogicalMode(m)
                                }
                                .controlSize(.small)
                                .disabled(m.isCurrent)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(m.isCurrent ? Color.accentColor.opacity(0.08) : Color.clear)
                            .cornerRadius(6)
                        }
                    }
                }
            }
            .padding(4)
        } label: {
            Label(manager.f("modes.allModesTitle", manager.logicalModes.count), systemImage: "list.bullet.rectangle")
        }
    }

    // MARK: - Tab 2: Physical Color Modes & EDID
    @ViewBuilder
    private func physicalAndEDIDTab(_ disp: DisplayItem) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Text(manager.t("phys.desc"))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if manager.physicalModes.isEmpty {
                    Text(manager.t("phys.empty"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                } else {
                    ForEach(manager.physicalModes) { pm in
                        HStack {
                            Image(systemName: pm.isCurrent ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(pm.isCurrent ? Color.accentColor : Color.secondary.opacity(0.4))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(String(pm.width))×\(String(pm.height)) @ \(String(format: "%.2f", pm.refreshRate))Hz · \(pm.bitDepth)-bit · \(pm.colorMode)")
                                    .font(.system(.callout, design: .monospaced).weight(pm.isCurrent ? .bold : .regular))
                                Text(pm.description)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(manager.t(pm.isCurrent ? "phys.active" : "phys.forceSwitch")) {
                                manager.setPhysicalMode(pm)
                            }
                            .controlSize(.small)
                            .disabled(pm.isCurrent)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(pm.isCurrent ? Color.accentColor.opacity(0.08) : Color.clear)
                        .cornerRadius(6)
                    }
                }
            }
            .padding(4)
        } label: {
            Label(manager.f("phys.title", manager.physicalModes.count), systemImage: "cpu")
        }

        if !manager.colorElements.isEmpty {
            GroupBox {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(manager.colorElements) { ce in
                        HStack {
                            Text("#\(ce.id)")
                                .font(.caption.monospaced())
                                .frame(width: 34, alignment: .leading)
                            Text("\(ce.depth)-bit")
                                .font(.caption.bold())
                                .foregroundStyle(ce.depth <= 8 ? .green : .orange)
                                .frame(width: 50, alignment: .leading)
                            Text(ce.pixelEncoding)
                                .font(.caption.monospaced())
                                .frame(width: 95, alignment: .leading)
                            Text(ce.dynamicRange)
                                .font(.caption)
                                .frame(width: 65, alignment: .leading)
                            Text(ce.eotf)
                                .font(.caption)
                                .frame(width: 85, alignment: .leading)
                            Text(ce.supportsDSC ? "DSC" : manager.t("phys.noCompression"))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("Score \(ce.score)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(4)
            } label: {
                Label(manager.t("phys.iomfbTitle"), systemImage: "square.stack.3d.up")
            }
        }

        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Button {
                        manager.injectBuiltInCleanEDID()
                    } label: {
                        Label(manager.t("edid.injectClean"), systemImage: "wand.and.stars")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(disp.isBuiltin)

                    Button {
                        manager.restoreFactoryEDID()
                    } label: {
                        Label(manager.t("edid.restore"), systemImage: "arrow.uturn.backward")
                    }
                    .disabled(disp.isBuiltin)

                    Button {
                        showEDIDImporter = true
                    } label: {
                        Label(manager.t("edid.import"), systemImage: "folder")
                    }
                    .disabled(disp.isBuiltin)

                    Button {
                        manager.backupCurrentEDID()
                    } label: {
                        Label(manager.t("edid.backup"), systemImage: "square.and.arrow.down")
                    }
                    .disabled(manager.currentEDID == nil)
                }

                if let edid = manager.parsedEDID {
                    Divider()
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                        Text(manager.f("edid.mfg", edid.manufacturer, edid.productCode)).font(.caption)
                        Text(manager.f("edid.name", edid.productName)).font(.caption)
                        Text(manager.f("edid.version", edid.version, edid.rawSize)).font(.caption)
                        Text(manager.f("edid.bitDepth", edid.bitDepthNote)).font(.caption)
                        Text(manager.f("edid.prefTiming", edid.preferredTiming)).font(.caption)
                        Text(manager.f("edid.extCount", edid.extensionCount)).font(.caption)
                    }
                    HStack(spacing: 10) {
                        riskPill("Deep Color 10/12-bit", risky: edid.hasDeepColorRisk)
                        riskPill("HDMI 2.1 FRL", risky: edid.hasHDMI21FRLRisk)
                        riskPill("HDR", risky: edid.hasHDRMetadata)
                    }
                    DisclosureGroup(manager.t("edid.hexDisclosure")) {
                        Text(edid.hexPreview)
                            .font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(Color(nsColor: .textBackgroundColor))
                            .cornerRadius(6)
                    }
                } else {
                    Text(manager.t("edid.unavailable"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(4)
        } label: {
            Label(manager.t("edid.title"), systemImage: "memorychip")
        }
    }

    // MARK: - Tab 3: Link Health Diagnostics
    @ViewBuilder
    private func linkHealthTab(_ disp: DisplayItem) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Picker(manager.t("health.window"), selection: $logWindowMinutes) {
                        Text(manager.f("health.lastMin", 5)).tag(5)
                        Text(manager.f("health.lastMin", 10)).tag(10)
                        Text(manager.f("health.lastMin", 30)).tag(30)
                        Text(manager.f("health.lastMin", 60)).tag(60)
                    }
                    .frame(width: 230)

                    Button {
                        manager.scanKernelLinkHealth(minutes: logWindowMinutes)
                    } label: {
                        Label(manager.t(manager.isScanningLogs ? "health.scanning" : "health.scanNow"), systemImage: "magnifyingglass")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(manager.isScanningLogs)

                    Spacer()
                }

                if let report = manager.linkHealth {
                    HStack(spacing: 12) {
                        healthCounter(manager.t("health.frlErrors"), count: report.frlErrors, warnWhenPositive: true)
                        healthCounter(manager.t("health.crFails"), count: report.crFails, warnWhenPositive: true)
                        healthCounter(manager.t("health.hdcpErrors"), count: report.hdcpErrors, warnWhenPositive: true)
                        healthCounter(manager.t("health.hpdEvents"), count: report.hpdEvents, warnWhenPositive: report.hpdEvents > 2)
                        if let lanes = report.detectedLanes {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(manager.t("health.dpLanes"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text("\(lanes) lanes")
                                    .font(.title3.bold())
                                    .foregroundStyle(lanes <= 2 ? .orange : .green)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background((lanes <= 2 ? Color.orange : Color.green).opacity(0.12))
                            .cornerRadius(8)
                        }
                    }

                    if report.detectedLanes == 2 {
                        Text(manager.t("health.twoLanesWarn"))
                            .font(.caption)
                            .padding(8)
                            .background(Color.orange.opacity(0.12))
                            .cornerRadius(6)
                    }

                    if report.lines.isEmpty {
                        Text(manager.f("health.clean", report.windowMinutes))
                            .font(.callout)
                            .foregroundStyle(.green)
                    } else {
                        ScrollView {
                            Text(report.lines.joined(separator: "\n"))
                                .font(.system(.caption2, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(height: 260)
                        .padding(8)
                        .background(Color(nsColor: .textBackgroundColor))
                        .cornerRadius(6)
                    }
                } else {
                    Text(manager.t("health.hint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(4)
        } label: {
            Label(manager.t("health.title"), systemImage: "stethoscope")
        }

        GroupBox {
            if manager.activityLog.isEmpty {
                Text(manager.t("health.noActivity")).font(.caption).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(manager.activityLog.prefix(15), id: \.self) { line in
                        Text(line)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(4)
            }
        } label: {
            Label(manager.t("health.activityTitle"), systemImage: "clock.arrow.circlepath")
        }
    }

    private func signalMetric(_ title: String, _ value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline.monospacedDigit())
            Text(sub).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func riskPill(_ label: String, risky: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: risky ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
            Text(manager.f(risky ? "edid.riskYes" : "edid.riskNo", label))
        }
        .font(.caption)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background((risky ? Color.orange : Color.green).opacity(0.14))
        .foregroundStyle(risky ? Color.orange : Color.green)
        .cornerRadius(5)
    }

    private func healthCounter(_ title: String, count: Int, warnWhenPositive: Bool) -> some View {
        let warn = warnWhenPositive && count > 0
        return VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text("\(count)").font(.title3.bold()).foregroundStyle(warn ? .orange : .green)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background((warn ? Color.orange : Color.green).opacity(0.12))
        .cornerRadius(8)
    }
}
