import Foundation

public struct ProxyItError: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public struct Profile: Identifiable, Codable, Equatable {
    public var id: UUID
    public var name: String
    public var http: String
    public var https: String
    public var socks: String
    public var bypass: String

    public init(id: UUID = UUID(), name: String = "本地代理", http: String = "http://127.0.0.1:7890",
                https: String = "", socks: String = "", bypass: String = "localhost,127.0.0.1,::1") {
        self.id = id
        self.name = name
        self.http = http
        self.https = https
        self.socks = socks
        self.bypass = bypass
    }
}

public enum TargetApp: String, CaseIterable, Identifiable, Codable {
    case chatgpt, antigravity
    public var id: String { rawValue }
    public var name: String { self == .chatgpt ? "ChatGPT" : "Antigravity" }
}

public struct Configuration: Codable, Equatable {
    public var version: Int = 1
    public var profiles: [Profile]
    public var selectedProfileID: UUID
    public var chatgptPath: String = ""
    public var antigravityPath: String = ""
    public var chatgptProfileID: UUID? = nil
    public var antigravityProfileID: UUID? = nil
    public var terminalProfileID: UUID? = nil

    public init(profiles: [Profile] = [Profile()], selectedProfileID: UUID? = nil) {
        self.profiles = profiles
        self.selectedProfileID = selectedProfileID ?? profiles.first?.id ?? UUID()
    }

    public var selectedProfile: Profile? { profiles.first { $0.id == selectedProfileID } }
    public func path(for app: TargetApp) -> String { app == .chatgpt ? chatgptPath : antigravityPath }

    public func profileID(for app: TargetApp) -> UUID? {
        app == .chatgpt ? chatgptProfileID : antigravityProfileID
    }

    public mutating func setProfileID(_ id: UUID?, for app: TargetApp) {
        switch app {
        case .chatgpt: chatgptProfileID = id
        case .antigravity: antigravityProfileID = id
        }
    }

    public func effectiveProfile(for app: TargetApp) -> Profile? {
        if let overrideID = profileID(for: app), let override = profiles.first(where: { $0.id == overrideID }) {
            return override
        }
        return selectedProfile
    }

    public var effectiveTerminalProfile: Profile? {
        if let overrideID = terminalProfileID, let override = profiles.first(where: { $0.id == overrideID }) {
            return override
        }
        return selectedProfile
    }

    public func validate() throws {
        guard version == 1 else { throw ProxyItError("配置版本不受支持，请更新 ProxyIt。") }
        guard !profiles.isEmpty, selectedProfile != nil else { throw ProxyItError("至少保留一个 Profile，并选择默认项。") }
        guard Set(profiles.map(\.id)).count == profiles.count else { throw ProxyItError("Profile 标识重复。") }
        for app in TargetApp.allCases {
            if let overrideID = profileID(for: app), !profiles.contains(where: { $0.id == overrideID }) {
                throw ProxyItError("\(app.name) 指定的 Profile 不存在。")
            }
        }
        if let overrideID = terminalProfileID, !profiles.contains(where: { $0.id == overrideID }) {
            throw ProxyItError("终端指定的 Profile 不存在。")
        }
        var names = Set<String>()
        for profile in profiles {
            let name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, names.insert(name.lowercased()).inserted else {
                throw ProxyItError("Profile 名称不能为空或重复。")
            }
            _ = try LaunchSettings(profile: profile)
        }
    }
}

public struct ConfigurationStore {
    public let url: URL
    public init(url: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("ProxyIt/config.json")) { self.url = url }

    public func load() throws -> Configuration {
        guard FileManager.default.fileExists(atPath: url.path) else { return Configuration() }
        let config = try JSONDecoder().decode(Configuration.self, from: Data(contentsOf: url))
        try config.validate()
        return config
    }

    public func save(_ config: Configuration) throws {
        try config.validate()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(config).write(to: url, options: .atomic)
    }
}
