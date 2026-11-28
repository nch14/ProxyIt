#!/bin/bash
set -euo pipefail

project_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project_root"

ARCH="${ARCH:-arm64}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
PACKAGE_DMG="${PACKAGE_DMG:-0}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
REGENERATE_BRAND="${REGENERATE_BRAND:-0}"

for arg in "$@"; do
    case "$arg" in
        --dmg) PACKAGE_DMG=1 ;;
        *)
            printf 'Unknown option: %s\n' "$arg" >&2
            exit 1
            ;;
    esac
done

if [ "$REGENERATE_BRAND" = "1" ] \
    || [ ! -f Resources/AppIcon.icns ] \
    || [ ! -f Sources/ProxyIt/Assets/AppIcon.png ] \
    || [ ! -f Sources/ProxyIt/Assets/MenuBarIcon.pdf ]; then
    bash scripts/generate-brand.sh
fi

bash scripts/swift.sh build -c release --arch "$ARCH"
binary_directory="$(bash scripts/swift.sh build -c release --arch "$ARCH" --show-bin-path)"
app_path="$project_root/dist/ProxyIt.app"
rm -rf "$app_path"
mkdir -p "$app_path/Contents/MacOS" "$app_path/Contents/Resources"

install -m 755 "$binary_directory/ProxyIt" "$app_path/Contents/MacOS/ProxyIt"
install -m 644 Resources/Info.plist "$app_path/Contents/Info.plist"
install -m 644 Resources/AppIcon.icns "$app_path/Contents/Resources/AppIcon.icns"
install -m 644 Resources/PrivacyInfo.xcprivacy "$app_path/Contents/Resources/PrivacyInfo.xcprivacy"
ditto "$binary_directory/ProxyIt_ProxyIt.bundle" "$app_path/Contents/Resources/ProxyIt_ProxyIt.bundle"

CLANG_MODULE_CACHE_PATH="$project_root/.build/ModuleCache" swift scripts/verify-app.swift "$app_path"

if [ "$SIGN_IDENTITY" = "-" ]; then
    /usr/bin/codesign --force --sign - "$app_path"
else
    /usr/bin/codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$app_path"
fi
/usr/bin/codesign --verify --deep --strict "$app_path"

# Notify Finder/Launch Services after replacing a bundle that may have been registered before it had an icon.
/usr/bin/touch "$app_path"
registration_tool="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [ -x "$registration_tool" ]; then
    "$registration_tool" -f "$app_path" || printf 'Could not refresh Launch Services; reopen the app after building.\n' >&2
fi
printf 'Built: %s\n' "$app_path"

if [ "$PACKAGE_DMG" = "1" ]; then
    version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
    dmg_name="ProxyIt-${version}-${ARCH}.dmg"
    dmg_path="$project_root/dist/$dmg_name"
    staging_dir="$(mktemp -d)"
    trap 'rm -rf "$staging_dir"' EXIT

    ditto "$app_path" "$staging_dir/ProxyIt.app"
    ln -s /Applications "$staging_dir/Applications"
    rm -f "$dmg_path" "${dmg_path}.sha256"
    /usr/bin/hdiutil create -volname "ProxyIt" -srcfolder "$staging_dir" -ov -format UDZO "$dmg_path" >/dev/null

    if [ "$SIGN_IDENTITY" != "-" ]; then
        /usr/bin/codesign --force --timestamp --sign "$SIGN_IDENTITY" "$dmg_path"
    fi

    if [ -n "$NOTARY_PROFILE" ]; then
        /usr/bin/xcrun notarytool submit "$dmg_path" --keychain-profile "$NOTARY_PROFILE" --wait
        /usr/bin/xcrun stapler staple "$dmg_path"
        /usr/bin/xcrun stapler validate "$dmg_path"
    fi

    (cd "$project_root/dist" && /usr/bin/shasum -a 256 "$dmg_name" > "${dmg_name}.sha256")
    printf 'Packaged: %s\n' "$dmg_path"
fi
