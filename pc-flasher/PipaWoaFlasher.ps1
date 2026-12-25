<#
.SYNOPSIS
  Pipa WOA Flasher — Windows 11 ARM64 deployer & flasher for Xiaomi Pad 6 (pipa).

.DESCRIPTION
  Provides both a WinForms GUI (default) and CLI modes (-Cli / -Mode) to:
    1. Detect Xiaomi Pad 6 (pipa) in Fastboot / Recovery / Mass Storage mode.
    2. Back up critical partitions (boot_a/b, persist, fsc, fsg, modem_a/b, dtbo_a/b, vendor_boot_a/b) with SHA-256 checksums.
    3. Download & SHA-256-verify the latest XiaomiPad6-Drivers-*-Desktop.7z release from SILENT-KERNEL404/windows_oem_xiaomi_pipa.
    4. Apply a Windows 11 ARM64 ESD/WIM image to WINPIPA (after strict USB 4K-sector disk checks).
    5. Run DriverUpdater.exe + DISM /ForceUnsigned + offline test-signing CA registry injection.
    6. Copy user-supplied device firmware blobs (touch, BT, audio, Wi-Fi BDF) into System32\drivers.
    7. Run bcdboot and configure testsigning on ESPPIPA.
    8. Safely test-boot (fastboot boot) or flash (requires typing FLASH) a UEFI image.

.NOTES
  Never formats persist, modem, fsc, fsg, or PC system disks. Run as Administrator.
#>
[CmdletBinding()]
param(
    [ValidateSet('Gui', 'Cli', 'Check', 'Backup', 'DownloadDrivers', 'ApplyImage', 'InstallDrivers', 'CopyFirmware', 'SetupBcd', 'BootUefi', 'FlashUefi')]
    [string]$Mode = 'Gui',
    [string]$WinDrive = '',
    [string]$EspDrive = '',
    [string]$ImagePath = '',
    [int]$ImageIndex = 0,
    [string]$DriversDir = '',
    [string]$FirmwareDir = '',
    [string]$UefiImg = '',
    [ValidateSet('a', 'b')]
    [string]$Slot = 'a',
    [string]$BackupDir = (Join-Path $PSScriptRoot 'backups')
)

$ErrorActionPreference = 'Stop'
$Script:DriversApiUrl = 'https://api.github.com/repos/SILENT-KERNEL404/windows_oem_xiaomi_pipa/releases/latest'
$Script:LogBox = $null
$Script:StatusLabel = $null

function Write-Log {
    param([string]$Message, [string]$Level = 'INFO')
    $stamp = (Get-Date).ToString('HH:mm:ss')
    $line = "[$stamp] [$Level] $Message"
    Write-Host $line
    if ($Script:LogBox) {
        $Script:LogBox.AppendText("$line`r`n")
        $Script:LogBox.ScrollToCaret()
        [System.Windows.Forms.Application]::DoEvents()
    }
}

function Find-Tool {
    param([string]$Name)
    $local = Join-Path $PSScriptRoot "tools\$Name"
    if (Test-Path -LiteralPath $local) { return $local }
    $pt = Join-Path 'C:\platform-tools' $Name
    if (Test-Path -LiteralPath $pt) { return $pt }
    $cmd = Get-Command $Name -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    if ($Name -eq '7z.exe') {
        foreach ($cand in @("$env:ProgramFiles\7-Zip\7z.exe", "${env:ProgramFiles(x86)}\7-Zip\7z.exe")) {
            if (Test-Path -LiteralPath $cand) { return $cand }
        }
    }
    return $null
}

function Assert-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p = New-Object Security.Principal.WindowsPrincipal($id)
    if (-not $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Administrator privileges are required. Right-click Start-PipaWoaFlasher.bat -> Run as administrator.'
    }
}

function Test-PipaAdb {
    $adb = Find-Tool 'adb.exe'
    if (-not $adb) { throw 'adb.exe not found. Install platform-tools (winget install Google.PlatformTools).' }
    $state = (& $adb get-state 2>&1) -join ' '
    if ($state -notmatch 'device|recovery') {
        throw "No ADB/recovery device detected (state: $state)"
    }
    $dev = ((& $adb shell 'getprop ro.product.device' 2>&1) -join '').Trim()
    if ($dev -ne 'pipa') {
        throw "Connected ADB device is '$dev', expected 'pipa'. Aborting for safety."
    }
    Write-Log "ADB connected: device=$dev (state=$state)"
    return $adb
}

