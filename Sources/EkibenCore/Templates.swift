import CryptoKit
import Darwin
import Foundation

public struct TemplateUpdate: Sendable, Identifiable {
    public let id: String
    public let title: String
    public let installed: URL
    public let available: URL
}

public struct TemplateCatalog: Sendable {
    public var presets: [Preset] = []
    public var problems: [Broken] = []
    public var updates: [TemplateUpdate] = []
    public var migrated: [String] = []
}

struct TemplateManifest: Codable, Sendable {
    struct Param: Codable, Sendable {
        var name: String
        var summary: String
        var `default`: String?
        var kind: String
        var choices: [String]?
        var environment: String?
        /// A sample value shown in the empty field: "@handle or UC…".
        var example: String?
        /// Where to get the value, for a key: the provider's https page.
        var link: String?
    }
    var v: Int
    var id: String
    var revision: Int
    var title: String
    var summary: String
    var details: String?
    var icon: String
    var category: String
    var every: Double
    var timeout: Double
    var script: String
    var params: [Param]

    func validate() throws {
        var errors: [String] = []
        if v != 1 || revision < 1 { errors.append("v must be 1; revision must be positive") }
        if !Self.name(id) || id.count > 40 { errors.append("id: lower-case letters, digits and hyphens, at most 40") }
        if title.isEmpty || title.count > 60 || summary.count > 1000 || (details?.count ?? 0) > 1000 || category.isEmpty || category.count > 60 || icon.count > 80 { errors.append("title/summary/category/icon: invalid length") }
        if !every.isFinite || !(2...86400).contains(every) || !timeout.isFinite || !(0.5...60).contains(timeout) { errors.append("every: 2…86400 seconds; timeout: 0.5…60 seconds") }
        if script.isEmpty || script.hasPrefix(".") || script.contains("/") || script.contains("\\") || script.count > 100 { errors.append("script: a filename in this template folder") }
        if params.count > 30 || Set(params.map(\.name)).count != params.count { errors.append("params: unique names, at most 30") }
        for p in params {
            if !Self.name(p.name) || p.name.count > 40 || p.summary.count > 240 || (p.default?.utf8.count ?? 0) > 4096 { errors.append("param \(p.name): invalid name, description or default") }
            if (p.example?.count ?? 0) > 80 { errors.append("\(p.name): example is at most 80 characters") }
            if let link = p.link, link.count > 300 || URL(string: link)?.scheme != "https" { errors.append("\(p.name): link must be an https URL") }
            switch p.kind {
            case "text": break
            case "choice":
                if p.choices?.isEmpty != false || (p.choices?.count ?? 0) > 30 { errors.append("\(p.name): choices must contain 1…30 values") }
                if let value = p.default, p.choices?.contains(value) != true { errors.append("\(p.name): default must be in choices") }
            case "credentialReference":
                if p.environment?.range(of: #"^[A-Z_][A-Z0-9_]{0,79}$"#, options: .regularExpression) == nil { errors.append("\(p.name): supply a valid credential environment variable") }
            default: errors.append("\(p.name): kind must be text, choice or credentialReference")
            }
        }
        let envs = params.compactMap(\.environment)
        if Set(envs).count != envs.count { errors.append("credential environment variables must be unique") }
        guard errors.isEmpty else { throw StoreError.invalid(errors) }
    }
    private static func name(_ value: String) -> Bool { value.range(of: #"^[a-z0-9][a-z0-9-]*$"#, options: .regularExpression) != nil }

    func preset(folder: URL) -> Preset {
        let definition = self
        return Preset(id: id, title: title, summary: summary, details: details, icon: icon, category: category,
            params: params.map { p in
                let kind: Preset.Param.Kind
                switch p.kind { case "choice": kind = .choice(p.choices ?? []); case "credentialReference": kind = .credentialReference; default: kind = .text }
                return Preset.Param(name: p.name, summary: p.summary, fallback: p.default, kind: kind,
                                    example: p.example, link: p.link.flatMap(URL.init(string:)))
            }, templateFolder: folder, build: { values in
                let visible = values.filter { key, _ in !definition.params.contains { $0.name == key && $0.kind == "credentialReference" } }
                let payload = (try? JSONSerialization.data(withJSONObject: visible, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
                var credentials: [String: String] = [:]
                for p in definition.params where p.kind == "credentialReference" {
                    if let env = p.environment, let reference = values[p.name], !reference.isEmpty { credentials[env] = reference }
                }
                let title = values["title"] ?? definition.title
                return Widget(id: Preset.slug(title), title: title, icon: definition.icon, every: definition.every,
                    source: .command(argv: ["/usr/bin/osascript", "-l", "JavaScript", folder.appending(path: definition.script).path, String(decoding: payload, as: UTF8.self)], timeout: definition.timeout),
                    credentials: credentials.isEmpty ? nil : credentials)
            })
    }
}

/// Seed templates become ordinary editable files. Bundled updates never overwrite a user's edits.
public struct TemplateStore: Sendable {
    public let paths: Paths
    private let bundled: URL?
    public var folder: URL { paths.root.appending(path: "templates") }
    private struct Seed: Codable { var revision: Int; var hashes: [String: String]; var staged: String? }

    public init(paths: Paths, bundled: URL? = TemplateStore.bundledFolder) { self.paths = paths; self.bundled = bundled }
    public static var bundledFolder: URL? {
        if let folder = Bundle.main.resourceURL?.appending(path: "Templates"), FileManager.default.fileExists(atPath: folder.path) { return folder }
        return Bundle.module.url(forResource: "Templates", withExtension: nil)
    }

    public func prepare() -> TemplateCatalog {
        var errors: [Broken] = []
        do { try installBundled() } catch { errors.append(Broken(file: "templates", problem: error.localizedDescription)) }
        var result = load()
        result.problems += errors
        migrate(&result)
        return result
    }

    public func load() -> TemplateCatalog {
        var result = TemplateCatalog()
        var names = Set(Preset.all.map(\.id))
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files.filter({ !$0.lastPathComponent.hasPrefix(".") }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).prefix(512) {
            do {
                let manifest = try Self.read(file)
                guard manifest.id == file.lastPathComponent, names.insert(manifest.id).inserted else { throw StoreError.invalid(["id must match its folder and be unique across templates and built-ins"]) }
                result.presets.append(manifest.preset(folder: file))
            } catch { result.problems.append(Broken(file: file.lastPathComponent, problem: error.localizedDescription)) }
        }
        if let seeds = try? readSeeds() {
            for (id, seed) in seeds {
                guard let staged = seed.staged else { continue }
                let available = folder.appending(path: ".updates/\(id)/\(staged)")
                if let manifest = try? Self.read(available) { result.updates.append(TemplateUpdate(id: id, title: manifest.title, installed: folder.appending(path: id), available: available)) }
            }
        }
        return result
    }

    public func installBundled() throws {
        guard let bundled else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var seeds = try readSeeds()
        let bundles = try FileManager.default.contentsOfDirectory(at: bundled, includingPropertiesForKeys: nil)
        for source in bundles.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where !source.lastPathComponent.hasPrefix(".") {
            let spec = try Self.read(source)
            guard spec.id == source.lastPathComponent else { throw StoreError.invalid(["Bundled template id does not match its folder"]) }
            let desired = try Self.hashes(source)
            let destination = folder.appending(path: spec.id)
            let exists = FileManager.default.fileExists(atPath: destination.path)
            if !exists {
                // A tracked folder the user deleted stays deleted.
                if seeds[spec.id] != nil { continue }
                try copy(source, to: destination)
                seeds[spec.id] = Seed(revision: spec.revision, hashes: desired)
            } else if let seed = seeds[spec.id], seed.hashes == desired { continue }
            else if let seed = seeds[spec.id], (try? Self.hashes(destination)) == seed.hashes {
                try copy(source, to: destination, expected: seed.hashes)
                seeds[spec.id] = Seed(revision: spec.revision, hashes: desired)
            } else {
                let stamp = String(Self.digest(Data(desired.keys.sorted().map { "\($0):\(desired[$0]!)" }.joined(separator: "\n").utf8)).prefix(12))
                let key = "\(spec.revision)-\(stamp)"
                let staged = folder.appending(path: ".updates/\(spec.id)/\(key)")
                if !FileManager.default.fileExists(atPath: staged.path) { try copy(source, to: staged) }
                if var seed = seeds[spec.id] { seed.staged = key; seeds[spec.id] = seed }
                else { seeds[spec.id] = Seed(revision: 0, hashes: [:], staged: key) }
            }
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let file = folder.appending(path: ".bundled.json")
        try encoder.encode(seeds).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    private func migrate(_ result: inout TemplateCatalog) {
        let widgets = WidgetStore(folder: paths.widgets)
        for original in widgets.load().widgets {
            guard let id = original.preset, let preset = result.presets.first(where: { $0.id == id }),
                  case let .command(argv, timeout) = original.source, argv.count >= 3,
                  ["ekiben", "ekiben-cli"].contains(URL(fileURLWithPath: argv[0]).lastPathComponent), argv[1] == "source", argv[2] == id else { continue }
            guard Self.legacyHelper(argv[0]) else {
                result.problems.append(Broken(file: original.id, problem: "Custom helper path preserved; recreate this widget from its editable template to migrate it"))
                continue
            }
            do {
                var values: [String: String] = ["title": original.title]
                for argument in argv.dropFirst(3) {
                    guard argument.hasPrefix("--"), let split = argument.firstIndex(of: "=") else { throw StoreError.invalid(["Custom legacy arguments need manual migration"] ) }
                    let key = String(argument[argument.index(argument.startIndex, offsetBy: 2)..<split])
                    guard values[key] == nil else { throw StoreError.invalid(["Duplicate legacy parameter \(key)"]) }
                    values[key] = String(argument[argument.index(after: split)...])
                }
                let spec = try Self.read(preset.templateFolder!)
                for param in spec.params where param.kind == "credentialReference" {
                    if let env = param.environment, let reference = original.credentials?[env] { values[param.name] = reference }
                }
                let built = try preset.make(values, id: original.id)
                var changed = original
                if case let .command(arguments, _) = built.source { changed.source = .command(argv: arguments, timeout: timeout) }
                // Keep existing bindings and every other widget property, including future grouping/sharing fields.
                let backup = paths.root.appending(path: ".legacy-widget-backups/\(original.id)-\(UUID().uuidString).json")
                try FileManager.default.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                guard FileManager.default.createFile(atPath: backup.path, contents: try WidgetStore.encoder.encode(original), attributes: [.posixPermissions: 0o600]) else { throw StoreError.invalid(["Cannot back up \(original.id)"]) }
                try widgets.save(changed)
                result.migrated.append(original.id)
            } catch { result.problems.append(Broken(file: original.id, problem: "Template migration: \(error.localizedDescription)")) }
        }
    }

    private static func legacyHelper(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        guard ["ekiben", "ekiben-cli"].contains(url.lastPathComponent) else { return false }
        if path == Preset.helper { return true }
        return url.deletingLastPathComponent().lastPathComponent == "MacOS"
            && url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "Contents"
            && url.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "Ekiben.app"
    }

    private static func read(_ folder: URL) throws -> TemplateManifest {
        guard try folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw StoreError.invalid(["Template folder must not be a symlink"]) }
        let data = try regular(folder.appending(path: "template.json"), limit: 64 << 10)
        let spec = try JSONDecoder().decode(TemplateManifest.self, from: data)
        try spec.validate()
        _ = try regular(folder.appending(path: spec.script), limit: 256 << 10)
        return spec
    }
    private static func regular(_ file: URL, limit: Int) throws -> Data {
        let values = try file.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
        guard values.isSymbolicLink != true, values.isRegularFile == true, (values.fileSize ?? Int.max) <= limit else { throw StoreError.invalid(["\(file.lastPathComponent): expected a regular file within \(limit) bytes"]) }
        let data = try Data(contentsOf: file)
        guard data.count <= limit else { throw StoreError.invalid(["File grew beyond its size limit"]) }
        return data
    }
    private static func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    private static func hashes(_ directory: URL) throws -> [String: String] {
        guard try directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else { throw StoreError.invalid(["Template folders must not be symlinks"]) }
        var result: [String: String] = [:]
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            result[file.lastPathComponent] = digest(try regular(file, limit: 256 << 10))
        }
        return result
    }
    private func readSeeds() throws -> [String: Seed] {
        let index = folder.appending(path: ".bundled.json")
        guard FileManager.default.fileExists(atPath: index.path) else { return [:] }
        let seeds = try JSONDecoder().decode([String: Seed].self, from: Self.regular(index, limit: 1 << 20))
        guard seeds.count <= 512, seeds.allSatisfy({ id, seed in
            let idOK = id.range(of: #"^[a-z0-9][a-z0-9-]{0,39}$"#, options: .regularExpression) != nil
            let stageOK = seed.staged.map { $0.range(of: #"^[1-9][0-9]*-[a-f0-9]{12}$"#, options: .regularExpression) != nil } ?? true
            let hashesOK = seed.hashes.allSatisfy { name, hash in
                !name.isEmpty && !name.contains("/") && !name.contains("\\") && hash.range(of: #"^[a-f0-9]{64}$"#, options: .regularExpression) != nil
            }
            return idOK && stageOK && hashesOK && seed.revision >= 0
        }) else { throw StoreError.invalid(["Invalid bundled-template tracking index; existing files were preserved"]) }
        return seeds
    }
    private func copy(_ source: URL, to destination: URL, expected: [String: String]? = nil) throws {
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let temporary = destination.deletingLastPathComponent().appending(path: ".template-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try FileManager.default.copyItem(at: source, to: temporary)
        if let expected {
            guard try Self.hashes(destination) == expected else { throw StoreError.invalid(["Template changed while installing its update; user files preserved"]) }
            guard renameatx_np(AT_FDCWD, temporary.path, AT_FDCWD, destination.path, UInt32(RENAME_SWAP)) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        } else { try FileManager.default.moveItem(at: temporary, to: destination) }
    }
}
