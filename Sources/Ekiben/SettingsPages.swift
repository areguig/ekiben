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

/// How agents reach Ekiben, and which agent "Ask" uses.
struct AgentsPage: View {
    let model: AppModel
    @State private var custom = ""
    @State private var useCustom = false
    @State private var copied: String?

    var body: some View {
        Form {
            ConnectSection(model: model)

            Section {
                LabeledContent("One line for any agent") {
                    copyButton("Copy Prompt", model.agentGuidePrompt)
                }
                Text(model.agentGuidePrompt).font(.caption).monospaced().foregroundStyle(.secondary).textSelection(.enabled)
                HStack {
                    Spacer()
                    Button("Show Guide in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.agentGuideFile]) }
                }
            } header: {
                Text("Any Other Agent")
            } footer: {
                Text("Paste it into an agent running on this Mac. It points to Ekiben's guide, which holds no key or token. The agent still needs Ekiben's tools set up above to change widgets.").settingsFooter()
            }

            Section {
                LabeledContent("Server") {
                    HStack(spacing: 6) {
                        Image(systemName: model.serverProblem != nil ? "xmark.octagon.fill" : "checkmark.circle.fill")
                            .foregroundStyle(model.serverProblem != nil ? .red : .green)
                        Text(model.serverProblem ?? "Listening on \(model.mcpURL)").textSelection(.enabled)
                    }
                }
                Toggle("Agents can read the inbox", isOn: inboxForAgents)
                LabeledContent("Agents seen") {
                    Text(model.connected.isEmpty ? "None in the last few minutes" : ListFormatter.localizedString(byJoining: model.connected))
                        .foregroundStyle(model.connected.isEmpty ? .secondary : .primary)
                }
            } header: {
                Text("Status")
            } footer: {
                Text("Agents can read widgets you mark as readable (this Mac's system widgets are by default) and, if on, the inbox. They can add and change widgets; only you can approve scripts and choose what they can read.").settingsFooter()
            }

            Section {
                Picker("Agent", selection: $useCustom) {
                    Text("Claude Code").tag(false)
                    Text("Custom command").tag(true)
                }
                if useCustom {
                    TextField("Command", text: $custom, prompt: Text("codex exec {prompt}")).monospaced()
                    if let problem = argvProblem {
                        Text(problem).font(.caption).foregroundStyle(.orange)
                    }
                    HStack {
                        Text("Placeholders: {prompt}, {mcp_config}, {scripts}").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Save") { save() }.disabled(!custom.contains("{prompt}") || (try? Argv.split(custom)) == nil)
                    }
                } else {
                    LabeledContent("Runs") {
                        Text(Agent.claude.command.joined(separator: " ")).font(.caption).monospaced().foregroundStyle(.secondary)
                            .textSelection(.enabled).lineLimit(2)
                    }
                }
                LabeledContent("Status") { AgentAvailability(model: model) }
            } header: {
                Text("The Agent Ekiben Asks")
            } footer: {
                Text("Describing a widget in Add Widget, and Ask Agent to Fix on a broken widget, start this agent with Ekiben's tools only. It may write scripts in Ekiben's scripts folder; those still need your approval to run.").settingsFooter()
            }
        }
        .formStyle(.grouped)
        .onAppear {
            let agent = model.settings.agent
            useCustom = agent != nil
            custom = agent.map { Argv.join($0.command) } ?? ""
        }
        .onChange(of: useCustom) { _, on in
            if !on {
                var settings = model.settings
                settings.agent = nil
                model.settings = settings
                Task { await model.checkAgent() }
            }
        }
        .task { await model.checkAgent() }
    }

    private func copyButton(_ title: String, _ text: String) -> some View {
        Button(copied == title ? "Copied" : title) {
            model.copy(text)
            copied = title
            Task { try? await Task.sleep(for: .seconds(2)); if copied == title { copied = nil } }
        }
    }

    private var argvProblem: String? {
        do { _ = try Argv.split(custom); return nil } catch { return error.localizedDescription }
    }

    private var inboxForAgents: Binding<Bool> {
        Binding(get: { model.settings.inboxForAgents ?? false }, set: { on in
            var settings = model.settings
            settings.inboxForAgents = on ? true : nil
            model.settings = settings
        })
    }

    private func save() {
        guard let command = try? Argv.split(custom), !command.isEmpty else { return }
        var settings = model.settings
        settings.agent = Agent(name: command.first ?? "Agent", command: command)
        model.settings = settings
        Task { await model.checkAgent() }
    }
}

/// Sets up Ekiben's tools in one agent: preview exactly what changes in which file, then apply it.
/// Only Ekiben's own entry is added or replaced; the rest of the agent's settings stay, and a backup is kept.
struct ConnectSection: View {
    let model: AppModel
    @State private var harness: AgentHarness = .claude
    @State private var plan: AgentConnectionPlan?
    @State private var working = false
    @State private var done: String?
    /// Bumped by every picker change and cancel, so a late preview for another agent is dropped.
    @State private var generation = 0