function Test-PipaFastboot {
    $fb = Find-Tool 'fastboot.exe'
    if (-not $fb) { throw 'fastboot.exe not found. Install platform-tools (winget install Google.PlatformTools).' }
    $prodRaw = (& $fb getvar product 2>&1) -join "`n"
    if ($prodRaw -notmatch 'product:\s*(\S+)') {
        throw "No fastboot device detected.`n$prodRaw"
    }
    $prod = $Matches[1].Trim()
    if ($prod -ne 'pipa') {
        throw "Connected fastboot device is '$prod', expected 'pipa'. Aborting for safety."
    }
    $unlockRaw = (& $fb getvar unlocked 2>&1) -join "`n"
    $slotRaw = (& $fb getvar current-slot 2>&1) -join "`n"
    $unlocked = if ($unlockRaw -match 'unlocked:\s*(\S+)') { $Matches[1].Trim() } else { 'unknown' }
    $curSlot = if ($slotRaw -match 'current-slot:\s*(\S+)') { $Matches[1].Trim() } else { 'unknown' }
    Write-Log "Fastboot connected: product=$prod, unlocked=$unlocked, current-slot=$curSlot"
    if ($unlocked -ne 'yes') {
        Write-Log 'WARNING: Bootloader does not report unlocked=yes!' 'WARN'
    }
    return @{ Fastboot = $fb; Product = $prod; Unlocked = $unlocked; Slot = $curSlot }
}

function Resolve-TargetVolumes {
    param([string]$W = '', [string]$E = '')
    if (-not $W) {
        $volW = Get-Volume | Where-Object { $_.FileSystemLabel -eq 'WINPIPA' -and $_.DriveLetter } | Select-Object -First 1
        if ($volW) { $W = "$($volW.DriveLetter):" }
    }
    if (-not $E) {
        $volE = Get-Volume | Where-Object { $_.FileSystemLabel -eq 'ESPPIPA' -and $_.DriveLetter } | Select-Object -First 1
        if ($volE) { $E = "$($volE.DriveLetter):" }
    }
    if ($W -and $W -notmatch ':$') { $W = "${W}:" }
    if ($E -and $E -notmatch ':$') { $E = "${E}:" }
    return @{ Win = $W; Esp = $E }
}

