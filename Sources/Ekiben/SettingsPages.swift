import AppKit
import Carbon.HIToolbox
import EkibenCore
import ServiceManagement
import SwiftUI

enum SettingsTab: String, CaseIterable {
    case general, credentials, agents

    var title: String {
        switch self {
        case .general: "General"
        case .credentials: "Keys"
        case .agents: "Agents"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .credentials: "key"
        case .agents: "sparkles"
        }
    }
}

/// Start at login, the panel shortcut, notifications, the data folder.
struct GeneralPage: View {
    let model: AppModel
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @State private var loginProblem: String?

    var body: some View {
        Form {
            Section {
                Toggle("Open Ekiben at login", isOn: $atLogin)
                if let loginProblem { Text(loginProblem).font(.caption).foregroundStyle(.orange) }
            } footer: {
                Text("Keeps your widgets in the menu bar from the moment you log in.").settingsFooter()
            }

            Section {
                Toggle("Show the panel with a keyboard shortcut", isOn: hotkeyEnabled)
                LabeledContent("Shortcut") { ShortcutRecorder(model: model) }
                    .disabled(!(model.settings.hotkey?.enabled ?? true))
                if let problem = model.hotkeyProblem { Text(problem).font(.caption).foregroundStyle(.orange) }
            } header: {
                Text("Keyboard")
            } footer: {
                Text("Works from any app. In the panel: ⌘N adds a widget, ⌘R refreshes all, ⌘Z undoes, ⌘, opens Settings, Esc closes. If the menu bar icon is hidden, behind the notch for example, use the shortcut or open Ekiben again from Spotlight.").settingsFooter()
            }

            Section {
                Toggle("Animate the icon when something changes", isOn: Binding(
                    get: { model.settings.animateIcon ?? true },
                    set: { on in var settings = model.settings; settings.animateIcon = on; model.settings = settings }))
            } header: {
                Text("Menu bar icon")
            } footer: {
                Text("The tiles rearrange when a job starts, and one stands out when something needs you. The icon moves for a moment, then stays still. It never moves with Reduce Motion or Low Power Mode on.").settingsFooter()
            }

            Section {
                Toggle("Notify me when a widget fails or a job finishes", isOn: notifications)
                if let problem = model.notificationProblem { Text(problem).font(.caption).foregroundStyle(.orange) }
            } header: {
                Text("Notifications")
            } footer: {
                Text("Each widget can opt out from its editor. Nothing is sent for what was already true at launch.").settingsFooter()
            }

            Section {
                LabeledContent("Folder") {
                    HStack {
                        Text(model.engine.paths.root.path(percentEncoded: false)).monospaced().textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                        Button("Open in Finder") { model.openFolder() }
                    }
                }
            } header: {
                Text("Files")
            } footer: {
                Text("Widgets, scripts and pushed state are plain files: edit them by hand or keep them in git.").settingsFooter()
            }

            Section {
                Toggle("Check for new versions", isOn: Binding(
                    get: { model.settings.checkForUpdates ?? true },
                    set: { on in var settings = model.settings; settings.checkForUpdates = on; model.settings = settings }))
                LabeledContent {
                    Button(model.checkingForUpdates ? "Checking…" : "Check Now") { Task { await model.checkForUpdates() } }
                        .disabled(model.checkingForUpdates)
                } label: {
                    if let last = model.settings.updateLastCheck {
                        Text("Last checked \(last.formatted(date: .abbreviated, time: .shortened))").foregroundStyle(.secondary)
                    } else { Text("Not checked yet").foregroundStyle(.secondary) }
                }
                UpdateNotice(model: model)
            } header: {
                Text("Updates")
            } footer: {
                Text(model.canInstallUpdates
                     ? "Asks GitHub once a day for release information. An update is downloaded and installed only when you click Update."
                     : "Asks GitHub once a day for release information. Nothing is downloaded or installed.").settingsFooter()
            }

            Section {
                // Quit lives in the app menu (⌘Q) and the panel's More menu.
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")
            } header: {
                Text("About")
            }
        }
        .formStyle(.grouped)
        .onChange(of: atLogin) { _, on in
            do {
                if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                loginProblem = nil
            } catch {
                loginProblem = "macOS refused: \(error.localizedDescription). Move Ekiben to Applications and try again."
                atLogin = SMAppService.mainApp.status == .enabled
            }
        }
    }

    private var hotkeyEnabled: Binding<Bool> {
        Binding(get: { model.settings.hotkey?.enabled ?? true }, set: { on in
            var settings = model.settings
            var hotkey = settings.hotkey ?? HotkeySettings()
            hotkey.enabled = on
            settings.hotkey = hotkey
            model.settings = settings
        })
    }

    private var notifications: Binding<Bool> {
        Binding(get: { model.settings.notificationsEnabled ?? false }, set: { on in
            Task { await model.setNotificationsEnabled(on) }
        })
    }
}

extension HotkeySettings {
    /// "⌥⌘E", as menus write it.
    var display: String {
        var text = ""
        if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        return text + KeyName.name(UInt16(keyCode))
    }
}

