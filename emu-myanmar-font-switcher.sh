
#!/usr/bin/env bash

set -euo pipefail

MODE=status
MODE_SET=0
DEVICE="${ANDROID_SERIAL:-}"

usage() {
    cat <<'EOF'
Usage: emu-myanmar-font-switcher.sh [--device SERIAL] [status|zawgyi|unicode]
       emu-myanmar-font-switcher.sh --help

  status   Show the installed font state (default).
  zawgyi   Back up Unicode fonts and install Zawgyi-One.
  unicode  Restore the original Unicode fonts.
  --device Select a running emulator by ADB serial (e.g. emulator-5554).
EOF
}

CACHE_DIR="$HOME/.cache/myanmar-font-switcher"
ZAWGYI_FONT="$CACHE_DIR/ZawgyiOne.ttf"
SYSTEM_FONT_DIR="/system/fonts"

FONT_URL="https://raw.githubusercontent.com/yathit/waitzar/master/release_1.5/Zawgyi-One.ttf"
# SHA-256 of the downloaded font payload, not of the URL.
ZAWGYI_SHA256="cf66387d0fb333a0e15fa33a4573c6b8ebefefb02aec4dbc014781b44766ceca"

fail() {
    echo "Error: $*" >&2
    exit 1
}

# Parse arguments in any order.
while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help) usage; exit 0 ;;
        --device|-s)
            [[ $# -ge 2 && -n "$2" ]] || fail "--device requires a serial."
            DEVICE="$2"; shift 2 ;;
        zawgyi|zg|unicode|uni|status)
            [[ "$MODE_SET" == 0 ]] || fail "Specify only one mode."
            MODE="$1"; MODE_SET=1; shift ;;
        *) usage >&2; fail "Unknown argument: $1" ;;
    esac
done

for cmd in adb curl file cmp cksum awk grep mktemp; do
    command -v "$cmd" >/dev/null 2>&1 || fail "$cmd is not installed."
done

if command -v sha256sum >/dev/null 2>&1; then
    sha256() { sha256sum "$1" | awk '{print $1}'; }
elif command -v shasum >/dev/null 2>&1; then
    sha256() { shasum -a 256 "$1" | awk '{print $1}'; }
else
    fail "Install sha256sum or shasum."
fi

# Detect connected emulator.
if [[ -n "$DEVICE" ]]; then
    SERIAL="$(command adb -s "$DEVICE" get-serialno 2>/dev/null)" \
        || fail "Cannot connect to $DEVICE."
else
    SERIAL="$(command adb get-serialno 2>/dev/null)" \
        || fail "Connect exactly one emulator or use --device SERIAL."
fi

[[ "$SERIAL" == emulator-* ]] \
    || fail "Target device must be an emulator."

# Pin all commands to the selected emulator
adb() {
    # ADB shell must not consume the font list from a surrounding read loop.
    command adb -s "$SERIAL" "$@" </dev/null
}

AVD_NAME="$(adb emu avd name | head -n 1 | tr -d '\r')"

FINGERPRINT="$(adb shell getprop ro.build.fingerprint \
    | tr -d '\r')"