function Assert-SafeUsbVolume {
    param([Parameter(Mandatory = $true)][string]$DriveLetter)
    $dl = $DriveLetter.TrimEnd(':', '\')
    $part = Get-Partition -DriveLetter $dl -ErrorAction Stop
    $disk = Get-Disk -Number $part.DiskNumber -ErrorAction Stop
    if ($disk.BusType -ne 'USB' -or $disk.LogicalSectorSize -ne 4096) {
        throw "SAFETY BLOCK: ${dl}: is on Disk $($disk.Number) (BusType=$($disk.BusType), SectorSize=$($disk.LogicalSectorSize)). Expected USB 4096-byte UFS mass storage disk!"
    }
    if ($dl -eq $env:SystemDrive.TrimEnd(':')) {
        throw "SAFETY BLOCK: Refusing to touch host OS drive ${dl}:!"
    }
    Write-Log "Verified safe target ${dl}: -> Disk $($disk.Number) ($($disk.FriendlyName), USB, 4096B sectors)"
}

function Invoke-CheckDevices {
    Write-Log '=== Checking connected devices & tools ==='
    foreach ($tool in @('adb.exe', 'fastboot.exe', '7z.exe', 'dism.exe', 'bcdboot.exe', 'bcdedit.exe')) {
        $path = Find-Tool $tool
        Write-Log ("  {0,-14}: {1}" -f $tool, $(if ($path) { $path } else { 'NOT FOUND' }))
    }
    try { $null = Test-PipaAdb } catch { Write-Log "  ADB: $_" 'WARN' }
    try { $null = Test-PipaFastboot } catch { Write-Log "  Fastboot: $_" 'WARN' }
    $vols = Resolve-TargetVolumes
    Write-Log "  WINPIPA: $(if ($vols.Win) { $vols.Win } else { 'not mounted' }) | ESPPIPA: $(if ($vols.Esp) { $vols.Esp } else { 'not mounted' })"
    $usbDisks = Get-Disk | Where-Object { $_.BusType -eq 'USB' -and $_.LogicalSectorSize -eq 4096 }
    foreach ($d in $usbDisks) {
        Write-Log ("  USB 4K Disk {0}: {1} ({2:N1} GiB)" -f $d.Number, $d.FriendlyName, ($d.Size / 1GB))
    }
}

function Invoke-BackupPartitions {
    param([string]$OutDir = $BackupDir)
    $adb = Test-PipaAdb
    $stamp = (Get-Date).ToString('yyyyMMdd_HHmmss')
    $dest = Join-Path $OutDir "pipa_backup_$stamp"
    New-Item -ItemType Directory -Path $dest -Force | Out-Null
    Write-Log "Backing up critical partitions to $dest ..."

    $targets = @('boot_a', 'boot_b', 'dtbo_a', 'dtbo_b', 'vendor_boot_a', 'vendor_boot_b', 'persist', 'fsc', 'fsg', 'modem_a', 'modem_b')
    $shaLines = @()
    foreach ($name in $targets) {
        $exists = ((& $adb shell "test -e /dev/block/by-name/$name && echo YES || echo NO" 2>&1) -join '').Trim()
        if ($exists -ne 'YES') {
            Write-Log "  Skipping $name (not found)" 'WARN'
            continue
        }
        $outFile = Join-Path $dest "$name.img"
        Write-Log "  Dumping $name -> $name.img ..."
        cmd /c "`"$adb`" exec-out `"dd if=/dev/block/by-name/$name bs=1048576 2>/dev/null`" > `"$outFile`""
        if (-not (Test-Path $outFile) -or (Get-Item $outFile).Length -eq 0) {
            throw "Failed dumping partition $name"
        }
        $hash = (Get-FileHash -LiteralPath $outFile -Algorithm SHA256).Hash.ToLowerInvariant()
        $shaLines += "$hash  $name.img"
        Write-Log ("  OK {0}.img ({1:N1} MiB) sha256={2}" -f $name, ((Get-Item $outFile).Length / 1MB), $hash.Substring(0, 12))
    }
    $shaLines | Set-Content (Join-Path $dest 'SHA256SUMS.txt') -Encoding ascii
    Write-Log "Backup complete: $dest"
}

function Invoke-DownloadDrivers {
    param([string]$TargetDir = (Join-Path $PSScriptRoot 'drivers'))
    $sevenZ = Find-Tool '7z.exe'
    if (-not $sevenZ) { throw '7z.exe not found. Install 7-Zip (winget install 7zip.7zip).' }
    New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null

    Write-Log "Fetching latest release info from $Script:DriversApiUrl ..."
    $rel = Invoke-RestMethod -Uri $Script:DriversApiUrl -Headers @{ 'User-Agent' = 'pipa-woa-flasher' }
    $packAsset = $rel.assets | Where-Object { $_.name -match '^XiaomiPad6-Drivers-.*-Desktop\.7z$' } | Select-Object -First 1
    $shaAsset = $rel.assets | Where-Object { $_.name -eq "$($packAsset.name).sha256" } | Select-Object -First 1
    if (-not $packAsset) { throw "Could not find XiaomiPad6-Drivers-*-Desktop.7z in release $($rel.tag_name)" }

    $archivePath = Join-Path $TargetDir $packAsset.name
    Write-Log "Downloading $($packAsset.name) ($($rel.tag_name)) ..."
    Invoke-WebRequest -Uri $packAsset.browser_download_url -OutFile $archivePath

    if ($shaAsset) {
        $shaText = (Invoke-WebRequest -Uri $shaAsset.browser_download_url -UseBasicParsing).Content.Trim()
        $expected = ($shaText -split '\s+')[0].ToLowerInvariant()
        $actual = (Get-FileHash -LiteralPath $archivePath -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($expected -ne $actual) {
            throw "SHA-256 mismatch on $($packAsset.name)! Expected=$expected Actual=$actual"
        }
        Write-Log "SHA-256 verified OK ($actual)"
    }

    $extractDir = Join-Path $TargetDir ([IO.Path]::GetFileNameWithoutExtension($packAsset.name))
    if (Test-Path $extractDir) { Remove-Item $extractDir -Recurse -Force }
    New-Item -ItemType Directory -Path $extractDir -Force | Out-Null
    Write-Log "Extracting to $extractDir ..."
    & $sevenZ x "-o$extractDir" -y $archivePath | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "7z extract failed (exit $LASTEXITCODE)" }
    Write-Log "Driver pack ready: $extractDir"
    return $extractDir
}

function Invoke-ApplyWindowsImage {
    param(
        [Parameter(Mandatory = $true)][string]$WimOrEsd,
        [Parameter(Mandatory = $true)][int]$Index,
        [Parameter(Mandatory = $true)][string]$TargetDrive
    )
    Assert-Admin
    if (-not (Test-Path -LiteralPath $WimOrEsd)) { throw "Image file not found: $WimOrEsd" }
    $vols = Resolve-TargetVolumes -W $TargetDrive
    if (-not $vols.Win) { throw 'WINPIPA drive letter not specified or not mounted.' }
    Assert-SafeUsbVolume -DriveLetter $vols.Win

    Write-Log "Applying index $Index from $WimOrEsd to $($vols.Win)\ ..."
    & dism.exe /English /Apply-Image "/ImageFile:$WimOrEsd" "/Index:$Index" "/ApplyDir:$($vols.Win)\"
    if ($LASTEXITCODE -ne 0) { throw "DISM Apply-Image failed (exit $LASTEXITCODE)" }

    Write-Log 'Configuring offline USB role switching & disabling BitLocker auto-encryption ...'
    & reg.exe unload HKLM\PIPA_SYS 2>$null | Out-Null
    & reg.exe load HKLM\PIPA_SYS "$($vols.Win)\Windows\System32\config\SYSTEM"
    if ($LASTEXITCODE -eq 0) {
        try {
            & reg.exe add HKLM\PIPA_SYS\ControlSet001\Control\USB /v OsDefaultRoleSwitchMode /t REG_DWORD /d 1 /f | Out-Null
            & reg.exe add HKLM\PIPA_SYS\ControlSet001\Control\BitLocker /v PreventDeviceEncryption /t REG_DWORD /d 1 /f | Out-Null
        } finally {
            [gc]::Collect(); Start-Sleep -Seconds 1
            & reg.exe unload HKLM\PIPA_SYS | Out-Null
        }
    }
    Write-Log 'Windows image applied successfully.'
}

function Invoke-InstallDrivers {
    param(
        [Parameter(Mandatory = $true)][string]$PackDir,
        [string]$TargetDrive = ''
    )
    Assert-Admin
    $vols = Resolve-TargetVolumes -W $TargetDrive
    if (-not $vols.Win) { throw 'WINPIPA drive letter not specified or not mounted.' }
    Assert-SafeUsbVolume -DriveLetter $vols.Win

    $xml = Join-Path $PackDir 'definitions\Desktop\ARM64\Internal\pipa.xml'
    if (-not (Test-Path -LiteralPath $xml)) {
        throw "Invalid driver pack folder (missing $xml)"
    }

    $cer = Join-Path $PackDir 'Cert\pipa_test_cert.cer'
    if (Test-Path -LiteralPath $cer) {
        Write-Log 'Trusting pipa test-signing certificate on host PC ...'
        & certutil.exe -addstore -f Root $cer | Out-Null
        & certutil.exe -addstore -f TrustedPublisher $cer | Out-Null
    }

    $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'ARM64' } else { 'AMD64' }
    $du = Join-Path $PackDir "tools\DriverUpdater\$arch\DriverUpdater.exe"
    if (-not (Test-Path -LiteralPath $du)) { $du = Join-Path $PackDir 'tools\DriverUpdater\AMD64\DriverUpdater.exe' }

    Write-Log "Running DriverUpdater ($arch) on $($vols.Win) ..."
    & $du -r $PackDir -d $xml -p $vols.Win
    if ($LASTEXITCODE -ne 0) {
        Write-Log "DriverUpdater exited with code $LASTEXITCODE; continuing with DISM fallback for custom OEM drivers." 'WARN'
    }

    $pipaOem = Join-Path $PackDir 'components\Devices\Pipa'
    Write-Log "Ensuring custom Pipa OEM drivers are added (/ForceUnsigned) ..."
    & dism.exe /English "/Image:$($vols.Win)\" /Add-Driver "/Driver:$pipaOem" /Recurse /ForceUnsigned

    $caReg = Join-Path $PackDir 'Cert\pipa_test_cert_ca.reg'
    if (Test-Path -LiteralPath $caReg) {
        Write-Log "Injecting test-signing CA into offline SOFTWARE hive on $($vols.Win) ..."
        & reg.exe unload HKLM\OFFSW 2>$null | Out-Null
        & reg.exe load HKLM\OFFSW "$($vols.Win)\Windows\System32\config\SOFTWARE"
        if ($LASTEXITCODE -eq 0) {
            try {
                & reg.exe import $caReg
            } finally {
                [gc]::Collect(); Start-Sleep -Seconds 1
                & reg.exe unload HKLM\OFFSW | Out-Null
            }
        }
    }
    Write-Log 'Driver installation complete.'
}

