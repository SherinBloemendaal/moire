#!/usr/bin/env bash
# Builds Moire.app into ./build, ad-hoc signed so it runs without a developer certificate.
#
#   VERSION=1.2.0   sets the version shown in Finder and About (default: the one in Resources/Info.plist)
#   UNIVERSAL=1     builds for Apple Silicon and Intel in one app (used for releases)
#   SIGN_IDENTITY   a Developer ID Application identity in a keychain codesign searches, such as
#                   "Developer ID Application: Vitrion B.V. (8QWWH5Q94A)": signs every piece of code
#                   with it, with the hardened runtime and a secure timestamp, as Apple's notary
#                   service requires (default: "-", an ad-hoc signature)
set -euo pipefail

cd "$(dirname "$0")"

arch_flags=()
if [ "${UNIVERSAL:-0}" = "1" ]; then
    arch_flags=(--arch arm64 --arch x86_64)
fi

swift build -c release --product Moire ${arch_flags[@]+"${arch_flags[@]}"}
swift build -c release --product moire-cli ${arch_flags[@]+"${arch_flags[@]}"}
bin_path="$(swift build -c release --product Moire ${arch_flags[@]+"${arch_flags[@]}"} --show-bin-path)"
binary="$bin_path/Moire"

app="build/Moire.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Helpers" "$app/Contents/Frameworks"
cp "$binary" "$app/Contents/MacOS/Moire"
# The command line tool; link it into your PATH to use it as `moire`.
cp "$bin_path/moire-cli" "$app/Contents/Helpers/moire"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
# Sparkle, which installs updates. ditto keeps the framework's symbolic links.
ditto "$bin_path/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
if ! otool -l "$app/Contents/MacOS/Moire" | grep -q "@executable_path/../Frameworks"; then
    install_name_tool -add_rpath "@executable_path/../Frameworks" "$app/Contents/MacOS/Moire"
fi

if [ -n "${VERSION:-}" ]; then
    plutil -replace CFBundleShortVersionString -string "$VERSION" "$app/Contents/Info.plist"
    plutil -replace CFBundleVersion -string "$VERSION" "$app/Contents/Info.plist"
fi

# Nested code is signed first, innermost first; a universal build leaves the helper without a
# signature. Sparkle ships ad-hoc signed, and with a Developer ID every part of the app must carry
# the team's signature, so its helpers are signed again here.
identity="${SIGN_IDENTITY:--}"
sign() {
    if [ "$identity" = "-" ]; then
        codesign --force --sign - "$@"
    else
        codesign --force --timestamp --options runtime --sign "$identity" "$@"
    fi
}
sparkle="$app/Contents/Frameworks/Sparkle.framework/Versions/B"
[ -d "$sparkle" ] || { echo "build-app: Sparkle.framework has no Versions/B; check the signing paths" >&2; exit 1; }
sign "$app/Contents/Helpers/moire"
sign "$sparkle/XPCServices/Installer.xpc"
# The downloader keeps the entitlements Sparkle gave it.
sign --preserve-metadata=entitlements "$sparkle/XPCServices/Downloader.xpc"
sign "$sparkle/Autoupdate"
sign "$sparkle/Updater.app"
sign "$app/Contents/Frameworks/Sparkle.framework"
sign "$app"
codesign --verify --deep --strict "$app"
echo "Built $app"
