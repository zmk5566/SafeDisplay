import Foundation
import CoreGraphics

enum SafePreset: String, CaseIterable, Identifiable {
    case rgb8Full = "rgb8-full"
    case rgb8Limited = "rgb8-limited"
    case ycbcr422 = "ycbcr422"
    case hz50 = "50hz"

    var id: String { rawValue }

    func title(lang: AppLanguage) -> String {
        switch self {
        case .rgb8Full: return L10n.t("preset.rgb8Full.title", lang: lang)
        case .rgb8Limited: return L10n.t("preset.rgb8Limited.title", lang: lang)
        case .ycbcr422: return L10n.t("preset.ycbcr422.title", lang: lang)
        case .hz50: return L10n.t("preset.hz50.title", lang: lang)
        }
    }

    func subtitle(lang: AppLanguage) -> String {
        switch self {
        case .rgb8Full: return L10n.t("preset.rgb8Full.sub", lang: lang)
        case .rgb8Limited: return L10n.t("preset.rgb8Limited.sub", lang: lang)
        case .ycbcr422: return L10n.t("preset.ycbcr422.sub", lang: lang)
        case .hz50: return L10n.t("preset.hz50.sub", lang: lang)
        }
    }

    var targetWidth: Int { 1920 }
    var targetHeight: Int { 1080 }
    var targetHz: Double { self == .hz50 ? 50.0 : 60.0 }
    var wantsYCbCr422: Bool { self == .ycbcr422 }
    var wantsLimitedRange: Bool { self != .rgb8Full }
}

struct DisplayItem: Identifiable, Hashable {
    let displayID: CGDirectDisplayID
    let uuid: String
    let name: String
    let isBuiltin: Bool
    let isMain: Bool
    let vendor: UInt32
    let model: UInt32
    let serial: UInt32
    let logicalWidth: Int
    let logicalHeight: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let scale: Int
    let refreshRate: Double
    let currentModeNumber: Int32
    let depth: Int
    let bitsPerSample: Int
    let wireDescription: String
    let wireColorMode: String
    let wireHdrMode: String
    let wireBitDepth: Int
    let wireIsYCbCr: Bool
    let wireIsVRR: Bool
    let forceFRLEnabled: Bool
    let transport: String
    let physicalModeCount: Int
    let supportsHDR: Bool
    let hdrEnabled: Bool
    let ditherSupported: Bool
    let ditherEnabled: Bool

    var id: CGDirectDisplayID { displayID }

    func warnings(lang: AppLanguage) -> [String] {
        guard !isBuiltin else { return [] }
        var list: [String] = []
        if wireBitDepth > 8 || wireDescription.localizedCaseInsensitiveContains("10bit") || wireColorMode.localizedCaseInsensitiveContains("10bit") {
            list.append(L10n.t("warn.10bit", lang: lang))
        }
        if scale >= 2 && pixelWidth >= 3000 {
            list.append(L10n.f("warn.hidpi4k", lang: lang, scale, pixelWidth, pixelHeight))
        }
        if hdrEnabled || wireHdrMode.localizedCaseInsensitiveContains("hdr") {
            list.append(L10n.t("warn.hdr", lang: lang))
        }
        if wireIsVRR {
            list.append(L10n.t("warn.vrr", lang: lang))
        }
        if ditherSupported && ditherEnabled {
            list.append(L10n.t("warn.dither", lang: lang))
        }
        return list
    }