function Invoke-CopyFirmware {
    param(
        [Parameter(Mandatory = $true)][string]$FwDir,
        [string]$TargetDrive = ''
    )
    Assert-Admin
    if (-not (Test-Path -LiteralPath $FwDir)) { throw "Firmware folder not found: $FwDir" }
    $vols = Resolve-TargetVolumes -W $TargetDrive
    if (-not $vols.Win) { throw 'WINPIPA drive letter not specified or not mounted.' }
    Assert-SafeUsbVolume -DriveLetter $vols.Win

    $drvDst = "$($vols.Win)\Windows\System32\drivers"
    $count = 0
    foreach ($f in Get-ChildItem -LiteralPath $FwDir -File -Recurse) {
        $dst = if ($f.Name -match '^slpi\.' -or $f.FullName -match 'persist_sensors') {
            $sub = Join-Path $drvDst 'dby-sensors'
            New-Item -ItemType Directory -Path $sub -Force | Out-Null
            Join-Path $sub $f.Name
        } else {
            Join-Path $drvDst $f.Name
        }
        Copy-Item -LiteralPath $f.FullName -Destination $dst -Force
        Write-Log "Copied $($f.Name) -> $dst"
        $count++
    }
    Write-Log "Copied $count firmware file(s)."
}

function Invoke-SetupBcd {
    param([string]$W = '', [string]$E = '')
    Assert-Admin
    $vols = Resolve-TargetVolumes -W $W -E $E
    if (-not $vols.Win -or -not $vols.Esp) {
        throw 'Both WINPIPA and ESPPIPA drive letters must be mounted.'
    }
    Assert-SafeUsbVolume -DriveLetter $vols.Win
    Assert-SafeUsbVolume -DriveLetter $vols.Esp

    Write-Log "Running bcdboot $($vols.Win)\Windows /s $($vols.Esp) /f UEFI ..."
    & bcdboot.exe "$($vols.Win)\Windows" /s $vols.Esp /f UEFI
    if ($LASTEXITCODE -ne 0) { throw "bcdboot failed (exit $LASTEXITCODE)" }

    $bcd = "$($vols.Esp)\EFI\Microsoft\Boot\BCD"
    & bcdedit.exe /store $bcd /set '{default}' testsigning on | Out-Null
    & bcdedit.exe /store $bcd /set '{default}' nointegritychecks on | Out-Null
    & bcdedit.exe /store $bcd /set '{default}' recoveryenabled no | Out-Null
    & bcdedit.exe /store $bcd /set '{default}' bootstatuspolicy IgnoreAllFailures | Out-Null
    Write-Log 'BCD configured with testsigning=on, nointegritychecks=on, recoveryenabled=no.'
}