/// A key's name on the current keyboard layout: "E" on QWERTY and AZERTY alike for the physical key that types it.
enum KeyName {
    static func name(_ keyCode: UInt16) -> String {
        let special: [Int: String] = [kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Escape: "⎋", kVK_Delete: "⌫",
                                      kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
                                      kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
                                      kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12"]
        if let name = special[Int(keyCode)] { return name }
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "#\(keyCode)" }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var dead: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { bytes in
            UCKeyTranslate(bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress, keyCode, UInt16(kUCKeyActionDisplay), 0,
                           UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, chars.count, &length, &chars)
        }
        guard status == noErr, length > 0 else { return "#\(keyCode)" }
        return String(utf16CodeUnits: chars, count: length).uppercased()
    }
}

/// Click, then press the new shortcut (with ⌘, ⌥ or ⌃). Escape cancels.
struct ShortcutRecorder: View {
    let model: AppModel
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button(recording ? "Press a shortcut…" : (model.settings.hotkey ?? HotkeySettings()).display) { recording ? stop() : start() }
            .monospaced()
            .frame(minWidth: 120)
            .onDisappear(perform: stop)
            .accessibilityHint("Click, then press the new shortcut")
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) { stop(); return nil }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            var carbon: UInt32 = 0
            if flags.contains(.command) { carbon |= UInt32(cmdKey) }
            if flags.contains(.option) { carbon |= UInt32(optionKey) }
            if flags.contains(.control) { carbon |= UInt32(controlKey) }
            if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
            guard carbon & UInt32(cmdKey | optionKey | controlKey) != 0 else { NSSound.beep(); return nil }
            var settings = model.settings
            settings.hotkey = HotkeySettings(enabled: true, keyCode: UInt32(event.keyCode), modifiers: carbon)
            model.settings = settings
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }
}

/// Whether the ask agent's program is installed: independent of which MCP clients have connected.
struct AgentAvailability: View {
    let model: AppModel

    var body: some View {
        switch model.agentAvailable {
        case nil:
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Checking…").foregroundStyle(.secondary) }
        case true?:
            Label { Text("\(model.settings.currentAgent.name) is installed") } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
        case false?:
            Label { Text("\(model.settings.currentAgent.name) wasn't found on your PATH") } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        }
    }
}

extension Text {
    /// A grouped form's note under a section, read from the leading edge as in System Settings (forms put footers on the
    /// trailing edge otherwise, ragged on the left).
    func settingsFooter() -> some View {
        font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10) // in line with the section's header and rows
    }
}

/// A command line as argv, with quotes like a shell writes them but no shell: nothing is expanded or run.
enum Argv {
    struct Problem: LocalizedError {
        let errorDescription: String?
    }

    /// `agent --flag "two words" {prompt}` → ["agent", "--flag", "two words", "{prompt}"].
    static func split(_ text: String) throws -> [String] {
        var out: [String] = []
        var current = ""
        var started = false
        var quote: Character?
        var escaped = false
        for char in text {
            if escaped { current.append(char); escaped = false; continue }
            if char == "\\" && quote != "'" { escaped = true; started = true; continue }
            if let open = quote {
                if char == open { quote = nil } else { current.append(char) }
                continue
            }
            if char == "\"" || char == "'" { quote = char; started = true; continue }
            if char.isWhitespace {
                if started { out.append(current); current = ""; started = false }
                continue
            }
            current.append(char)
            started = true
        }
        if escaped { throw Problem(errorDescription: "The command ends with a lone backslash") }
        if quote != nil { throw Problem(errorDescription: "A quote isn't closed") }
        if started { out.append(current) }
        return out
    }

    /// The reverse of `split`: quotes only the arguments that need it.
    static func join(_ argv: [String]) -> String {
        argv.map { arg in
            guard arg.isEmpty || arg.contains(where: { $0.isWhitespace || "\"'\\".contains($0) }) else { return arg }
            return "'" + arg.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        .joined(separator: " ")
    }
}

/// A release is information, not a widget failure or an attention state.
struct UpdateNotice: View {
    let model: AppModel

    var body: some View {
        switch model.updateBanner {
        case let .restart(version)?:
            HStack {
                Text("Ekiben \(version) is installed").font(.callout)
                Spacer()
                Button("Restart") { model.restartIntoInstalledVersion() }
            }
        case let .update(release)?:
            HStack {
                Text("Ekiben \(release.version) is available").font(.callout)
                Spacer()
                if model.canInstallUpdates {
                    Button("Update…") { model.installUpdate(release) }
                } else {
                    Link("Download", destination: release.url)
                }
            }
        case nil: EmptyView()
        }
    }
}

/// The update spot's one message: a newer version already installed under the running one wins over a release to
/// download, since restarting gets it with no download.
enum UpdateBanner: Equatable {
    case restart(String)
    case update(AppRelease)

    static func of(installed: String?, available: AppRelease?) -> UpdateBanner? {
        if let installed { return .restart(installed) }
        return available.map(UpdateBanner.update)
    }
}