    static func fromDict(_ d: [String: Any]) -> DisplayItem {
        DisplayItem(
            displayID: CGDirectDisplayID((d["displayID"] as? NSNumber)?.uint32Value ?? 0),
            uuid: d["uuid"] as? String ?? "",
            name: d["name"] as? String ?? "Display",
            isBuiltin: (d["isBuiltin"] as? NSNumber)?.boolValue ?? false,
            isMain: (d["isMain"] as? NSNumber)?.boolValue ?? false,
            vendor: (d["vendor"] as? NSNumber)?.uint32Value ?? 0,
            model: (d["model"] as? NSNumber)?.uint32Value ?? 0,
            serial: (d["serial"] as? NSNumber)?.uint32Value ?? 0,
            logicalWidth: (d["logicalWidth"] as? NSNumber)?.intValue ?? 0,
            logicalHeight: (d["logicalHeight"] as? NSNumber)?.intValue ?? 0,
            pixelWidth: (d["pixelWidth"] as? NSNumber)?.intValue ?? 0,
            pixelHeight: (d["pixelHeight"] as? NSNumber)?.intValue ?? 0,
            scale: (d["scale"] as? NSNumber)?.intValue ?? 1,
            refreshRate: (d["refreshRate"] as? NSNumber)?.doubleValue ?? 0,
            currentModeNumber: (d["currentModeNumber"] as? NSNumber)?.int32Value ?? -1,
            depth: (d["depth"] as? NSNumber)?.intValue ?? 8,
            bitsPerSample: (d["bitsPerSample"] as? NSNumber)?.intValue ?? 8,
            wireDescription: d["wireDescription"] as? String ?? "",
            wireColorMode: d["wireColorMode"] as? String ?? "auto",
            wireHdrMode: d["wireHdrMode"] as? String ?? "SDR",
            wireBitDepth: (d["wireBitDepth"] as? NSNumber)?.intValue ?? 8,
            wireIsYCbCr: (d["wireIsYCbCr"] as? NSNumber)?.boolValue ?? false,
            wireIsVRR: (d["wireIsVRR"] as? NSNumber)?.boolValue ?? false,
            forceFRLEnabled: (d["forceFRLEnabled"] as? NSNumber)?.boolValue ?? false,
            transport: d["transport"] as? String ?? "Unknown",
            physicalModeCount: (d["physicalModeCount"] as? NSNumber)?.intValue ?? 0,
            supportsHDR: (d["supportsHDR"] as? NSNumber)?.boolValue ?? false,
            hdrEnabled: (d["hdrEnabled"] as? NSNumber)?.boolValue ?? false,
            ditherSupported: (d["ditherSupported"] as? NSNumber)?.boolValue ?? false,
            ditherEnabled: (d["ditherEnabled"] as? NSNumber)?.boolValue ?? true
        )
    }
}

struct LogicalModeItem: Identifiable, Hashable {
    let modeNumber: Int32
    let logicalWidth: Int
    let logicalHeight: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let scale: Int
    let refreshRate: Double
    let depth: Int
    let bitsPerSample: Int
    let isCurrent: Bool
    let isDefault: Bool
    let isSafe: Bool
    let isNative: Bool

    var id: Int32 { modeNumber }

    var hzLabel: String {
        if abs(refreshRate - refreshRate.rounded()) < 0.05 {
            return String(format: "%.0f Hz", refreshRate)
        }
        return String(format: "%.2f Hz", refreshRate)
    }

    static func fromDict(_ d: [String: Any]) -> LogicalModeItem {
        LogicalModeItem(
            modeNumber: (d["modeNumber"] as? NSNumber)?.int32Value ?? -1,
            logicalWidth: (d["logicalWidth"] as? NSNumber)?.intValue ?? 0,
            logicalHeight: (d["logicalHeight"] as? NSNumber)?.intValue ?? 0,
            pixelWidth: (d["pixelWidth"] as? NSNumber)?.intValue ?? 0,
            pixelHeight: (d["pixelHeight"] as? NSNumber)?.intValue ?? 0,
            scale: (d["scale"] as? NSNumber)?.intValue ?? 1,
            refreshRate: (d["refreshRate"] as? NSNumber)?.doubleValue ?? 0,
            depth: (d["depth"] as? NSNumber)?.intValue ?? 8,
            bitsPerSample: (d["bitsPerSample"] as? NSNumber)?.intValue ?? 8,
            isCurrent: (d["isCurrent"] as? NSNumber)?.boolValue ?? false,
            isDefault: (d["isDefault"] as? NSNumber)?.boolValue ?? false,
            isSafe: (d["isSafe"] as? NSNumber)?.boolValue ?? false,
            isNative: (d["isNative"] as? NSNumber)?.boolValue ?? false
        )
    }
}

