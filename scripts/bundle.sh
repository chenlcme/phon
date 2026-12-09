#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

universal=0
for arg in "$@"; do
    case "$arg" in
        --universal) universal=1 ;;
        -h|--help)
            echo "Usage: ./scripts/bundle.sh [--universal]"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            exit 2
            ;;
    esac
done
if [[ "${UNIVERSAL:-0}" == "1" ]]; then
    universal=1
fi

export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$PWD/.build/clang-cache}"
mkdir -p "$CLANG_MODULE_CACHE_PATH"

app_name="Phon"
bundle_id="io.github.chenlcme.phon"
executable_name="Phon"
bundle_name="Phon_Phon.bundle"

if [[ -n "${APP_VERSION:-}" ]]; then
    app_version="$APP_VERSION"
elif [[ -f VERSION ]]; then
    app_version="$(tr -d '[:space:]' < VERSION)"
else
    app_version="1.0.0"
fi
build_number="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"

mkdir -p dist
stage="$(mktemp -d "$PWD/dist/.app.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
app="$stage/${app_name}.app"
contents="$app/Contents"
resources="$contents/Resources"
mkdir -p "$contents/MacOS" "$resources"

common_args=(-c release --disable-sandbox --cache-path "$PWD/.build/swiftpm-cache")

if [[ "$universal" -eq 1 ]]; then
    arm_args=("${common_args[@]}" --scratch-path "$PWD/.build/release-arm64" --triple arm64-apple-macosx)
    x64_args=("${common_args[@]}" --scratch-path "$PWD/.build/release-x86_64" --triple x86_64-apple-macosx)

    swift build "${arm_args[@]}"
    arm_bin_dir="$(swift build "${arm_args[@]}" --show-bin-path)"

    swift build "${x64_args[@]}"
    x64_bin_dir="$(swift build "${x64_args[@]}" --show-bin-path)"

    /usr/bin/lipo -create \
        "$arm_bin_dir/$executable_name" \
        "$x64_bin_dir/$executable_name" \
        -output "$contents/MacOS/$executable_name"
    /usr/bin/lipo -archs "$contents/MacOS/$executable_name"
    cp -R "$arm_bin_dir/$bundle_name" "$resources/"
else
    swift build "${common_args[@]}"
    bin_dir="$(swift build "${common_args[@]}" --show-bin-path)"
    cp "$bin_dir/$executable_name" "$contents/MacOS/"
    cp -R "$bin_dir/$bundle_name" "$resources/"
fi

cat > "$contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleDisplayName</key><string>${app_name}</string>
    <key>CFBundleName</key><string>${app_name}</string>
    <key>CFBundleIdentifier</key><string>${bundle_id}</string>
    <key>CFBundleExecutable</key><string>${executable_name}</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleVersion</key><string>${build_number}</string>
    <key>CFBundleShortVersionString</key><string>${app_version}</string>
    <key>CFBundleLocalizations</key><array><string>en</string><string>zh-Hans</string></array>
    <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
    <key>NSHumanReadableCopyright</key><string>Copyright © 2026 Phon Contributors. Licensed under GNU GPL v3.0 or later.</string>
    <!-- AI model endpoints are user-configurable and can use local HTTP (e.g. Ollama). -->
    <key>NSAppTransportSecurity</key>
    <dict><key>NSAllowsArbitraryLoads</key><true/></dict>
    <key>NSAudioCaptureUsageDescription</key>
    <string>Phon processes only its own playback audio to provide headphone calibration, Smart Sound, EQ, stereo width, and loudness leveling.</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

/usr/bin/plutil -lint "$contents/Info.plist"
mkdir -p "$resources/en.lproj" "$resources/zh-Hans.lproj"
cat > "$resources/en.lproj/InfoPlist.strings" <<'STRINGS'
"NSAudioCaptureUsageDescription" = "Phon processes only its own playback audio to provide headphone calibration, Smart Sound, EQ, stereo width, and loudness leveling.";
STRINGS
cat > "$resources/zh-Hans.lproj/InfoPlist.strings" <<'STRINGS'
"NSAudioCaptureUsageDescription" = "Phon 仅处理自身播放的音频，用于耳机校准、智能音效、均衡器、立体声宽度和响度均衡。";
STRINGS
/usr/bin/plutil -lint "$resources/en.lproj/InfoPlist.strings" "$resources/zh-Hans.lproj/InfoPlist.strings"

swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" scripts/generate_icon.swift "$resources/AppIcon.icns"

if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
    /usr/bin/plutil -lint scripts/DirectDistribution.entitlements
    /usr/bin/codesign --force --options runtime --timestamp \
        --entitlements scripts/DirectDistribution.entitlements \
        --sign "$CODESIGN_IDENTITY" "$app"
else
    /usr/bin/codesign --force --deep --sign - "$app"
fi

/usr/bin/codesign --verify --deep --strict "$app"
"$contents/MacOS/$executable_name" --verify-resources "$resources/$bundle_name"

rm -rf "dist/${app_name}.app"
mv "$app" "dist/${app_name}.app"
echo "Built dist/${app_name}.app (v${app_version} build ${build_number}, universal=${universal})"
