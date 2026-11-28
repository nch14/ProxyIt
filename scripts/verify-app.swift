import AppKit
import ImageIO
import Foundation

func require(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        fputs("Bundle verification failed: \(message)\n", stderr)
        exit(1)
    }
}

let appURL = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "dist/ProxyIt.app").standardizedFileURL
guard let bundle = Bundle(url: appURL), let resources = bundle.resourceURL else {
    fputs("Cannot open app bundle\n", stderr)
    exit(1)
}
let info = bundle.infoDictionary ?? [:]
require(info["CFBundleName"] as? String == "ProxyIt", "app name")
require(bundle.bundleIdentifier == "io.github.nch14.ProxyIt", "bundle identifier")
require(info["LSApplicationCategoryType"] as? String == "public.app-category.utilities", "category")
require(info["LSUIElement"] as? Bool == true, "menu-bar mode")
require((info["CFBundleLocalizations"] as? [String])?.contains("zh-Hans") == true, "language declaration")
for key in ["CFBundleShortVersionString", "CFBundleVersion", "NSHumanReadableCopyright"] {
    require(!(info[key] as? String ?? "").isEmpty, key)
}

let iconURL = resources.appendingPathComponent(info["CFBundleIconFile"] as? String ?? "missing")
guard let source = CGImageSourceCreateWithURL(iconURL as CFURL, nil) else {
    fputs("Cannot decode app icon\n", stderr)
    exit(1)
}
var sizes = Set<Int>()
for index in 0..<CGImageSourceGetCount(source) {
    guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else {
        fputs("Cannot decode icon representation \(index)\n", stderr)
        exit(1)
    }
    require(image.width == image.height, "non-square app icon")
    sizes.insert(image.width)
}
require(Set([16, 32, 64, 128, 256, 512, 1024]).isSubset(of: sizes), "missing icon resolutions")

guard let assetBundle = Bundle(url: resources.appendingPathComponent("ProxyIt_ProxyIt.bundle")),
      let pngURL = assetBundle.url(forResource: "AppIcon", withExtension: "png", subdirectory: "Assets"),
      let menuURL = assetBundle.url(forResource: "MenuBarIcon", withExtension: "pdf", subdirectory: "Assets") else {
    fputs("Missing bundled UI assets\n", stderr)
    exit(1)
}
require(NSImage(contentsOf: pngURL)?.isValid == true, "configuration/about icon")
guard let pdf = CGPDFDocument(menuURL as CFURL), let page = pdf.page(at: 1) else {
    fputs("Cannot decode menu-bar PDF\n", stderr)
    exit(1)
}
require(page.getBoxRect(.mediaBox).size == CGSize(width: 18, height: 18), "menu-bar icon dimensions")
let privacy = resources.appendingPathComponent("PrivacyInfo.xcprivacy")
let data = try Data(contentsOf: privacy)
let manifest = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
require(manifest?["NSPrivacyTracking"] as? Bool == false, "privacy manifest")
print("Verified metadata, privacy manifest, UI resource bundle, 18pt menu icon, and app icon sizes: \(sizes.sorted()).")
