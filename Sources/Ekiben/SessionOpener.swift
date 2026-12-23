import AppKit
import Darwin
import EkibenCore

/// Brings a Claude Code session to the front. It only shows it: nothing is typed or answered there.
enum SessionOpener {
    enum Target: Equatable {
        /// Its terminal in Herdr, by address.
        case herdr(terminal: String)
        /// The app whose process started it, e.g. Terminal or an editor.
        case app(pid: pid_t)
        /// A background session with no window: `claude attach` in a new terminal window.
        case attach(id: String)
        case nowhere
    }

    static let herdr = "dev.herdr.app"

    /// The app a session runs under wins over its environment: an editor opened from a Herdr terminal inherits that
    /// terminal's address.
    nonisolated static func target(_ session: AgentSession, parents: (pid_t) -> [pid_t] = SessionOpener.parents(of:),
                                   isApp: (pid_t) -> Bool, environment: (pid_t, String) -> String? = SessionOpener.environment(of:_:)) -> Target {
        if let pid = session.pid {
            if let app = parents(pid).first(where: isApp) { return .app(pid: app) }
            if let terminal = environment(pid, "HC_TERMINAL_ID"), plain(terminal) { return .herdr(terminal: terminal) }
        }
        if let id = session.background, plain(id) { return .attach(id: id) }
        return .nowhere
    }

    /// Ids go into a command, so only what an id is made of, and never an option.
    nonisolated static func plain(_ id: String) -> Bool {
        id.range(of: #"\A[A-Za-z0-9][A-Za-z0-9_-]{0,63}\z"#, options: .regularExpression) != nil
    }

    /// Opens it; returns what to tell the user when it can't.
    @MainActor static func open(_ session: AgentSession, folder: URL) async -> String? {
        let target = target(session, isApp: { NSRunningApplication(processIdentifier: $0)?.activationPolicy == .regular })
        switch target {
        case let .app(pid):
            guard let url = NSRunningApplication(processIdentifier: pid)?.bundleURL, await show(url) else { return "Can't open the app it runs in" }
        case let .herdr(terminal):
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: herdr) else { return "Can't find Herdr, where it runs" }
            // Open first: with its window closed there is nothing to focus a terminal in.
            guard await show(url), let program = Bundle(url: url)?.executablePath else { return "Can't open Herdr, where it runs" }
            let result = await Runner.run([program, "do", "agent.focus", "--terminal", terminal], timeout: 5, path: "/usr/bin:/bin")
            if result.status != 0 { return "Herdr is open, but it can't show this terminal" }
        case let .attach(id):
            do {
                guard try attach(id, folder: folder, open: { NSWorkspace.shared.open($0) }) else { return "Can't open a terminal window" }
            } catch { return "Can't open a terminal window: \(error.localizedDescription)" }
        case .nowhere:
            return "Can't find its window. It may run in tmux or over SSH."
        }
        return nil
    }

    /// Opens a script of its own for each click: the terminal reads it some time after `open` returns, so a shared file
    /// could already hold the next session.
    nonisolated static func attach(_ id: String, folder: URL, open: (URL) -> Bool) throws -> Bool {
        let file = folder.appending(path: "ekiben-session-\(UUID().uuidString).command")
        try script(id).write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        if open(file) { return true }
        try? FileManager.default.removeItem(at: file)
        return false
    }

    /// A login shell, so `claude` is found as in the user's own terminal. It removes its own file first.
    nonisolated static func script(_ id: String) -> String { "#!/bin/zsh -li\nrm -f -- \"$0\"\nexec claude attach \(id)\n" }

    @MainActor private static func show(_ app: URL) async -> Bool {
        (try? await NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())) != nil
    }

    /// Its parent, its parent's parent and so on, nearest first.
    nonisolated static func parents(of pid: pid_t) -> [pid_t] {
        var found: [pid_t] = [], current = pid
        while found.count < 32 {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(current, PROC_PIDTBSDINFO, 0, &info, size) == size else { break }
            current = pid_t(info.pbi_ppid)
            guard current > 1, !found.contains(current) else { break }
            found.append(current)
        }
        return found
    }

    /// One named variable of a process of this user; the rest of its environment is never kept.
    nonisolated static func environment(of pid: pid_t, _ name: String) -> String? {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return variable(name, in: buffer.prefix(size))
    }

    /// The layout: the argument count, the program's path, padding, the arguments, then NAME=value, each ending in 0.
    nonisolated static func variable(_ name: String, in block: ArraySlice<UInt8>) -> String? {
        guard block.count > 4 else { return nil }
        let count = Int(block.prefix(4).enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * $1.offset) })
        var rest = block.dropFirst(4).drop { $0 != 0 }.drop { $0 == 0 }
        for _ in 0..<count {
            guard !rest.isEmpty else { return nil }
            rest = rest.drop { $0 != 0 }.dropFirst()
        }
        let prefix = Array("\(name)=".utf8)
        while let first = rest.first, first != 0 {
            let entry = rest.prefix { $0 != 0 }
            if entry.starts(with: prefix) { return String(decoding: entry.dropFirst(prefix.count), as: UTF8.self) }
            rest = rest.dropFirst(entry.count + 1)
        }
        return nil
    }
}