    var body: some View {
        Section {
            Picker("Agent", selection: $harness) {
                ForEach(AgentHarness.allCases) { Text($0.title).tag($0) }
            }
            .onChange(of: harness) { plan = nil; done = nil; generation += 1 }
            .disabled(working)
            if let plan {
                LabeledContent("Changes") { Text(plan.file.path(percentEncoded: false)).monospaced().textSelection(.enabled).lineLimit(2).truncationMode(.middle) }
                Text(plan.summary).font(.callout).fixedSize(horizontal: false, vertical: true)
                LabeledContent("It can read") { Text(readable).multilineTextAlignment(.trailing) }
                ScrollView {
                    Text(plan.redactedPreview).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                }
                .frame(maxHeight: 140)
                .background(.fill.quinary, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                HStack {
                    if plan.alreadyConfigured {
                        Label("Already set up", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                    Spacer()
                    Button("Cancel") { self.plan = nil; generation += 1 }
                    Button(plan.replacesExisting ? "Replace Ekiben Entry" : "Connect") { Task { await apply(plan) } }
                        .systemButton(prominent: true)
                        .disabled(working || plan.alreadyConfigured)
                }
            } else {
                HStack {
                    if let done { Label(done, systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                    Spacer()
                    Button("Preview Setup…") { Task { await preview() } }.disabled(working)
                }
            }
            if let problem = model.connectionProblem { ProblemLine(text: problem) }
        } header: {
            Text("Connect Your Agent")
        } footer: {
            Text("Nothing changes until you click Connect. Ekiben adds only its own entry, keeps a backup, and no token is written into the agent's settings.").settingsFooter()
        }
    }

    /// What a connected agent sees through Ekiben, said before connecting it.
    private var readable: String {
        let cards = model.widgets.filter(\.sharedWithAgents).map(\.title)
        let cardText = cards.isEmpty ? "No widgets" : cards.formatted(.list(type: .and))
        let inbox = model.settings.inboxForAgents == true ? "the inbox" : "not the inbox"
        return "\(cardText); \(inbox). Change it per widget in its editor."
    }

    private func preview() async {
        working = true; done = nil
        let requested = harness, ticket = generation
        let result = await model.planAgentConnection(requested)
        working = false
        guard ticket == generation, requested == harness, result?.harness == requested else { return }
        plan = result
    }

    private func apply(_ plan: AgentConnectionPlan) async {
        guard plan.harness == harness else { self.plan = nil; return }
        working = true
        if await model.applyAgentConnection(plan) == nil {
            done = "\(plan.harness.title) is set up. Start a new session to load Ekiben."
            self.plan = nil
        }
        working = false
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
        if let release = model.availableUpdate {
            HStack {
                Text("Ekiben \(release.version) is available").font(.callout)
                Spacer()
                if model.canInstallUpdates {
                    Button("Update…") { model.installUpdate(release) }
                } else {
                    Link("Download", destination: release.url)
                }
            }
        }
    }
}
