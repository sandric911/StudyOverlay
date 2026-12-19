#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
update=0
if [[ "${1:-}" == "--update" ]]; then
    update=1
    shift
fi
out="${1:-$PWD/.build/StudyOverlay.app}"
if [[ $# -gt 1 || "$(basename "$out")" != "StudyOverlay.app" ]]; then
    echo "Usage: $0 [--update] [path/to/StudyOverlay.app]" >&2
    exit 1
fi
installed=/Applications/StudyOverlay.app
if [[ -L "$out" ]]; then
    echo "The output path must not be a symlink." >&2
    exit 1
fi
if [[ -e "$out" && "$out" -ef "$installed" && "$update" == 0 ]]; then
    echo "Use --update to replace the installed application." >&2
    exit 1
fi
identity="${CODESIGN_IDENTITY:-}"
if (( update )); then
    # Resolve a single certificate locally. Never guess between identities or
    # silently fall back to ad hoc signing during an update.
    if [[ -z "$identity" ]]; then
        identity="$(/usr/bin/security find-identity -v -p codesigning |
            awk '/^[[:space:]]*[0-9]+\) [[:xdigit:]]+ "Apple Development:/ {print $2}' |
            sort -u)"
        if [[ ! "$identity" =~ ^[[:xdigit:]]{40}$ ]]; then
            echo "Set CODESIGN_IDENTITY to the signing certificate for StudyOverlay." >&2
            exit 1
        fi
    fi
    if [[ "$identity" == "-" ]]; then
        echo "Updates require a signing certificate. Omit --update for an ad hoc build." >&2
        exit 1
    fi
fi
swift build -c release
bin="$(swift build -c release --show-bin-path)/StudyOverlay"
mkdir -p "$(dirname "$out")"
# File providers can attach FinderInfo to a package while it is being signed.
# Assemble it in the local temporary directory, outside synced Documents.
stage="$(mktemp -d "${TMPDIR:-/tmp}/study-build.XXXXXX")"
delivery=""
cleanup() {
    rm -rf "$stage"
    if [[ -n "$delivery" ]]; then
        if [[ -d "$delivery/previous.app" ]]; then
            echo "Original app retained in $delivery/previous.app" >&2
        else
            rm -rf "$delivery"
        fi
    fi
}
trap cleanup EXIT
app="$stage/StudyOverlay.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin" "$app/Contents/MacOS/StudyOverlay"
# Strip the staged executable only. SwiftPM's release build still contains
# local paths in its linker map. Keep the original and its dSYM for debugging.
if codesign -d "$app/Contents/MacOS/StudyOverlay" 2>/dev/null; then
    codesign --remove-signature "$app/Contents/MacOS/StudyOverlay"
fi
/usr/bin/strip -S -x "$app/Contents/MacOS/StudyOverlay"
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
install -m 644 Resources/StudyOverlay.icns mock.html "$app/Contents/Resources/"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign "${identity:--}" --timestamp=none "$app"
codesign --verify --strict --verbose=2 "$app"
# Compare the designated requirements both ways as described in TN3127.
requirement() {
    codesign -d -r- "$1" 2>&1 | sed -En 's/^(# )?designated => //p'
}
check_previous() {
    local old="$1" old_req new_req
    # Verify the installed copy strictly. Synced build folders may carry
    # additional Finder metadata even when the sealed content is unchanged.
    if [[ "$old" -ef "$installed" ]]; then
        codesign --verify --strict "$old"
    else
        codesign --verify "$old"
    fi
    # Read the full stream. Early exit from grep -q gives codesign SIGPIPE under pipefail.
    if codesign -dv "$old" 2>&1 | grep '^Signature=adhoc$' >/dev/null; then
        if (( update )); then
            echo "Switching from ad hoc signing. macOS may ask once more for access." >&2
        fi
        return 0
    fi
    old_req="$(requirement "$old")"
    new_req="$(requirement "$app")"
    if [[ -z "$old_req" || -z "$new_req" ]] ||
        ! codesign --verify -R="$old_req" "$app" ||
        ! codesign --verify -R="$new_req" "$old"; then
        echo "Signing identity differs from $old. Check CODESIGN_IDENTITY." >&2
        exit 1
    fi
}
if (( update )) && [[ -d "$installed" && ! "$installed" -ef "$out" ]]; then
    check_previous "$installed"
fi
if [[ -e "$out" ]]; then
    test -f "$out/Contents/Info.plist" && [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$out/Contents/Info.plist")" == local.sandric.StudyOverlay ]] || {
        echo "Destination is occupied by a different app" >&2
        exit 1
    }
    check_previous "$out"
fi
# Move across volumes before touching the destination. Keep the backup beside it.
delivery="$(mktemp -d "$(dirname "$out")/.study-delivery.XXXXXX")"
mv "$app" "$delivery/new.app"
if [[ "$(dirname "$out")" -ef /Applications ]]; then
    codesign --verify --strict "$delivery/new.app"
else
    codesign --verify "$delivery/new.app"
fi
if [[ -e "$out" ]]; then mv "$out" "$delivery/previous.app"; fi
if ! mv "$delivery/new.app" "$out"; then
    if [[ -d "$delivery/previous.app" ]]; then mv "$delivery/previous.app" "$out"; fi
    exit 1
fi
if [[ -d "$delivery/previous.app" ]]; then rm -rf "$delivery/previous.app"; fi
echo "$out"
