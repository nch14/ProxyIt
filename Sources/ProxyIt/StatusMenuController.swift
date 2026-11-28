import AppKit
import SwiftUI
import ProxyItCore
import Combine

private final class LaunchTarget: NSObject {
    let app: TargetApp
    let profile: Profile

    init(app: TargetApp, profile: Profile) {
        self.app = app
        self.profile = profile
    }
}

/// Preserve custom images on real NSMenuItems instead of adapting SwiftUI labels.
@MainActor
final class StatusMenuController: NSObject, NSMenuDelegate, NSMenuItemValidation {
    private let model: AppModel
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let statusMenu = NSMenu()
    private var windows: [String: NSWindow] = [:]
    private var restartObservation: AnyCancellable?
    private var errorObservation: AnyCancellable?

    init(model: AppModel) {
        self.model = model
        super.init()
        statusItem.button?.image = AppIdentity.menuBarIcon
        statusItem.button?.toolTip = AppIdentity.name
        statusItem.button?.setAccessibilityLabel(AppIdentity.name)
        statusMenu.delegate = self
        statusMenu.autoenablesItems = false
        statusItem.menu = statusMenu
        installMainMenu()
        rebuildMenu()
        restartObservation = model.$restartRequest.compactMap { $0 }.sink { [weak self] request in
            // Let the menu close and the published value finish updating before presenting a modal alert.
            Task { @MainActor [weak self] in self?.confirmRestart(request) }
        }
        errorObservation = model.$errorMessage.compactMap { $0 }.sink { [weak self] message in
            Task { @MainActor [weak self] in self?.presentError(message) }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === statusMenu { rebuildMenu() }
    }

    private func item(_ title: String, action: Selector? = nil, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func infoItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func rebuildMenu() {
        statusMenu.removeAllItems()
        if model.loadError != nil {
            statusMenu.addItem(item("配置读取失败，打开配置修复…", action: #selector(openConfiguration)))
            statusMenu.addItem(.separator())
        }
        let profilesItem = item("默认 Profile：\(model.saved.selectedProfile?.name ?? "未选择")")
        let profiles = NSMenu()
        profiles.autoenablesItems = false
        for profile in model.saved.profiles {
            let choice = item(profile.name, action: #selector(selectProfile(_:)))
            choice.representedObject = profile.id.uuidString
            choice.state = model.saved.selectedProfileID == profile.id ? .on : .off
            choice.isEnabled = model.canLaunch && !model.dirty
            profiles.addItem(choice)
        }
        profilesItem.submenu = profiles
        statusMenu.addItem(profilesItem)
        if model.dirty { statusMenu.addItem(infoItem("配置窗口有未保存更改")) }
        statusMenu.addItem(.separator())
        for app in TargetApp.allCases {
            let running = (try? model.isRunning(app)) ?? false
            let fixedProfile = model.saved.profileID(for: app).flatMap { id in
                model.saved.profiles.first { $0.id == id }
            }
            let verb = running ? "重启" : "启动"
            let title = fixedProfile.map { "\(verb) \(app.name)（\($0.name)）" } ?? "\(verb) \(app.name)"
            let entry = item(running ? "\(title)…" : title, action: #selector(launchApp(_:)))
            entry.representedObject = app.rawValue
            entry.image = AppIdentity.icon(for: app, configuration: model.saved)
            entry.isEnabled = model.canLaunch
            statusMenu.addItem(entry)
        }
        let terminalFixedProfile = model.saved.terminalProfileID.flatMap { id in
            model.saved.profiles.first { $0.id == id }
        }
        let terminalTitle = terminalFixedProfile.map { "打开终端（\($0.name)）" } ?? "打开终端"
        let terminalEntry = item(terminalTitle, action: #selector(openTerminal))
        terminalEntry.image = AppIdentity.terminalIcon()
        terminalEntry.isEnabled = model.canLaunch
        statusMenu.addItem(terminalEntry)
        if model.saved.profiles.count > 1 {
            let customItem = item("指定 Profile 启动")
            let customMenu = NSMenu()
            customMenu.autoenablesItems = false
            for (index, app) in TargetApp.allCases.enumerated() {
                if index > 0 { customMenu.addItem(.separator()) }
                let running = (try? model.isRunning(app)) ?? false
                let headerTitle = running ? "\(app.name)（重启…）" : app.name
                if #available(macOS 14.0, *) {
                    customMenu.addItem(.sectionHeader(title: headerTitle))
                } else {
                    customMenu.addItem(infoItem(headerTitle))
                }
                for profile in model.saved.profiles {
                    let choice = item(profile.name, action: #selector(launchAppWithProfile(_:)))
                    choice.representedObject = LaunchTarget(app: app, profile: profile)
                    choice.isEnabled = model.canLaunch
                    customMenu.addItem(choice)
                }
            }
            customMenu.addItem(.separator())
            if #available(macOS 14.0, *) {
                customMenu.addItem(.sectionHeader(title: "终端"))
            } else {
                customMenu.addItem(infoItem("终端"))
            }
            for profile in model.saved.profiles {
                let choice = item(profile.name, action: #selector(openTerminalWithProfile(_:)))
                choice.representedObject = profile.id.uuidString
                choice.isEnabled = model.canLaunch
                customMenu.addItem(choice)
            }
            customItem.submenu = customMenu
            statusMenu.addItem(customItem)
        }
        statusMenu.addItem(.separator())
        statusMenu.addItem(item("配置…", action: #selector(openConfiguration), key: ","))
        statusMenu.addItem(item("关于 ProxyIt…", action: #selector(openAbout)))
        statusMenu.addItem(item("退出 ProxyIt", action: #selector(quit), key: "q"))
    }

    @objc private func selectProfile(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String, let id = UUID(uuidString: value) else { return }
        model.selectProfile(id)
    }

    @objc private func launchApp(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String, let app = TargetApp(rawValue: value) else { return }
        // Recheck after clicking: the app may have started or stopped while the menu was open.
        model.requestLaunch(app)
    }

    @objc private func launchAppWithProfile(_ sender: NSMenuItem) {
        guard let target = sender.representedObject as? LaunchTarget else { return }
        model.requestLaunch(target.app, profile: target.profile)
    }

    @objc private func openTerminal() {
        model.openTerminal()
    }

    @objc private func openTerminalWithProfile(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String,
              let id = UUID(uuidString: value),
              let profile = model.saved.profiles.first(where: { $0.id == id }) else { return }
        model.openTerminal(profile: profile)
    }

    private func confirmRestart(_ request: RestartRequest) {
        guard model.restartRequest == request else { return }
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.icon = AppIdentity.icon(for: request.app, configuration: model.saved, size: 64)
        alert.messageText = "重启 \(request.app.name)？"
        alert.informativeText = "将使用 Profile「\(request.profile.name)」重启，请先保存未保存的工作。"
        let cancel = alert.addButton(withTitle: "取消")
        let restart = alert.addButton(withTitle: "重启")
        cancel.keyEquivalent = "\u{1b}"
        restart.keyEquivalent = ""
        alert.window.defaultButtonCell = cancel.cell as? NSButtonCell
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        model.resolveRestart(request, confirmed: response == .alertSecondButtonReturn)
    }

    private func presentError(_ message: String) {
        guard model.errorMessage == message else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "操作未完成"
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
        model.errorMessage = nil
    }

    func showConfiguration() {
        showWindow("configuration", title: "ProxyIt 配置", size: NSSize(width: 820, height: 620),
                   minimum: NSSize(width: 760, height: 560), resizable: true) { AnyView(ConfigurationView(model: model)) }
    }

    @objc private func openConfiguration() { showConfiguration() }
    @objc private func openAbout() {
        showWindow("about", title: "关于 ProxyIt", resizable: false) { AnyView(AboutView()) }
    }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func saveConfiguration() { model.save() }

    private func showWindow(_ id: String, title: String, size: NSSize? = nil, minimum: NSSize? = nil,
                            resizable: Bool, content: () -> AnyView) {
        let window: NSWindow
        if let existing = windows[id] {
            window = existing
        } else {
            let host = NSHostingController(rootView: content())
            window = NSWindow(contentViewController: host)
            window.title = title
            window.styleMask = resizable ? [.titled, .closable, .miniaturizable, .resizable] : [.titled, .closable]
            window.isReleasedWhenClosed = false
            if let size { window.setContentSize(size) }
            else { window.setContentSize(host.view.fittingSize) }
            if let minimum { window.contentMinSize = minimum }
            window.center()
            windows[id] = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func installMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "ProxyIt")
        appMenu.addItem(item("关于 ProxyIt…", action: #selector(openAbout)))
        appMenu.addItem(item("配置…", action: #selector(openConfiguration), key: ","))
        appMenu.addItem(item("保存配置", action: #selector(saveConfiguration), key: "s"))
        appMenu.addItem(.separator())
        appMenu.addItem(item("退出 ProxyIt", action: #selector(quit), key: "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "编辑")
        for (title, selector, key) in [("撤销", "undo:", "z"), ("剪切", "cut:", "x"),
                                        ("复制", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a")] {
            edit.addItem(NSMenuItem(title: title, action: Selector(selector), keyEquivalent: key))
        }
        editItem.submenu = edit
        main.addItem(editItem)
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(NSMenuItem(title: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.mainMenu = main
        NSApp.windowsMenu = windowMenu
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(saveConfiguration) { return model.dirty && !model.busy && model.loadError == nil }
        return true
    }
}
