import AppKit
import Foundation

enum InstalledAppIcon {
    static func image(at appURL: URL) -> NSImage {
        // Direct bundle resources also work when IconServices is unavailable or returns a generic icon.
        if let bundle = Bundle(url: appURL) {
            if let filename = bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
               let url = bundle.url(forResource: filename, withExtension: nil)
                ?? bundle.url(forResource: filename, withExtension: "icns"),
               let image = NSImage(contentsOf: url), image.isValid {
                return image
            }
            if let name = bundle.object(forInfoDictionaryKey: "CFBundleIconName") as? String,
               let image = bundle.image(forResource: NSImage.Name(name)), image.isValid {
                return image.copy() as? NSImage ?? image
            }
        }
        let icon = NSWorkspace.shared.icon(forFile: appURL.path)
        return icon.copy() as? NSImage ?? icon
    }
}
