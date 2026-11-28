import AppKit
import Foundation
import ProxyItCore

enum AppIdentity {
    static let name = "ProxyIt"
    static let tagline = "macOS 应用代理启动器"
    static let summary = "轻量的 macOS 应用代理启动器"
    static let projectURL = URL(string: "https://github.com/nch14/ProxyIt")!
    static let issuesURL = URL(string: "https://github.com/nch14/ProxyIt/issues")!

    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版" }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "本地" }
    static var versionDescription: String { "版本 \(version)（\(build)）" }
    static var copyright: String {
        Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String ?? "Copyright © 2026 nch14."
    }

    // SwiftPM's generated accessor searches beside the executable; an app keeps resources in Contents/Resources.
    private static let resourceBundle: Bundle = {
        if let url = Bundle.main.resourceURL?.appendingPathComponent("ProxyIt_ProxyIt.bundle"), let bundle = Bundle(url: url) { return bundle }
        return Bundle.module
    }()

    static let icon: NSImage = {
        guard let url = resourceBundle.url(forResource: "AppIcon", withExtension: "png", subdirectory: "Assets"),
              let image = NSImage(contentsOf: url) else { preconditionFailure("Missing bundled app icon") }
        return image
    }()

    static let menuBarIcon: NSImage = {
        guard let url = resourceBundle.url(forResource: "MenuBarIcon", withExtension: "pdf", subdirectory: "Assets"),
              let image = NSImage(contentsOf: url) else { preconditionFailure("Missing bundled menu-bar icon") }
        image.isTemplate = true
        image.size = NSSize(width: 18, height: 18)
        return image
    }()

    static func icon(for app: TargetApp, configuration: Configuration, size: CGFloat = 18) -> NSImage {
        let image: NSImage
        if let url = try? AppInstallation.url(for: app, configuredPath: configuration.path(for: app)) {
            image = InstalledAppIcon.image(at: url)
            image.isTemplate = false
        } else {
            image = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: "未找到 \(app.name)")!
        }
        image.size = NSSize(width: size, height: size)
        return image
    }

    @MainActor
    static func terminalIcon(size: CGFloat = 18) -> NSImage {
        let image: NSImage
        if let url = TerminalLauncher.defaultTerminalURL() {
            image = InstalledAppIcon.image(at: url)
            image.isTemplate = false
        } else {
            image = NSImage(systemSymbolName: "terminal", accessibilityDescription: "终端")!
        }
        image.size = NSSize(width: size, height: size)
        return image
    }
}
