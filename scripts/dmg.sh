#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

universal_flag=()
for arg in "$@"; do
    case "$arg" in
        --universal) universal_flag=(--universal) ;;
        -h|--help)
            echo "Usage: ./scripts/dmg.sh [--universal]"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            exit 2
            ;;
    esac
done

app_name="Phon"
app="dist/${app_name}.app"

if [[ "${#universal_flag[@]}" -gt 0 ]] || [[ ! -d "$app" ]] || ! /usr/bin/codesign --verify --deep --strict "$app"; then
    ./scripts/bundle.sh "${universal_flag[@]}"
fi

dmg_output="dist/${DMG_NAME:-Phon.dmg}"
stage="$(mktemp -d "$PWD/dist/.dmg.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/payload"
/usr/bin/ditto "$app" "$stage/payload/${app_name}.app"
ln -s /Applications "$stage/payload/Applications"

# Build the HFS+ filesystem without attaching a temporary disk device.
/usr/bin/hdiutil makehybrid -hfs -hfs-volume-name "$app_name" \
    -o "$stage/payload.dmg" "$stage/payload"
/usr/bin/hdiutil convert "$stage/payload.dmg" -format UDZO -o "$stage/out.dmg"

if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
    /usr/bin/codesign --force --timestamp --sign "$CODESIGN_IDENTITY" "$stage/out.dmg"
fi

mv -f "$stage/out.dmg" "$dmg_output"
shasum -a 256 "$dmg_output" > "${dmg_output}.sha256"
echo "Built $dmg_output"
cat "${dmg_output}.sha256"