struct PhysicalModeItem: Identifiable, Hashable {
    let index: Int
    let width: Int
    let height: Int
    let refreshRate: Double
    let colorMode: String
    let bitDepth: Int
    let isYCbCr: Bool
    let hdrMode: String
    let colorGamut: String
    let isVRR: Bool
    let highBandwidth: Bool
    let isVirtual: Bool
    let description: String
    let isCurrent: Bool

    var id: Int { index }

    var isSDR: Bool {
        let lower = (hdrMode + " " + description).lowercased()
        return !lower.contains("hdr") && !lower.contains("dolby") && !lower.contains("hlg")
    }

    var isLimitedRange: Bool {
        (colorMode + " " + description).lowercased().contains("limited")
    }

    var isFullRange: Bool {
        (colorMode + " " + description).lowercased().contains("full")
    }

    var isYCbCr422: Bool {
        let s = (colorMode + " " + description).lowercased()
        return s.contains("422")
    }

    static func fromDict(_ d: [String: Any]) -> PhysicalModeItem {
        PhysicalModeItem(
            index: (d["index"] as? NSNumber)?.intValue ?? 0,
            width: (d["width"] as? NSNumber)?.intValue ?? 0,
            height: (d["height"] as? NSNumber)?.intValue ?? 0,
            refreshRate: (d["refreshRate"] as? NSNumber)?.doubleValue ?? 0,
            colorMode: d["colorMode"] as? String ?? "unknown",
            bitDepth: (d["bitDepth"] as? NSNumber)?.intValue ?? 8,
            isYCbCr: (d["isYCbCr"] as? NSNumber)?.boolValue ?? false,
            hdrMode: d["hdrMode"] as? String ?? "SDR",
            colorGamut: d["colorGamut"] as? String ?? "",
            isVRR: (d["isVRR"] as? NSNumber)?.boolValue ?? false,
            highBandwidth: (d["highBandwidth"] as? NSNumber)?.boolValue ?? false,
            isVirtual: (d["isVirtual"] as? NSNumber)?.boolValue ?? false,
            description: d["description"] as? String ?? "",
            isCurrent: (d["isCurrent"] as? NSNumber)?.boolValue ?? false
        )
    }
}

struct IOMFBColorElement: Identifiable, Hashable {
    let id: Int
    let depth: Int
    let pixelEncoding: String
    let dynamicRange: String
    let eotf: String
    let supportsDSC: Bool
    let score: Int

    static func fromDict(_ d: [String: Any]) -> IOMFBColorElement {
        IOMFBColorElement(
            id: (d["id"] as? NSNumber)?.intValue ?? 0,
            depth: (d["depth"] as? NSNumber)?.intValue ?? 8,
            pixelEncoding: d["pixelEncoding"] as? String ?? "RGB",
            dynamicRange: d["dynamicRange"] as? String ?? "Full",
            eotf: d["eotf"] as? String ?? "SDR",
            supportsDSC: (d["supportsDSC"] as? NSNumber)?.boolValue ?? false,
            score: (d["score"] as? NSNumber)?.intValue ?? 0
        )
    }
}

struct ParsedEDID {
    let rawSize: Int
    let manufacturer: String
    let productCode: String
    let productName: String
    let version: String
    let bitDepthNote: String
    let preferredTiming: String
    let extensionCount: Int
    let hasDeepColorRisk: Bool
    let hasHDMI21FRLRisk: Bool
    let hasHDRMetadata: Bool
    let hexPreview: String

