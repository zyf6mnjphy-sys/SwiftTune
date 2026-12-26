import Foundation

public struct VersionedDocument<Value: Codable>: Codable {
    public var schemaVersion = 1
    public var value: Value
    public init(_ value: Value) { self.value = value }
}

public struct AppPaths: Sendable {
    public let root: URL
    public var artwork: URL { root.appendingPathComponent("Artwork", isDirectory: true) }
    public var lyrics: URL { root.appendingPathComponent("Lyrics", isDirectory: true) }
    public var sessionsCache: URL { root.appendingPathComponent("SessionCache", isDirectory: true) }
    public init(root: URL? = nil) {
        let verificationRoot = ProcessInfo.processInfo.environment["SWIFTTUNE_DATA_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
        self.root = root ?? verificationRoot ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("SwiftTune", isDirectory: true)
    }
    public func prepare() throws {
        for url in [root, artwork, lyrics, sessionsCache] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }
}

public actor JSONStore {
    public let paths: AppPaths
    public init(paths: AppPaths = .init()) { self.paths = paths }
    public func load<T: Codable>(_ name: String, default fallback: T) throws -> T {
        try paths.prepare()
        let url = paths.root.appendingPathComponent(name + ".json")
        guard FileManager.default.fileExists(atPath: url.path) else { return fallback }
        let document = try JSONDecoder().decode(VersionedDocument<T>.self, from: Data(contentsOf: url))
        guard document.schemaVersion == 1 else { throw SwiftTuneError.message("不支持的数据版本：\(name)。原文件已保留。") }
        return document.value
    }
    public func save<T: Codable>(_ value: T, name: String) throws {
        try paths.prepare()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(VersionedDocument(value)).write(to: paths.root.appendingPathComponent(name + ".json"), options: .atomic)
    }
}