function Invoke-BootUefi {
    param([Parameter(Mandatory = $true)][string]$ImgPath)
    if (-not (Test-Path -LiteralPath $ImgPath)) { throw "UEFI image not found: $ImgPath" }
    $fbInfo = Test-PipaFastboot
    Write-Log "Temporarily booting $ImgPath via fastboot boot ..."
    & $fbInfo.Fastboot boot $ImgPath
    if ($LASTEXITCODE -ne 0) { throw "fastboot boot failed (exit $LASTEXITCODE)" }
    Write-Log 'fastboot boot sent.'
}

function Invoke-FlashUefi {
    param(
        [Parameter(Mandatory = $true)][string]$ImgPath,
        [ValidateSet('a', 'b')][string]$TargetSlot = 'a',
        [switch]$SkipPrompt
    )
    if (-not (Test-Path -LiteralPath $ImgPath)) { throw "UEFI image not found: $ImgPath" }
    $fbInfo = Test-PipaFastboot
    if ($fbInfo.Unlocked -ne 'yes') { throw 'Bootloader is not unlocked! Aborting flash.' }
    if (-not $SkipPrompt) {
        $ans = Read-Host "Type FLASH to permanently flash $ImgPath to boot_$TargetSlot"
        if ($ans -cne 'FLASH') { throw 'Flash cancelled by user.' }
    }
    Write-Log "Flashing $ImgPath -> boot_$TargetSlot ..."
    & $fbInfo.Fastboot flash "boot_$TargetSlot" $ImgPath
    if ($LASTEXITCODE -ne 0) { throw "fastboot flash failed (exit $LASTEXITCODE)" }
    Write-Log "Flashed boot_$TargetSlot successfully. Reboot when ready."
}