    static func parse(_ data: Data, lang: AppLanguage) -> ParsedEDID? {
        guard data.count >= 128 else { return nil }
        let b = [UInt8](data)
        let mfgRaw = (UInt16(b[8]) << 8) | UInt16(b[9])
        let c1 = Character(UnicodeScalar(Int((mfgRaw >> 10) & 0x1F) + 64) ?? UnicodeScalar(63))
        let c2 = Character(UnicodeScalar(Int((mfgRaw >> 5) & 0x1F) + 64) ?? UnicodeScalar(63))
        let c3 = Character(UnicodeScalar(Int(mfgRaw & 0x1F) + 64) ?? UnicodeScalar(63))
        let mfg = "\(c1)\(c2)\(c3)"
        let prodCode = String(format: "0x%04X", UInt16(b[10]) | (UInt16(b[11]) << 8))
        let ver = "\(b[18]).\(b[19])"

        var bitNote = L10n.t("edid.notDeclared13", lang: lang)
        if b[18] == 1 && b[19] >= 4 && (b[20] & 0x80) != 0 {
            let depthBits = (b[20] >> 4) & 0x07
            switch depthBits {
            case 1: bitNote = "6-bit"
            case 2: bitNote = "8-bit"
            case 3: bitNote = "10-bit"
            case 4: bitNote = "12-bit"
            case 5: bitNote = "14-bit"
            case 6: bitNote = "16-bit"
            default: bitNote = L10n.t("edid.unspecified", lang: lang)
            }
        }

        let pclk = (Int(b[54]) | (Int(b[55]) << 8)) * 10
        let hActive = Int(b[56]) | (Int((b[58] >> 4) & 0x0F) << 8)
        let hBlank = Int(b[57]) | (Int(b[58] & 0x0F) << 8)
        let vActive = Int(b[59]) | (Int((b[61] >> 4) & 0x0F) << 8)
        let vBlank = Int(b[60]) | (Int(b[61] & 0x0F) << 8)
        let hTotal = hActive + hBlank
        let vTotal = vActive + vBlank
        let hz = (hTotal > 0 && vTotal > 0) ? (Double(pclk) * 1000.0) / Double(hTotal * vTotal) : 0
        let prefTiming = pclk > 0
            ? String(format: "%dx%d @ %.2f Hz (%.2f MHz)", hActive, vActive, hz, Double(pclk) / 1000.0)
            : L10n.t("edid.none", lang: lang)

        var prodName = L10n.t("edid.notProvided", lang: lang)
        for offset in stride(from: 54, to: 126, by: 18) {
            if b[offset] == 0 && b[offset + 1] == 0 && b[offset + 2] == 0 && b[offset + 3] == 0xFC {
                let slice = b[(offset + 5)..<(offset + 18)]
                if let s = String(bytes: slice, encoding: .ascii) {
                    prodName = s.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }

        let extCount = Int(b[126])
        var hasDeepColor = false
        var hasFRL = false
        var hasHDR = false

        if data.count >= 256 && b[128] == 0x02 {
            let dtdOff = Int(b[130])
            var idx = 132
            let end = min(128 + dtdOff, 255)
            while idx < end {
                let header = b[idx]
                let tag = (header >> 5) & 0x07
                let len = Int(header & 0x1F)
                if idx + 1 + len > end { break }
                if tag == 3 && len >= 3 {
                    let o0 = b[idx + 1], o1 = b[idx + 2], o2 = b[idx + 3]
                    if o0 == 0x03 && o1 == 0x0C && o2 == 0x00 && len >= 6 {
                        if (b[idx + 6] & 0x70) != 0 { hasDeepColor = true }
                    }
                    if o0 == 0xD8 && o1 == 0x5D && o2 == 0xC4 {
                        if len >= 7 && ((b[idx + 7] >> 4) & 0x0F) > 0 { hasFRL = true }
                        if len >= 7 && (b[idx + 7] & 0x07) > 0 { hasDeepColor = true }
                    }
                } else if tag == 7 && len >= 1 {
                    if b[idx + 1] == 0x06 { hasHDR = true }
                }
                idx += 1 + len
            }
        }

        let hex = b.prefix(256).enumerated().map { (i, byte) -> String in
            let sep = (i % 16 == 15) ? "\n" : " "
            return String(format: "%02X%@", byte, sep)
        }.joined()

        return ParsedEDID(
            rawSize: data.count,
            manufacturer: mfg,
            productCode: prodCode,
            productName: prodName,
            version: ver,
            bitDepthNote: bitNote,
            preferredTiming: prefTiming,
            extensionCount: extCount,
            hasDeepColorRisk: hasDeepColor,
            hasHDMI21FRLRisk: hasFRL,
            hasHDRMetadata: hasHDR,
            hexPreview: hex
        )
    }
}

struct LinkHealthReport {
    let timestamp: Date
    let windowMinutes: Int
    let frlErrors: Int
    let crFails: Int
    let hdcpErrors: Int
    let hpdEvents: Int
    let detectedLanes: Int?
    let lines: [String]
}
