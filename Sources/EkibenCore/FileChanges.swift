import Foundation

/// Only widget JSON and scripts are reversible. State, approvals and external effects are excluded.
public struct FileSnapshot: Sendable {
    public struct File: Sendable, Equatable {
        let data: Data
        let mode: Int
    }
    let root: URL
    let files: [String: File]

    public static func capture(_ paths: Paths) throws -> FileSnapshot {
        var files: [String: File] = [:]
        let root = paths.root
        for folder in [paths.widgets, paths.scripts] {
            guard FileManager.default.fileExists(atPath: folder.path) else { continue }
            guard safe(folder, root: root) else { throw SnapshotError.unsafePath(folder.lastPathComponent) }
            // Relative entries avoid Foundation's /var versus /private/var URL spelling differences.
            guard let enumerator = FileManager.default.enumerator(atPath: folder.path) else { continue }
            for case let entry as String in enumerator {
                let url = folder.appending(path: entry)
                let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
                if values.isSymbolicLink == true { enumerator.skipDescendants(); continue }
                guard values.isRegularFile == true,
                      folder.lastPathComponent != "widgets" || url.pathExtension == "json" else { continue }
                files[folder.lastPathComponent + "/" + entry] = try read(url)
            }
        }
        return FileSnapshot(root: root, files: files)
    }

    static func read(_ url: URL) throws -> File {
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int ?? 0o644
        return File(data: try Data(contentsOf: url), mode: mode)
    }

    static func safe(_ url: URL, root: URL) -> Bool {
        // Refuse symlink substitutions anywhere between the data folder and the file.
        var cursor = url.standardizedFileURL
        let root = root.standardizedFileURL
        guard cursor.path.hasPrefix(root.path + "/") else { return false }
        while cursor.path != root.path {
            if (try? cursor.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true { return false }
            cursor.deleteLastPathComponent()
        }
        return (try? root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true
    }
}

public enum SnapshotError: Error, LocalizedError {
    case unsafePath(String)
    public var errorDescription: String? {
        switch self { case let .unsafePath(path): "Cannot undo through a symbolic link: \(path)" }
    }
}

public struct FileChanges: Sendable {
    private let before: FileSnapshot
    private let after: FileSnapshot
    public let paths: [String]

    public init(before: FileSnapshot, after: FileSnapshot) {
        self.before = before; self.after = after
        paths = Set(before.files.keys).union(after.files.keys)
            .filter { before.files[$0] != after.files[$0] }.sorted()
    }

    public var isEmpty: Bool { paths.isEmpty }
    public var summary: String {
        let added = paths.filter { before.files[$0] == nil }.count
        let removed = paths.filter { after.files[$0] == nil }.count
        let changed = paths.count - added - removed
        let parts = [("Added", added), ("changed", changed), ("removed", removed)].filter { $0.1 > 0 }
            .map { "\($0.0) \($0.1)" }
        guard !parts.isEmpty else { return "No files changed" }
        var text = parts.joined(separator: ", ")
        text = text.prefix(1).uppercased() + text.dropFirst()
        return text + " file" + (paths.count == 1 ? "" : "s")
    }

    /// Restore each file only if nobody has edited it since the operation finished.
    /// Conflicts and I/O failures are reported per file; the other files can still be restored.
    public func undo() -> [String] {
        var problems: [String] = []
        for path in paths {
            let url = before.root.appending(path: path)
            guard FileSnapshot.safe(url, root: before.root) else {
                problems.append("\(path): symbolic link, skipped"); continue
            }
            do {
                let current: FileSnapshot.File?
                if FileManager.default.fileExists(atPath: url.path) { current = try FileSnapshot.read(url) }
                else { current = nil }
                guard current == after.files[path] else {
                    problems.append("\(path): edited since, kept your changes"); continue
                }
                if let original = before.files[path] {
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try original.data.write(to: url, options: .atomic)
                    try FileManager.default.setAttributes([.posixPermissions: original.mode], ofItemAtPath: url.path)
                } else if current != nil { try FileManager.default.removeItem(at: url) }
            } catch { problems.append("\(path): \(error.localizedDescription)") }
        }
        return problems
    }
}
