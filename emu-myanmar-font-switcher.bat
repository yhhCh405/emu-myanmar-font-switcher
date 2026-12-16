@echo off
setlocal DisableDelayedExpansion
set "MFS_SELF=%~f0"
set "MFS_ARG1=%~1"
set "MFS_ARG2=%~2"
set "MFS_ARG3=%~3"
set "MFS_ARG4=%~4"
powershell.exe -NoProfile -Command "$ErrorActionPreference='Stop'; try { $s=Get-Content -Raw -LiteralPath $env:MFS_SELF; & ([scriptblock]::Create(($s -split '(?m)^# POWERSHELL_PAYLOAD\r?$',2)[1])) } catch { Write-Host ('Error: '+$_.Exception.Message) -ForegroundColor Red; exit 1 }"
exit /b %errorlevel%
# POWERSHELL_PAYLOAD

# Windows PowerShell 5.1; no separate .ps1 file required.
$mode = 'status'
$modeSet = $false
$device = $env:ANDROID_SERIAL
$arguments = @($env:MFS_ARG1,$env:MFS_ARG2,$env:MFS_ARG3) | Where-Object { $_ }
$arguments = @($arguments)
if ($env:MFS_ARG4) { throw 'Too many arguments. Use --help.' }
for ($i=0; $i -lt $arguments.Count; $i++) {
    switch ($arguments[$i]) {
        { $_ -in @('--help','-h') } {
            Write-Host 'Usage: emu-myanmar-font-switcher.bat [--device SERIAL] [status|zawgyi|unicode]'
            Write-Host 'Aliases: zg, uni. Default: status.'
            exit 0
        }
        { $_ -in @('--device','-s') } {
            $i++
            if ($i -ge $arguments.Count) { throw '--device requires a serial.' }
            $device = $arguments[$i]
        }
        { $_ -in @('status','zg','zawgyi','uni','unicode') } {
            if ($modeSet) { throw 'Specify only one mode.' }
            $mode = $_
            $modeSet = $true
        }
        default { throw "Unknown argument: $_" }
    }
}

$adb = (Get-Command adb.exe -ErrorAction SilentlyContinue).Source
if (!$adb) {
    foreach ($sdk in @($env:ANDROID_HOME,$env:ANDROID_SDK_ROOT,"$env:LOCALAPPDATA\Android\Sdk")) {
        if ($sdk -and (Test-Path "$sdk\platform-tools\adb.exe")) {
            $adb = "$sdk\platform-tools\adb.exe"
            break
        }
    }
}
if (!$adb) { throw 'adb.exe not found. Install Android SDK Platform-Tools.' }
if ($device) {
    $serial = (& $adb -s $device get-serialno | Out-String).Trim()
} else {
    $serial = (& $adb get-serialno | Out-String).Trim()
}
if ($LASTEXITCODE -ne 0 -or $serial -notmatch '^emulator-\d+$') {
    throw 'Connect one root-capable emulator or use --device SERIAL. Physical devices are blocked.'
}
function A {
    & $adb -s $serial @args
    if ($LASTEXITCODE -ne 0) { throw "adb failed: $args" }
}

$avd = (A emu avd name | Select-Object -First 1).Trim()
if ($avd -notmatch '^[\w.-]+$' -or $avd -in @('.','..')) { throw 'Invalid AVD name.' }
$fp = (A shell getprop ro.build.fingerprint | Out-String).Trim()
if (!$fp) { throw 'Could not read emulator build fingerprint.' }
$sha = [Security.Cryptography.SHA256]::Create()
try {
    $key = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($fp))).Replace('-','')
} finally { $sha.Dispose() }
$cache = Join-Path $env:LOCALAPPDATA 'MyanmarFontSwitcher'
$backup = Join-Path $cache "backups\$avd\$key"
$zg = Join-Path $cache 'ZawgyiOne.ttf'
$expected = 'cf66387d0fb333a0e15fa33a4573c6b8ebefefb02aec4dbc014781b44766ceca'
$url = 'https://raw.githubusercontent.com/yathit/waitzar/master/release_1.5/Zawgyi-One.ttf'
$tmp = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString())
New-Item -ItemType Directory -Force -Path $backup,$tmp | Out-Null