[[ -n "$AVD_NAME" && "$AVD_NAME" != */* && "$AVD_NAME" != "." && "$AVD_NAME" != ".." ]] \
    || fail "Could not determine a safe AVD name."
[[ -n "$FINGERPRINT" ]] || fail "Could not read emulator build fingerprint."

BUILD_KEY="$(printf '%s' "$FINGERPRINT" | cksum | awk '{print $1}')"

BACKUP_DIR="$CACHE_DIR/backups/$AVD_NAME/$BUILD_KEY"

mkdir -p "$CACHE_DIR" "$BACKUP_DIR"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# Detect Myanmar system fonts
FONTS="$(adb shell ls "$SYSTEM_FONT_DIR" \
    | tr -d '\r' \
    | grep -Ei '^NotoSansMyanmar[A-Za-z0-9_.-]*\.(ttf|otf)$' || true)"

[[ -n "$FONTS" ]] \
    || fail "No NotoSansMyanmar TTF or OTF fonts found."

is_valid_font() {
    [[ -s "$1" ]] &&
        file -b "$1" | grep -Eqi 'TrueType|OpenType'
}

is_zawgyi() {
    [[ -s "$1" ]] && [[ "$(sha256 "$1")" == "$ZAWGYI_SHA256" ]]
}

download_zawgyi() {
    if is_valid_font "$ZAWGYI_FONT" && is_zawgyi "$ZAWGYI_FONT"; then
        echo "Using cached, verified Zawgyi font."
        return
    fi

    echo "Downloading Zawgyi-One..."
    curl --fail --location --retry 2 --connect-timeout 15 --max-time 60 \
        "$FONT_URL" -o "$TMP_DIR/ZawgyiOne.ttf" || fail "Font download failed."
    is_valid_font "$TMP_DIR/ZawgyiOne.ttf" || fail "Downloaded file is not a valid font."
    is_zawgyi "$TMP_DIR/ZawgyiOne.ttf" || fail "Zawgyi SHA-256 mismatch; refusing to install."
    mv "$TMP_DIR/ZawgyiOne.ttf" "$ZAWGYI_FONT"
    echo "Zawgyi font downloaded and checksum verified."
}

enable_root() {
    adb root || return 1
    adb wait-for-device || return 1
    [[ "$(adb shell id -u | tr -d '\r')" == "0" ]]
}

prepare_system() {
    local attempt output result
    echo "Enabling root access..."
    enable_root || fail "Emulator does not support adb root. Use an AOSP/root-capable image."

    for attempt in 1 2 3; do
        echo "Remounting system partition (attempt $attempt)..."
        result=0
        output="$(adb remount 2>&1)" || result=$?
        printf '%s\n' "$output"
        if printf '%s\n' "$output" | grep -Eqi 'reboot.*(device|take effect)|reboot required|please reboot'; then
            [[ "$attempt" -lt 3 ]] || fail "Remount still requires reboot."
            reboot_emulator
            enable_root || fail "Could not regain root after reboot."
            continue
        fi
        if [[ "$result" == 0 ]] && adb shell "touch $SYSTEM_FONT_DIR/.font_switch_test && rm $SYSTEM_FONT_DIR/.font_switch_test"; then
            return
        fi
        fail "System fonts directory not writable. Start emulator with -writable-system."
    done
}

# Verify current backups. Older versions have no checksum sidecar; establish
# one after checking format and ensuring it is not the known Zawgyi payload.
validate_backup() {
    local backup="$1" digest
    is_valid_font "$backup" || return 1
    if is_zawgyi "$backup"; then return 1; fi
    digest="$(sha256 "$backup")" || return 1
    if [[ -f "$backup.sha256" ]]; then
        [[ "$(cat "$backup.sha256")" == "$digest" ]] || return 1
    else
        printf '%s\n' "$digest" > "$backup.sha256" || return 1
    fi
}

backup_fonts() {
    echo "Backing up original Unicode fonts..."

    while IFS= read -r font; do
        if [[ -f "$BACKUP_DIR/$font" ]]; then
            validate_backup "$BACKUP_DIR/$font" || fail "Invalid or corrupt backup: $font"
            echo "Backup already exists: $font"
            continue
        fi

        adb pull \
            "$SYSTEM_FONT_DIR/$font" \
            "$TMP_DIR/$font"

        is_valid_font "$TMP_DIR/$font" \
            || fail "Invalid original font: $font"

        if is_zawgyi "$TMP_DIR/$font"; then
            fail "$font is already Zawgyi. Original backup unavailable."
        fi

        mv "$TMP_DIR/$font" "$BACKUP_DIR/$font"
        validate_backup "$BACKUP_DIR/$font" || fail "Could not verify backup: $font"

        echo "Backed up: $font"

    done <<< "$FONTS"
}

install_font() {
    local source="$1"
    local font="$2"
    local destination="$SYSTEM_FONT_DIR/$font"

    adb push "$source" "$destination" || return 1

    adb shell chmod 644 "$destination" || return 1
    adb shell restorecon "$destination" || return 1

    # Verify actual installed file
    adb pull "$destination" "$TMP_DIR/verify.ttf" >/dev/null || return 1

    cmp -s "$source" "$TMP_DIR/verify.ttf" \
        || { echo "Font verification failed: $font" >&2; return 1; }

    echo "Verified: $font"
}

reboot_emulator() {
    echo "Rebooting emulator..."

    adb reboot
    adb wait-for-device

    for ((i=0; i<120; i++)); do
        if [[ "$(adb shell getprop sys.boot_completed \
            2>/dev/null | tr -d '\r')" == "1" ]]; then

            echo "Emulator is ready."
            return
        fi

        sleep 2
    done

    fail "Emulator boot timed out."
}

# Snapshot the current state before changing anything, so failures can be
# rolled back even if the starting state is mixed Unicode/Zawgyi.
install_transaction() {
    local mode="$1" font source rollback_failed=0
    mkdir -p "$TMP_DIR/before"
    while IFS= read -r font; do
        adb pull "$SYSTEM_FONT_DIR/$font" "$TMP_DIR/before/$font" >/dev/null \
            || fail "Could not snapshot $font; no changes made."
        is_valid_font "$TMP_DIR/before/$font" || fail "Invalid current font: $font"
    done <<< "$FONTS"

    while IFS= read -r font; do
        if [[ "$mode" == zawgyi ]]; then source="$ZAWGYI_FONT"; else source="$BACKUP_DIR/$font"; fi
        if ! install_font "$source" "$font"; then
            echo "Installation failed; restoring previous font state..." >&2
            while IFS= read -r font; do
                install_font "$TMP_DIR/before/$font" "$font" || rollback_failed=1
            done <<< "$FONTS"
            if [[ "$rollback_failed" != 0 ]]; then
                fail "Rollback incomplete. Reconnect the emulator and run unicode to restore originals."
            fi
            reboot_emulator
            fail "Switch failed; the previous font state was restored."
        fi
    done <<< "$FONTS"
}

switch_to_zawgyi() {
    download_zawgyi
    prepare_system
    backup_fonts
    echo "Switching to Zawgyi..."
    install_transaction zawgyi
    reboot_emulator
    show_status
}

switch_to_unicode() {
    echo "Checking Unicode backups..."
    while IFS= read -r font; do
        validate_backup "$BACKUP_DIR/$font" \
            || fail "Missing or invalid Unicode backup: $font"
    done <<< "$FONTS"
    prepare_system
    echo "Switching to Unicode..."
    install_transaction unicode
    reboot_emulator
    show_status
}

show_status() {
    echo ""
    echo "=============================="
    echo " Emulator: $AVD_NAME"
    echo "=============================="

    while IFS= read -r font; do
        adb pull \
            "$SYSTEM_FONT_DIR/$font" \
            "$TMP_DIR/current.ttf" >/dev/null

        if is_zawgyi "$TMP_DIR/current.ttf"; then

            echo "$font: ZAWGYI"

        elif [[ -f "$BACKUP_DIR/$font" ]] &&
            cmp -s "$TMP_DIR/current.ttf" "$BACKUP_DIR/$font"; then

            echo "$font: UNICODE"

        else
            echo "$font: ORIGINAL / UNVERIFIED"
        fi

    done <<< "$FONTS"

    echo "=============================="
}

case "$MODE" in
    zawgyi|zg)
        switch_to_zawgyi
        ;;
    unicode|uni)
        switch_to_unicode
        ;;
    status)
        show_status
        ;;
esac
