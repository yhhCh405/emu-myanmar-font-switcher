#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
export HOME="$T/home" MOCK_DIR="$T/device"
unset ANDROID_SERIAL
mkdir -p "$HOME" "$MOCK_DIR" "$T/original" "$T/bin"
export PATH="$T/bin:$PATH"

# Use synthetic font fixtures and a test-only checksum. No emulator or third-party
# font is downloaded by CI. The production script is not modified.
printf 'test-zawgyi-fixture\n' > "$T/zawgyi"
export FIXTURE="$T/zawgyi"
if command -v sha256sum >/dev/null; then
    digest="$(sha256sum "$FIXTURE" | awk '{print $1}')"
else
    digest="$(shasum -a 256 "$FIXTURE" | awk '{print $1}')"
fi
sed "s/^ZAWGYI_SHA256=.*/ZAWGYI_SHA256=\"$digest\"/" "$ROOT/emu-myanmar-font-switcher.sh" > "$T/switch.sh"
for font in NotoSansMyanmar-Regular.ttf NotoSansMyanmar-Bold.otf NotoSansMyanmarUI-Regular.otf; do
    printf 'original-%s\n' "$font" > "$T/original/$font"
    cp "$T/original/$font" "$MOCK_DIR/$font"
done
printf 'unrelated\n' > "$MOCK_DIR/NotoSansThai-Regular.ttf"

cat > "$T/bin/file" <<'MOCK'
#!/usr/bin/env bash
[[ -s "$2" ]] || exit 1
case "$2" in *.otf) echo 'OpenType font data';; *) echo 'TrueType font data';; esac
MOCK
cat > "$T/bin/curl" <<'MOCK'
#!/usr/bin/env bash
while [[ $# -gt 0 ]]; do
    if [[ "$1" == -o ]]; then
        if [[ "${BAD_DOWNLOAD:-0}" == 1 ]]; then printf 'bad payload' > "$2"; else cp "$FIXTURE" "$2"; fi
        exit
    fi
    shift
done
exit 1
MOCK
cat > "$T/bin/adb" <<'MOCK'
#!/usr/bin/env bash
set -eu
serial=emulator-5554
if [[ "$1" == -s ]]; then serial="$2"; shift 2; fi
case "$1" in
    get-serialno) echo "$serial";;
    emu) echo mock-avd;;
    root|wait-for-device|reboot) :;;
    remount)
        if [[ ! -e "$MOCK_DIR/.remounted" ]]; then
            touch "$MOCK_DIR/.remounted"
            echo 'Now reboot your device for settings to take effect'
        else
            echo 'Remount succeeded'
        fi;;
    shell)
        cat >/dev/null # simulate adb shell consuming caller stdin
        case "$2" in
            getprop) if [[ "$3" == sys.boot_completed ]]; then echo 1; else echo mock-build; fi;;
            ls) ls "$MOCK_DIR";;
            id) echo 0;;
            *) :;;
        esac;;
    pull) cp "$MOCK_DIR/${2##*/}" "$3";;
    push)
        if [[ "${FAIL_PUSH:-0}" == 1 && "${3##*/}" == NotoSansMyanmar-Regular.ttf && ! -e "$MOCK_DIR/.failed" ]]; then
            touch "$MOCK_DIR/.failed"
            exit 1
        fi
        cp "$2" "$MOCK_DIR/${3##*/}";;
    *) exit 1;;
esac
MOCK
chmod +x "$T/bin/"*

run() { bash "$T/switch.sh" "$@"; }
check_originals() {
    for font in "$T/original/"*; do
        cmp "$font" "$MOCK_DIR/${font##*/}"
    done
}
check_zawgyi() {
    for font in "$T/original/"*; do
        cmp "$FIXTURE" "$MOCK_DIR/${font##*/}"
    done
}

run --help | grep -q 'Usage:'
if run --device physical-phone status > "$T/physical.log" 2>&1; then exit 1; fi
grep -q 'Target device must be an emulator' "$T/physical.log"
if BAD_DOWNLOAD=1 run zawgyi > "$T/bad.log" 2>&1; then exit 1; fi
grep -q 'SHA-256 mismatch' "$T/bad.log"
check_originals

run --device emulator-5554 zawgyi > "$T/zawgyi.log"
check_zawgyi
grep -q 'attempt 2' "$T/zawgyi.log"
[[ "$(grep -c ': ZAWGYI$' "$T/zawgyi.log")" == 3 ]]
run unicode > "$T/unicode.log"
check_originals
[[ "$(grep -c ': UNICODE$' "$T/unicode.log")" == 3 ]]

if FAIL_PUSH=1 run zawgyi > "$T/rollback.log" 2>&1; then exit 1; fi
grep -q 'previous font state was restored' "$T/rollback.log"
check_originals

backup="$(find "$HOME/.cache" -name NotoSansMyanmar-Regular.ttf | head -n 1)"
printf 'corruption' >> "$backup"
if run zawgyi > "$T/backup.log" 2>&1; then exit 1; fi
grep -q 'Invalid or corrupt backup' "$T/backup.log"
check_originals
[[ "$(cat "$MOCK_DIR/NotoSansThai-Regular.ttf")" == unrelated ]]
echo 'PASS: help, emulator guard, download checksum, mixed formats, remount reboot, switching, restore, rollback, backup integrity and unrelated fonts.'
