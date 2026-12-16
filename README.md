# Emulator Myanmar Font Switcher

Switch Myanmar system fonts between Unicode (Noto Sans Myanmar) and Zawgyi-One
on a root-capable Android emulator. Useful for mobile developers and QA engineers
testing legacy Zawgyi compatibility.

**Experimental (v0.1.0).** Use a disposable test AVD, not a production device.
The tool changes system files and may enable overlayfs or disable verified boot
through ADB remount. Restoring fonts does not restore verified boot settings.

## Requirements

- Android SDK Platform-Tools (`adb`) and Android Emulator.
- **macOS/Linux:** Bash 3.2 or newer, `curl`, `file`, `cmp`, `cksum`, `awk`, `grep`, `mktemp`, and either `sha256sum` (Linux) or `shasum` (macOS).
- **Windows:** Command Prompt or PowerShell with Windows PowerShell 5.1. No Git Bash, WSL, Python, or separate PowerShell script is required.
- An AOSP or other root-capable emulator image containing NotoSansMyanmar TTF or OTF fonts in `/system/fonts`.
- Internet access for the first Zawgyi font download.

| Platform | Status |
|---|---|
| macOS (Apple Silicon) | ADB font discovery, backup and first replacement observed; full switching also tested with mock ADB |
| macOS (Intel), Linux | Expected; mock CI configured for macOS and Linux |
| Windows (WSL / Git Bash) | Experimental, not tested; ADB connection and Unix utilities need configuration |
| Windows CMD / PowerShell | Native standalone `.bat` script; experimental, not yet tested on a live Windows emulator |

Google Play Store production system images do not support `adb root`. Physical
devices are blocked intentionally.

## Setup

1. Create a root-capable AVD in Android Studio Device Manager. Prefer an AOSP
   system image without the Play Store.
2. Make the Android SDK emulator and platform-tools directories available in PATH.
3. List AVDs and launch the desired one with a writable system:

   ```bash
   emulator -list-avds
   emulator -avd YOUR_AVD_NAME -writable-system
   ```

   For a clean test session, add `-no-snapshot` to the launch command.

4. From the repository directory, choose your platform.

### macOS / Linux

```bash
bash emu-myanmar-font-switcher.sh status
bash emu-myanmar-font-switcher.sh zawgyi
bash emu-myanmar-font-switcher.sh unicode
```

If more than one emulator is running:

```bash
adb devices
bash emu-myanmar-font-switcher.sh --device emulator-5554 zawgyi
bash emu-myanmar-font-switcher.sh --device emulator-5554 unicode
```

`ANDROID_SERIAL` is also supported. Run `bash emu-myanmar-font-switcher.sh --help`
for usage.

### Windows (Command Prompt)

Download or clone the repository and open Command Prompt in its directory.
The batch file contains its own PowerShell payload and automatically locates
`adb.exe` in PATH, `ANDROID_HOME`, `ANDROID_SDK_ROOT`, or the default Android SDK directory.

```bat
emu-myanmar-font-switcher.bat status
emu-myanmar-font-switcher.bat zawgyi
emu-myanmar-font-switcher.bat unicode
```

For multiple emulators:

```bat
adb devices -l
emu-myanmar-font-switcher.bat --device emulator-5554 zawgyi
emu-myanmar-font-switcher.bat --device emulator-5554 unicode
```

In PowerShell, prefix the batch filename with `./` (or `.\`). Both scripts also
accept `zg` and `uni` as aliases, support `ANDROID_SERIAL`, and default to `status`
when no mode is supplied. On Windows, run `emu-myanmar-font-switcher.bat --help`
for usage.

Start with an unmodified Unicode AVD on either platform; no manual font download
is needed. Keep the generated backups to restore Unicode later.

## How it works

- Detects NotoSansMyanmar and NotoSansMyanmarUI TTF/OTF files dynamically.
- Downloads Zawgyi-One from an upstream source and checks its SHA-256 hash.
- Preserves original Unicode fonts per AVD name and build fingerprint key.
- Validates backups, checks checksum sidecars and snapshots the current fonts
  before switching.
- Requests root and remounts the system; handles remount requests that require a reboot.
- Installs each font and verifies the installed bytes. Attempts rollback if an
  installation fails before the final reboot while ADB remains available.
- Reboots the emulator and reports each detected font as ZAWGYI, UNICODE or
  ORIGINAL / UNVERIFIED.

Backups and the downloaded font are stored in:

- macOS/Linux: `~/.cache/myanmar-font-switcher/`
- Windows: `%LOCALAPPDATA%\MyanmarFontSwitcher\`

Keep this folder until all affected emulators are restored. The two scripts use
different build keys and cache locations, so do not assume backups are interchangeable
between hosts. A fresh computer cannot restore a modified emulator without the
original backups. Backup checksums added to older backups cannot independently
prove they originally came from an unmodified system.

## Limitations and recovery

- This changes font files, not the Android language, input encoding, API content,
  or text conversion. Apps with bundled fonts (including Flutter apps using
  custom font assets) may not show Zawgyi. Other font families such as Noto Serif
  Myanmar are not modified.
- Zawgyi is a legacy encoding; Unicode text may render incorrectly in this mode.
- Results depend on the Android image and its font configuration. Replacing
  a variable OTF with a TTF may affect font weights or rendering; test visually.
- The remount overlay may be reset when an emulator is restarted, wiped or upgraded.
- If installation or a reboot is interrupted or rollback fails, reconnect ADB and
  run `unicode` on the same AVD/build. If that is impossible, recover the disposable
  AVD from a clean image.

## Tests

```bash
bash -n emu-myanmar-font-switcher.sh
bash tests/test_font_switcher.sh
```

Automated tests use simulated ADB and synthetic fixtures; they do not require a
live emulator, root or network access. Real-device rendering is not covered.
The current mock tests cover the Bash script only; the Windows implementation
still needs native Windows and emulator testing.

## Font source and license

Both scripts retrieve [Zawgyi-One from the Wait Zar repository](https://github.com/yathit/waitzar/blob/master/release_1.5/Zawgyi-One.ttf).
The expected SHA-256 is
`cf66387d0fb333a0e15fa33a4573c6b8ebefefb02aec4dbc014781b44766ceca`.
No third-party font binaries are included in this repository. The upstream
font's redistribution/license terms have not been independently verified;
confirm they permit your intended use before publishing, bundling or redistributing
the font. The checksum detects bytes that differ from the known download, not
whether that upstream content is trustworthy or legally redistributable.

The scripts and repository's original code are offered under the MIT License
(see LICENSE); that license does not apply to third-party fonts.
