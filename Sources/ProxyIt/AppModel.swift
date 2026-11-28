import AppKit
import SwiftUI
import ProxyItCore

struct RestartRequest: Equatable {
    let app: TargetApp
    let profile: Profile
}

@MainActor
final class AppModel: ObservableObject {
    @Published var saved: Configuration
    @Published var draft: Configuration {
        didSet {
            if !busy, saved != draft, statusMessage != nil {
                statusMessage = nil
            }
        }
    }
    @Published var editingID: UUID?
    @Published var busy = false
    @Published var statusMessage: String? = nil
    @Published var errorMessage: String?
    @Published var loadError: String?
    @Published var restartRequest: RestartRequest?
    let store = ConfigurationStore()
    private let launcher = AppLauncher()
    private let terminalLauncher = TerminalLauncher()

    init() {
        do {
            let configuration = try store.load()
            saved = configuration
            draft = configuration
            editingID = configuration.selectedProfileID
        } catch {
            let fallback = Configuration()
            saved = fallback
            draft = fallback
            editingID = fallback.selectedProfileID
            loadError = "无法读取配置：\(error.localizedDescription) 原文件已保留，请修复后重新载入。"
        }
    }

    var dirty: Bool { saved != draft }
    var canLaunch: Bool { !busy && loadError == nil && restartRequest == nil }

    func isRunning(_ app: TargetApp) throws -> Bool {
        try launcher.isRunning(app: app, configuration: saved)
    }

    func requestLaunch(_ app: TargetApp, profile: Profile? = nil) {
        guard canLaunch else { return }
        errorMessage = nil
        guard let targetProfile = profile ?? saved.effectiveProfile(for: app) else {
            errorMessage = "请选择一个 Profile。"
            return
        }
        do {
            if try isRunning(app) {
                restartRequest = RestartRequest(app: app, profile: targetProfile)
            } else {
                launch(app, profile: targetProfile)
            }
        } catch { errorMessage = error.localizedDescription }
    }

    func resolveRestart(_ request: RestartRequest, confirmed: Bool) {
        guard restartRequest == request else { return }
        restartRequest = nil
        if confirmed { launch(request.app, profile: request.profile, restart: true) }
    }

    func save() {
        guard loadError == nil else { return }
        do {
            try store.save(draft)
            saved = draft
            statusMessage = "已保存"
        } catch { errorMessage = error.localizedDescription }
    }

    func selectProfile(_ id: UUID) {
        guard canLaunch, !dirty, loadError == nil else { return }
        do {
            var next = saved
            next.selectedProfileID = id
            try store.save(next)
            saved = next
            draft.selectedProfileID = id
        } catch { errorMessage = error.localizedDescription }
    }

    func revert() {
        draft = saved
        editingID = saved.selectedProfileID
        statusMessage = nil
    }

    func reload() {
        do {
            let configuration = try store.load()
            saved = configuration
            draft = configuration
            editingID = configuration.selectedProfileID
            loadError = nil
            statusMessage = nil
        } catch { errorMessage = error.localizedDescription }
    }

    func addProfile(copy: Bool = false) {
        var profile = copy ? (draft.profiles.first { $0.id == editingID } ?? Profile()) : Profile()
        profile.id = UUID()
        let base = copy ? profile.name + " 副本" : "新 Profile"
        profile.name = uniqueName(base)
        draft.profiles.append(profile)
        editingID = profile.id
    }

    private func uniqueName(_ base: String) -> String {
        var name = base, suffix = 2
        let names = Set(draft.profiles.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        while names.contains(name.lowercased()) { name = "\(base) \(suffix)"; suffix += 1 }
        return name
    }

    func removeProfile() {
        guard draft.profiles.count > 1, let id = editingID else { return }
        draft.profiles.removeAll { $0.id == id }
        if draft.selectedProfileID == id { draft.selectedProfileID = draft.profiles[0].id }
        if draft.chatgptProfileID == id { draft.chatgptProfileID = nil }
        if draft.antigravityProfileID == id { draft.antigravityProfileID = nil }
        if draft.terminalProfileID == id { draft.terminalProfileID = nil }
        editingID = draft.profiles[0].id
    }

    func openTerminal(profile: Profile? = nil) {
        guard canLaunch else { return }
        errorMessage = nil
        guard let targetProfile = profile ?? saved.effectiveTerminalProfile else {
            errorMessage = "请选择一个 Profile。"
            return
        }
        busy = true
        statusMessage = "正在打开终端…"
        let configuration = saved
        Task {
            defer {
                busy = false
                statusMessage = nil
            }
            do {
                try await terminalLauncher.open(configuration: configuration, profile: targetProfile)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func chooseApp(_ app: TargetApp) {
        let panel = NSOpenPanel()
        panel.title = "选择 \(app.name).app"
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if app == .chatgpt { draft.chatgptPath = url.path } else { draft.antigravityPath = url.path }
    }

    func revealConfigFile() {
        let fileManager = FileManager.default
        do {
            if !fileManager.fileExists(atPath: store.url.path), loadError == nil {
                try store.save(saved)
            }
            if fileManager.fileExists(atPath: store.url.path) {
                NSWorkspace.shared.activateFileViewerSelecting([store.url])
            } else {
                let directory = store.url.deletingLastPathComponent()
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
                NSWorkspace.shared.open(directory)
            }
        } catch {
            errorMessage = "无法打开配置文件位置：\(error.localizedDescription)"
        }
    }

    private func launch(_ app: TargetApp, profile: Profile, restart: Bool = false) {
        guard canLaunch else { return }
        busy = true
        statusMessage = restart ? "正在重启 \(app.name)…" : "正在启动 \(app.name)…"
        let configuration = saved
        Task {
            defer {
                busy = false
                statusMessage = nil
            }
            do {
                try await launcher.launch(app: app, configuration: configuration, profile: profile, restart: restart)
            } catch AppLaunchError.alreadyRunning(let runningApp) {
                restartRequest = RestartRequest(app: runningApp, profile: profile)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
