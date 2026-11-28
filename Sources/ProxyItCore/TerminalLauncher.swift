import AppKit
import Foundation

public enum TerminalLaunchScript {
    public static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public static func summary(for settings: LaunchSettings) -> String {
        var uniqueValues: [String] = []
        for key in ["http_proxy", "https_proxy", "all_proxy"] {
            guard let value = settings.proxyEnvironment[key], !value.isEmpty else { continue }
            if !uniqueValues.contains(value) {
                uniqueValues.append(value)
            }
        }
        return uniqueValues.joined(separator: ", ")
    }

    public static func render(profile: Profile, settings: LaunchSettings) -> String {
        var lines = [
            "#!/bin/sh",
            "rm -f -- \"$0\"",
            "unset http_proxy HTTP_PROXY https_proxy HTTPS_PROXY all_proxy ALL_PROXY no_proxy NO_PROXY PROXYIT_PROFILE"
        ]
        for key in settings.proxyEnvironment.keys.sorted() {
            guard let value = settings.proxyEnvironment[key], !value.isEmpty else { continue }
            lines.append("export \(key)=\(shellQuote(value))")
        }
        let profileName = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let proxySummary = summary(for: settings)
        lines.append("cd \"$HOME\" 2>/dev/null || true")
        lines.append("clear 2>/dev/null || true")
        lines.append("printf '[ProxyIt] %s · %s\\n' \(shellQuote(profileName)) \(shellQuote(proxySummary))")
        lines.append("shell_bin=\"${SHELL:-/bin/zsh}\"")
        lines.append("[ -x \"$shell_bin\" ] || shell_bin=\"/bin/zsh\"")
        lines.append("exec \"$shell_bin\" -l")
        return lines.joined(separator: "\n") + "\n"
    }
}

@MainActor
public final class TerminalLauncher {
    private let scriptDirectory: URL
    private let terminalURLProvider: () -> URL?
    private let openScript: (URL, URL) async throws -> Void

    public static func defaultTerminalURL() -> URL? {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
            return url
        }
        let fallback = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        return FileManager.default.fileExists(atPath: fallback.path) ? fallback : nil
    }

    public init() {
        scriptDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("ProxyIt-Terminal", isDirectory: true)
        terminalURLProvider = Self.defaultTerminalURL
        openScript = { scriptURL, terminalURL in
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            _ = try await NSWorkspace.shared.open([scriptURL], withApplicationAt: terminalURL, configuration: configuration)
        }
    }

    init(
        scriptDirectory: URL,
        terminalURLProvider: @escaping () -> URL?,
        openScript: @escaping (URL, URL) async throws -> Void
    ) {
        self.scriptDirectory = scriptDirectory
        self.terminalURLProvider = terminalURLProvider
        self.openScript = openScript
    }

    public func open(configuration: Configuration, profile: Profile? = nil) async throws {
        guard let targetProfile = profile ?? configuration.effectiveTerminalProfile else {
            throw ProxyItError("请选择一个 Profile。")
        }
        let settings = try LaunchSettings(profile: targetProfile)
        guard let terminalURL = terminalURLProvider() else {
            throw ProxyItError("未找到系统终端（Terminal.app）。")
        }

        let fileManager = FileManager.default
        try fileManager.createDirectory(at: scriptDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptDirectory.path)
        sweepStaleScripts(in: scriptDirectory, fileManager: fileManager)

        let scriptURL = scriptDirectory.appendingPathComponent("proxyit-\(UUID().uuidString).command")
        let script = TerminalLaunchScript.render(profile: targetProfile, settings: settings)
        try Data(script.utf8).write(to: scriptURL, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        do {
            try await openScript(scriptURL, terminalURL)
        } catch {
            try? fileManager.removeItem(at: scriptURL)
            throw error
        }
    }

    private func sweepStaleScripts(in directory: URL, fileManager: FileManager) {
        let cutoff = Date().addingTimeInterval(-300)
        guard let items = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        for item in items where item.pathExtension == "command" {
            let modified = (try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantFuture
            if modified < cutoff {
                try? fileManager.removeItem(at: item)
            }
        }
    }
}
