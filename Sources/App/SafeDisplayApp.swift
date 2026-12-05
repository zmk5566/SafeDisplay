import SwiftUI
import AppKit

@main
struct SafeDisplayApp: App {
    @StateObject private var manager = DisplayManager()

    var body: some Scene {
        Window(manager.t("app.windowTitle"), id: "main") {
            ContentView(manager: manager)
        }
        .defaultSize(width: 980, height: 680)

        MenuBarExtra("SafeDisplay", systemImage: manager.externalDisplays.isEmpty ? "display" : "tv.fill") {
            MenuBarContent(manager: manager)
        }
    }
}

struct MenuBarContent: View {
    @ObservedObject var manager: DisplayManager
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if let ext = manager.externalDisplays.first {
            Text(manager.f("menu.external", ext.name))
            Text("\(ext.logicalWidth)×\(ext.logicalHeight) @ \(Int(ext.refreshRate.rounded()))Hz · \(ext.wireBitDepth)-bit")
            Divider()
            ForEach(SafePreset.allCases) { p in
                Button(manager.f("menu.applyPrefix", p.title(lang: manager.appLanguage))) {
                    manager.applyPreset(p, to: ext.displayID)
                }
            }
            Divider()
            Button(manager.t("menu.injectClean")) {
                manager.selectDisplay(ext.displayID)
                manager.injectBuiltInCleanEDID()
            }
            Button(manager.t("menu.hpdReset")) {
                manager.selectDisplay(ext.displayID)
                manager.forceHPDReinit()
            }
        } else {
            Text(manager.t("menu.noExternal"))
        }

        Divider()
        Toggle(manager.f("menu.autoGuard", manager.autoGuardPreset.title(lang: manager.appLanguage)), isOn: $manager.autoGuardEnabled)

        Menu(manager.t("lang.label")) {
            ForEach(AppLanguage.allCases) { l in
                Button {
                    manager.appLanguage = l
                } label: {
                    if manager.appLanguage == l {
                        Label(l.nativeName, systemImage: "checkmark")
                    } else {
                        Text(l.nativeName)
                    }
                }
            }
        }

        Divider()

        Button(manager.t("menu.openMain")) {
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: "main")
        }
        Button(manager.t("menu.refresh")) {
            manager.refreshAll()
        }
        Divider()
        Button(manager.t("menu.quit")) {
            NSApp.terminate(nil)
        }
    }
}