function Start-Gui {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()

    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'Pipa WOA Flasher — Xiaomi Pad 6 (pipa)'
    $form.Size = New-Object System.Drawing.Size(780, 620)
    $form.StartPosition = 'CenterScreen'
    $form.BackColor = [System.Drawing.Color]::FromArgb(24, 26, 32)
    $form.ForeColor = [System.Drawing.Color]::White
    $form.Font = New-Object System.Drawing.Font('Segoe UI', 9.5)

    $lblTitle = New-Object System.Windows.Forms.Label
    $lblTitle.Text = 'Xiaomi Pad 6 (pipa) — Windows 11 ARM64 WOA Flasher'
    $lblTitle.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 14)
    $lblTitle.Location = New-Object System.Drawing.Point(20, 14)
    $lblTitle.AutoSize = $true
    $form.Controls.Add($lblTitle)

    $Script:StatusLabel = New-Object System.Windows.Forms.Label
    $Script:StatusLabel.Text = 'Safety checks active: pipa-only + USB 4K sector guard enabled'
    $Script:StatusLabel.ForeColor = [System.Drawing.Color]::FromArgb(148, 197, 255)
    $Script:StatusLabel.Location = New-Object System.Drawing.Point(22, 44)
    $Script:StatusLabel.AutoSize = $true
    $form.Controls.Add($Script:StatusLabel)

    $makeBtn = {
        param([string]$Text, [int]$X, [int]$Y, [int]$W, [scriptblock]$OnClick)
        $b = New-Object System.Windows.Forms.Button
        $b.Text = $Text
        $b.Location = New-Object System.Drawing.Point($X, $Y)
        $b.Size = New-Object System.Drawing.Size($W, 38)
        $b.FlatStyle = 'Flat'
        $b.BackColor = [System.Drawing.Color]::FromArgb(42, 48, 62)
        $b.ForeColor = [System.Drawing.Color]::White
        $b.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(80, 95, 125)
        $b.Add_Click($OnClick)
        $form.Controls.Add($b)
        return $b
    }

    $lblWin = New-Object System.Windows.Forms.Label; $lblWin.Text = 'WINPIPA:'; $lblWin.Location = '22,82'; $lblWin.AutoSize = $true; $form.Controls.Add($lblWin)
    $txtWin = New-Object System.Windows.Forms.TextBox; $txtWin.Text = 'X:'; $txtWin.Location = '95,79'; $txtWin.Size = '60,26'; $form.Controls.Add($txtWin)

    $lblEsp = New-Object System.Windows.Forms.Label; $lblEsp.Text = 'ESPPIPA:'; $lblEsp.Location = '175,82'; $lblEsp.AutoSize = $true; $form.Controls.Add($lblEsp)
    $txtEsp = New-Object System.Windows.Forms.TextBox; $txtEsp.Text = 'Y:'; $txtEsp.Location = '245,79'; $txtEsp.Size = '60,26'; $form.Controls.Add($txtEsp)

    $lblSlot = New-Object System.Windows.Forms.Label; $lblSlot.Text = 'Boot Slot:'; $lblSlot.Location = '325,82'; $lblSlot.AutoSize = $true; $form.Controls.Add($lblSlot)
    $cmbSlot = New-Object System.Windows.Forms.ComboBox; $cmbSlot.Location = '400,79'; $cmbSlot.Size = '60,26'; $cmbSlot.DropDownStyle = 'DropDownList'
    [void]$cmbSlot.Items.AddRange(@('a', 'b')); $cmbSlot.SelectedIndex = 0; $form.Controls.Add($cmbSlot)

    & $makeBtn '1. Check Devices & Tools' 20 120 225 { try { Invoke-CheckDevices } catch { Write-Log $_ 'ERROR' } } | Out-Null
    & $makeBtn '2. Backup Partitions (ADB)' 260 120 225 { try { Invoke-BackupPartitions } catch { Write-Log $_ 'ERROR' } } | Out-Null
    & $makeBtn '3. Download Full Driver Pack' 500 120 245 {
        try {
            $script:LastPackDir = Invoke-DownloadDrivers
        } catch { Write-Log $_ 'ERROR' }
    } | Out-Null

    & $makeBtn '4. Apply Win11 ESD/WIM' 20 170 225 {
        try {
            $ofd = New-Object System.Windows.Forms.OpenFileDialog
            $ofd.Filter = 'Windows Images (*.esd;*.wim)|*.esd;*.wim|All Files (*.*)|*.*'
            if ($ofd.ShowDialog() -ne 'OK') { return }
            $info = & dism.exe /English /Get-WimInfo "/WimFile:$($ofd.FileName)"
            Write-Log ($info -join "`n")
            $idxStr = [Microsoft.VisualBasic.Interaction]::InputBox('Enter Windows 11 Pro image index (check log above):', 'Image Index', '6')
            if (-not $idxStr) { return }
            Invoke-ApplyWindowsImage -WimOrEsd $ofd.FileName -Index ([int]$idxStr) -TargetDrive $txtWin.Text
        } catch { Write-Log $_ 'ERROR' }
    } | Out-Null

    & $makeBtn '5. Install Driver Pack' 260 170 225 {
        try {
            $dir = $script:LastPackDir
            if (-not $dir -or -not (Test-Path $dir)) {
                $fbd = New-Object System.Windows.Forms.FolderBrowserDialog
                $fbd.Description = 'Select extracted XiaomiPad6-Drivers-*-Desktop folder'
                if ($fbd.ShowDialog() -ne 'OK') { return }
                $dir = $fbd.SelectedPath
            }
            Invoke-InstallDrivers -PackDir $dir -TargetDrive $txtWin.Text
        } catch { Write-Log $_ 'ERROR' }
    } | Out-Null

    & $makeBtn '6. Copy Firmware Blobs' 500 170 245 {
        try {
            $fbd = New-Object System.Windows.Forms.FolderBrowserDialog
            $fbd.Description = 'Select folder containing extracted firmware blobs (touch/BT/audio/SLPI)'
            if ($fbd.ShowDialog() -ne 'OK') { return }
            Invoke-CopyFirmware -FwDir $fbd.SelectedPath -TargetDrive $txtWin.Text
        } catch { Write-Log $_ 'ERROR' }
    } | Out-Null

    & $makeBtn '7. Setup EFI BCD + TestSigning' 20 220 225 { try { Invoke-SetupBcd -W $txtWin.Text -E $txtEsp.Text } catch { Write-Log $_ 'ERROR' } } | Out-Null
    & $makeBtn '8. Temp Boot UEFI (Safe)' 260 220 225 {
        try {
            $ofd = New-Object System.Windows.Forms.OpenFileDialog
            $ofd.Filter = 'Boot/UEFI Images (*.img)|*.img|All Files (*.*)|*.*'
            if ($ofd.ShowDialog() -ne 'OK') { return }
            Invoke-BootUefi -ImgPath $ofd.FileName
        } catch { Write-Log $_ 'ERROR' }
    } | Out-Null
    & $makeBtn '9. Flash UEFI to boot slot' 500 220 245 {
        try {
            $ofd = New-Object System.Windows.Forms.OpenFileDialog
            $ofd.Filter = 'Boot/UEFI Images (*.img)|*.img|All Files (*.*)|*.*'
            if ($ofd.ShowDialog() -ne 'OK') { return }
            $confirm = [System.Windows.Forms.MessageBox]::Show(
                "Permanently flash $($ofd.FileName) to boot_$($cmbSlot.SelectedItem)?`nMake sure you backed up android_boot.img first!",
                'Confirm Flash', 'YesNo', 'Warning'
            )
            if ($confirm -eq 'Yes') {
                Invoke-FlashUefi -ImgPath $ofd.FileName -TargetSlot $cmbSlot.SelectedItem -SkipPrompt
            }
        } catch { Write-Log $_ 'ERROR' }
    } | Out-Null

    $Script:LogBox = New-Object System.Windows.Forms.TextBox
    $Script:LogBox.Multiline = $true
    $Script:LogBox.ScrollBars = 'Vertical'
    $Script:LogBox.ReadOnly = $true
    $Script:LogBox.Location = New-Object System.Drawing.Point(20, 275)
    $Script:LogBox.Size = New-Object System.Drawing.Size(725, 285)
    $Script:LogBox.BackColor = [System.Drawing.Color]::FromArgb(14, 16, 20)
    $Script:LogBox.ForeColor = [System.Drawing.Color]::FromArgb(220, 228, 240)
    $Script:LogBox.Font = New-Object System.Drawing.Font('Consolas', 9)
    $form.Controls.Add($Script:LogBox)

    Add-Type -AssemblyName Microsoft.VisualBasic
    Write-Log 'Pipa WOA Flasher ready. Click "1. Check Devices & Tools" to begin.'
    [void]$form.ShowDialog()
}

