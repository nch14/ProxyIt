import AppKit
import Foundation

public enum AppInstallation {
    public static func bundleIdentifier(at url: URL) throws -> String {
        guard let data = try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let identifier = info["CFBundleIdentifier"] as? String, !identifier.isEmpty else {
            throw ProxyItError("无法读取应用标识，请重新选择有效的 .app 文件。")
        }
        return identifier
    }

    public static func url(for app: TargetApp, configuredPath: String) throws -> URL {
        let path = configuredPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let fileManager = FileManager.default
        if path.isEmpty {
            let candidates = [URL(fileURLWithPath: "/Applications/\(app.name).app"),
                              fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Applications/\(app.name).app")]
            guard let found = candidates.first(where: { fileManager.fileExists(atPath: $0.path) }) else {
                throw ProxyItError("未找到 \(app.name)，请在应用设置中选择安装位置。")
            }
            return found.resolvingSymlinksInPath()
        } else {
            let expanded = NSString(string: path).expandingTildeInPath
            guard expanded.hasPrefix("/") else { throw ProxyItError("应用位置需要使用绝对路径或 ~/ 路径。") }
            let url = URL(fileURLWithPath: expanded).resolvingSymlinksInPath()
            guard url.pathExtension == "app", fileManager.fileExists(atPath: url.path) else {
                throw ProxyItError("\(app.name) 的应用路径无效，请重新选择 .app 文件。")
            }
            return url
        }
    }
}

public struct PreparedLaunch {
    public let bundleURL: URL
    public let executableURL: URL
    public let bundleID: String
    public let settings: LaunchSettings

    public init(app: TargetApp, configuration: Configuration, profile: Profile? = nil) throws {
        guard let targetProfile = profile ?? configuration.effectiveProfile(for: app) else {
            throw ProxyItError("请选择一个 Profile。")
        }
        settings = try LaunchSettings(profile: targetProfile)
        bundleURL = try AppInstallation.url(for: app, configuredPath: configuration.path(for: app))
        let fileManager = FileManager.default
        guard bundleURL.pathExtension == "app",
              let data = try? Data(contentsOf: bundleURL.appendingPathComponent("Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let executable = info["CFBundleExecutable"] as? String, !executable.isEmpty,
              executable != ".", executable != "..", !executable.contains("/"),
              let identifier = info["CFBundleIdentifier"] as? String, !identifier.isEmpty else {
            throw ProxyItError("\(app.name) 的应用包无效，请重新选择 .app 文件。")
        }
        bundleID = identifier
        executableURL = bundleURL.appendingPathComponent("Contents/MacOS/\(executable)")
        guard fileManager.isExecutableFile(atPath: executableURL.path) else {
            throw ProxyItError("\(app.name) 的可执行文件不存在或无法执行。")
        }
        let electron = bundleURL.appendingPathComponent("Contents/Frameworks/Electron Framework.framework")
        let owl = bundleURL.appendingPathComponent("Contents/Resources/owl-electron-app.json")
        guard fileManager.fileExists(atPath: electron.path) || (app == .chatgpt && fileManager.fileExists(atPath: owl.path)) else {
            throw ProxyItError("此版本 \(app.name) 不支持当前代理启动方式，需要 Electron 或 ChatGPT owl 运行时。")
        }
    }
}

public enum AppLaunchError: LocalizedError, Equatable {
    case alreadyRunning(TargetApp)

    public var errorDescription: String? {
        switch self {
        case .alreadyRunning(let app): return "\(app.name) 已在运行，需要确认后重启才能应用代理配置。"
        }
    }
}

protocol RunningAppInstance {
    var isTerminated: Bool { get }
    func terminate() -> Bool
    func activateForLaunch()
}

extension NSRunningApplication: RunningAppInstance {
    func activateForLaunch() { activate(options: [.activateIgnoringOtherApps]) }
}

@MainActor
public final class AppLauncher {
    private let runningApplications: (String) -> [any RunningAppInstance]

    public init() {
        runningApplications = { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
    }

    init(runningApplications: @escaping (String) -> [any RunningAppInstance]) {
        self.runningApplications = runningApplications
    }

    public func isRunning(app: TargetApp, configuration: Configuration) throws -> Bool {
        let url = try AppInstallation.url(for: app, configuredPath: configuration.path(for: app))
        let identifier = try AppInstallation.bundleIdentifier(at: url)
        return runningApplications(identifier).contains { !$0.isTerminated }
    }

    public func launch(app: TargetApp, configuration: Configuration, profile: Profile? = nil, restart: Bool) async throws {
        // Finish every preflight before asking an existing instance to quit.
        let prepared = try PreparedLaunch(app: app, configuration: configuration, profile: profile)
        let instances = runningApplications(prepared.bundleID).filter { !$0.isTerminated }
        if !instances.isEmpty {
            guard restart else { throw AppLaunchError.alreadyRunning(app) }
            for instance in instances where !instance.isTerminated {
                guard instance.terminate() else { throw ProxyItError("\(app.name) 未接受退出请求，请手动退出后重试。") }
            }
            let deadline = Date().addingTimeInterval(20)
            while runningApplications(prepared.bundleID).contains(where: { !$0.isTerminated }) {
                guard Date() < deadline else { throw ProxyItError("等待 \(app.name) 退出超时。请处理未保存内容或退出提示后重试。") }
                try await Task.sleep(nanoseconds: 200_000_000)
            }
        }
        guard !runningApplications(prepared.bundleID).contains(where: { !$0.isTerminated }) else {
            throw AppLaunchError.alreadyRunning(app)
        }
        // Launch the bundle executable directly so environment replacement is explicit.
        let process = Process()
        process.executableURL = prepared.executableURL
        process.arguments = prepared.settings.arguments
        process.environment = prepared.settings.environment(inheriting: ProcessInfo.processInfo.environment)
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.qualityOfService = .userInitiated
        try process.run()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let running = runningApplications(prepared.bundleID).filter { !$0.isTerminated }
        if !process.isRunning && (process.terminationStatus != 0 || running.isEmpty) {
            throw ProxyItError("\(app.name) 在启动时退出，请检查应用及代理配置。")
        }
        running.first?.activateForLaunch()
    }
}