function Hash($p) { (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash }
function Valid($p) {
    if (!(Test-Path -LiteralPath $p -PathType Leaf)) { return $false }
    $b = [IO.File]::ReadAllBytes($p)
    if ($b.Length -lt 12) { return $false }
    $signature = [BitConverter]::ToString($b,0,4)
    return ($signature -in @('00-01-00-00','4F-54-54-4F','74-72-75-65'))
}
function IsZawgyi($p) {
    return ((Test-Path -LiteralPath $p -PathType Leaf) -and ((Hash $p) -eq $expected))
}
function Same($a,$b) {
    return ((Test-Path -LiteralPath $a -PathType Leaf) -and (Test-Path -LiteralPath $b -PathType Leaf) -and ((Hash $a) -eq (Hash $b)))
}
function ValidateBackup($p) {
    if (!(Valid $p) -or (IsZawgyi $p)) { throw "Missing or invalid Unicode backup: $p" }
    $digest = Hash $p
    if (Test-Path -LiteralPath "$p.sha256") {
        if ((Get-Content -Raw -LiteralPath "$p.sha256").Trim() -ne $digest) { throw "Backup checksum mismatch: $p" }
    } else {
        Set-Content -LiteralPath "$p.sha256" -Value $digest -Encoding ASCII
    }
}
function DownloadFont {
    if ((Valid $zg) -and (IsZawgyi $zg)) {
        Write-Host 'Using cached, verified Zawgyi font.'
        return
    }
    Write-Host 'Downloading Zawgyi-One...'
    $p = Join-Path $tmp 'download.ttf'
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $p -TimeoutSec 60
    if (!(Valid $p) -or !(IsZawgyi $p)) { throw 'Invalid font or SHA-256 mismatch. Refusing to install.' }
    Move-Item -Force -LiteralPath $p -Destination $zg
}
function RebootEmulator {
    Write-Host 'Rebooting emulator...'
    A reboot
    A wait-for-device
    for ($i=0; $i -lt 120; $i++) {
        $boot = (& $adb -s $serial shell getprop sys.boot_completed 2>$null | Out-String).Trim()
        if ($boot -eq '1') { Write-Host 'Emulator is ready.'; return }
        Start-Sleep -Seconds 2
    }
    throw 'Emulator boot timed out.'
}
function EnableRoot {
    A root
    A wait-for-device
    if ((A shell id -u | Out-String).Trim() -ne '0') { throw 'Root-capable AOSP emulator required (not Google Play image).' }
}
function Prepare {
    EnableRoot
    for ($i=1; $i -le 3; $i++) {
        Write-Host "Remounting system partition (attempt $i)..."
        # Native stderr can be wrapped as PowerShell errors; capture both streams.
        $oldPreference = $ErrorActionPreference
        try {
            $ErrorActionPreference = 'Continue'
            $output = (& $adb -s $serial remount 2>&1 | Out-String)
            $result = $LASTEXITCODE
        } finally { $ErrorActionPreference = $oldPreference }
        Write-Host $output
        if ($output -match 'reboot.*(device|take effect)|reboot required|please reboot') {
            if ($i -eq 3) { throw 'Remount still requires reboot.' }
            RebootEmulator
            EnableRoot
            continue
        }
        if ($result -ne 0) { throw 'Remount failed. Start the emulator with -writable-system.' }
        A shell 'touch /system/fonts/.font_switch_test && rm /system/fonts/.font_switch_test'
        return
    }
}
function InstallFont($source,$f) {
    $dest = "/system/fonts/$f"
    A push $source $dest
    A shell chmod 644 $dest
    A shell restorecon $dest
    $p = Join-Path $tmp 'verify.ttf'
    A pull $dest $p | Out-Null
    if (!(Same $source $p)) { throw "Font verification failed: $f" }
    Write-Host "Verified: $f"
}
function ShowStatus {
    Write-Host "Emulator: $avd"
    foreach ($f in $fonts) {
        $p = Join-Path $tmp 'current.ttf'
        A pull "/system/fonts/$f" $p | Out-Null
        $state = 'ORIGINAL / UNVERIFIED'
        if (IsZawgyi $p) { $state = 'ZAWGYI' }
        elseif (Same $p (Join-Path $backup $f)) { $state = 'UNICODE' }
        Write-Host "$($f): $state"
    }
}

try {
    $fonts = @(A shell ls /system/fonts | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^NotoSansMyanmar[A-Za-z0-9_.-]*\.(ttf|otf)$' })
    if (!$fonts.Count) { throw 'No NotoSansMyanmar TTF or OTF fonts found.' }
    if ($mode -eq 'status') { ShowStatus; exit 0 }
    $toZg = $mode -in @('zg','zawgyi')
    if ($toZg) { DownloadFont } else {
        foreach ($f in $fonts) { ValidateBackup (Join-Path $backup $f) }
    }
    Prepare
    if ($toZg) {
        foreach ($f in $fonts) {
            $b = Join-Path $backup $f
            if (!(Test-Path -LiteralPath $b)) {
                $p = Join-Path $tmp $f
                A pull "/system/fonts/$f" $p | Out-Null
                if (!(Valid $p) -or (IsZawgyi $p)) { throw "Original Unicode font unavailable: $f" }
                Move-Item -LiteralPath $p -Destination $b
            }
            ValidateBackup $b
        }
    }

    $before = Join-Path $tmp 'before'
    New-Item -ItemType Directory -Path $before | Out-Null
    foreach ($f in $fonts) {
        $p = Join-Path $before $f
        A pull "/system/fonts/$f" $p | Out-Null
        if (!(Valid $p)) { throw "Invalid current font: $f" }
    }

    try {
        foreach ($f in $fonts) {
            $source = Join-Path $backup $f
            if ($toZg) { $source = $zg }
            InstallFont $source $f
        }
    } catch {
        Write-Warning "Installation failed: $($_.Exception.Message). Rolling back."
        $failed = $false
        foreach ($f in $fonts) {
            try { InstallFont (Join-Path $before $f) $f }
            catch { $failed = $true; Write-Warning $_.Exception.Message }
        }
        if ($failed) { throw 'Rollback incomplete. Reconnect ADB and run unicode.' }
        RebootEmulator
        throw 'Switch failed; previous font state restored.'
    }
    RebootEmulator
    ShowStatus
} finally {
    Remove-Item -Recurse -Force -LiteralPath $tmp -ErrorAction SilentlyContinue
}