switch ($Mode) {
    'Gui'             { Start-Gui }
    'Check'           { Invoke-CheckDevices }
    'Backup'          { Invoke-BackupPartitions -OutDir $BackupDir }
    'DownloadDrivers' { $null = Invoke-DownloadDrivers }
    'ApplyImage'      { Invoke-ApplyWindowsImage -WimOrEsd $ImagePath -Index $ImageIndex -TargetDrive $WinDrive }
    'InstallDrivers'  { Invoke-InstallDrivers -PackDir $DriversDir -TargetDrive $WinDrive }
    'CopyFirmware'    { Invoke-CopyFirmware -FwDir $FirmwareDir -TargetDrive $WinDrive }
    'SetupBcd'        { Invoke-SetupBcd -W $WinDrive -E $EspDrive }
    'BootUefi'        { Invoke-BootUefi -ImgPath $UefiImg }
    'FlashUefi'       { Invoke-FlashUefi -ImgPath $UefiImg -TargetSlot $Slot }
    'Cli' {
        Write-Host '=== Pipa WOA Flasher (CLI) ===' -ForegroundColor Cyan
        Write-Host '1. Check devices   2. Backup partitions   3. Download full driver pack'
        Write-Host '4. Apply ESD/WIM   5. Install driver pack 6. Copy firmware blobs'
        Write-Host '7. Setup BCD       8. Temp boot UEFI      9. Flash UEFI'
        switch (Read-Host 'Choice') {
            '1' { Invoke-CheckDevices }
            '2' { Invoke-BackupPartitions }
            '3' { $null = Invoke-DownloadDrivers }
            '4' {
                $img = Read-Host 'ESD/WIM path'
                $idx = [int](Read-Host 'Image index')
                $drv = Read-Host 'WINPIPA drive (e.g. X:)'
                Invoke-ApplyWindowsImage -WimOrEsd $img -Index $idx -TargetDrive $drv
            }
            '5' {
                $dir = Read-Host 'Extracted driver pack folder'
                $drv = Read-Host 'WINPIPA drive (e.g. X:)'
                Invoke-InstallDrivers -PackDir $dir -TargetDrive $drv
            }
            '6' {
                $fw = Read-Host 'Firmware folder'
                $drv = Read-Host 'WINPIPA drive (e.g. X:)'
                Invoke-CopyFirmware -FwDir $fw -TargetDrive $drv
            }
            '7' {
                $w = Read-Host 'WINPIPA drive (e.g. X:)'
                $e = Read-Host 'ESPPIPA drive (e.g. Y:)'
                Invoke-SetupBcd -W $w -E $e
            }
            '8' { Invoke-BootUefi -ImgPath (Read-Host 'UEFI image path') }
            '9' {
                $u = Read-Host 'UEFI image path'
                $s = Read-Host 'Slot (a or b)'
                Invoke-FlashUefi -ImgPath $u -TargetSlot $s
            }
        }
    }
}
