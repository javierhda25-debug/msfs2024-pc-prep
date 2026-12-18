<#
.SYNOPSIS
    Step 2 for Microsoft Flight Simulator 2024: Windows updates and drivers.

.DESCRIPTION
    Run it after Run-Prep.cmd, signed in to Windows as the person who will play.

    1. Finds pending Windows updates and drivers, shows the list and installs it if you agree.
       Firmware/BIOS updates and Windows version upgrades are always skipped.
    2. Finds the graphics card and opens the manufacturer's driver page.
    3. Only with -Game: asks about the product key and opens the game's Microsoft Store page.

    It does NOT redeem the product key, sign in to any account, buy anything or restart the PC.
    Only part 1 needs administrator rights; Windows asks for permission at that point.

.PARAMETER CheckOnly
    Only show what is pending. Installs nothing and opens nothing.

.PARAMETER Game
    Also run the game part. Off by default, because the game is installed later.

.PARAMETER DriversOnly
    Used by the script itself for the part that runs as administrator.

.EXAMPLE
    Double-click Run-Install.cmd
#>
[CmdletBinding()]
param(
    [switch]$CheckOnly,
    [switch]$Game,
    [switch]$DriversOnly
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$StorePageId = '9N7J4DKK7V15'          # Microsoft Flight Simulator 2024 - Premium Deluxe Edition
$GamePackage = 'Microsoft.Limitless'   # package name of the game itself, the same in every edition
$MinDiskGB   = 50                      # official requirement
$UpgradeCategoryId = '3689bdc8-b205-4af4-8d4a-a63924c5e9d5'   # Windows Update category "Upgrades"

$Results = New-Object System.Collections.Generic.List[object]

function Add-Result {
    param(
        [string]$Check,
        [ValidateSet('PASS', 'OK', 'WARN', 'FAIL', 'INFO')][string]$Status,
        [string]$Detail
    )
    $Results.Add([pscustomobject]@{ Check = $Check; Status = $Status; Detail = $Detail })
    $color = switch ($Status) {
        'PASS'  { 'Green' }
        'OK'    { 'Cyan' }
        'WARN'  { 'Yellow' }
        'FAIL'  { 'Red' }
        default { 'Gray' }
    }
    Write-Host ('  [{0,-4}] {1}: {2}' -f $Status, $Check, $Detail) -ForegroundColor $color
}

function Write-Step {
    param([string]$Text)
    Write-Host ''
    Write-Host "== $Text ==" -ForegroundColor White
}

function Confirm-Choice {
    param([string]$Question)
    $answer = Read-Host "$Question [Y/n]"
    return ($answer -eq '' -or $answer -match '^(y|yes|s|si|s\u00ed)$')
}

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# ---------------------------------------------------------------- Windows updates and drivers

function Test-RebootRequired {
    return [bool](New-Object -ComObject Microsoft.Update.SystemInfo).RebootRequired
}

function Find-PendingUpdates {
    # BrowseOnly=0 leaves out optional updates: this is the list Windows would install by itself.
    param($Session)
    $install = @()
    $skipped = @()
    $found = $Session.CreateUpdateSearcher().Search('IsInstalled=0 and IsHidden=0 and BrowseOnly=0')
    foreach ($u in $found.Updates) {
        $reason = $null
        if (($u.Type -eq 2 -and $u.DriverClass -eq 'Firmware') -or $u.Title -match 'firmware|\bBIOS\b|\bUEFI\b') {
            $reason = 'firmware'
        } elseif (@($u.Categories | ForEach-Object { $_.CategoryID }) -contains $UpgradeCategoryId) {
            $reason = 'Windows version upgrade'
        }
        if ($reason) { $skipped += [pscustomobject]@{ Title = $u.Title; Reason = $reason } }
        else { $install += $u }
    }
    return [pscustomobject]@{ Install = $install; Skipped = $skipped }
}

function Show-PendingUpdates {
    param($Pending)
    foreach ($u in $Pending.Install) {
        $kind = if ($u.Type -eq 2) { 'driver' } else { 'update' }
        Write-Host "    - [$kind] $($u.Title)"
    }
    foreach ($s in $Pending.Skipped) {
        Write-Host "    - skipped ($($s.Reason)): $($s.Title)" -ForegroundColor DarkGray
    }
}

function Install-PendingUpdates {
    # Installs one at a time, so one failure does not stop the rest.
    param($Session, [object[]]$Updates)
    $ok = 0
    $failed = 0
    for ($i = 0; $i -lt $Updates.Count; $i++) {
        $u = $Updates[$i]
        Write-Host ('  [{0}/{1}] {2}' -f ($i + 1), $Updates.Count, $u.Title)
        try {
            if (-not $u.EulaAccepted) { $u.AcceptEula() }
            $one = New-Object -ComObject Microsoft.Update.UpdateColl
            $null = $one.Add($u)
            if (-not $u.IsDownloaded) {
                Write-Host '        downloading...' -ForegroundColor DarkGray
                $downloader = $Session.CreateUpdateDownloader()
                $downloader.Updates = $one
                $d = $downloader.Download()
                if (@(2, 3) -notcontains $d.ResultCode) { throw ('download failed, code 0x{0:X8}' -f $d.HResult) }
            }
            $installer = $Session.CreateUpdateInstaller()
            $installer.Updates = $one
            $installer.ForceQuiet = $true   # Windows marks most drivers as "may ask for input"; never prompt
            if ($installer.RebootRequiredBeforeInstallation) {
                Write-Host '        Windows needs a restart before it can continue.' -ForegroundColor Yellow
                break
            }
            Write-Host '        installing...' -ForegroundColor DarkGray
            $r = $installer.Install()
            if (@(2, 3) -notcontains $r.ResultCode) { throw ('install failed, code 0x{0:X8}' -f $r.GetUpdateResult(0).HResult) }
            $ok++
            Write-Host '        done' -ForegroundColor Green
        } catch {
            $failed++
            Write-Host "        $($_.Exception.Message)" -ForegroundColor Red
        }
    }
    return [pscustomobject]@{ Ok = $ok; Failed = $failed }
}

function Invoke-UpdateStep {
    # Returns $true when Windows must restart before going on.
    if (Test-RebootRequired) {
        Add-Result 'Windows updates' 'WARN' 'Windows is waiting for a restart'
        return $true
    }
    Write-Host '  Searching (can take a few minutes)...' -ForegroundColor DarkGray
    try {
        $session = New-Object -ComObject Microsoft.Update.Session
        $pending = Find-PendingUpdates -Session $session
    } catch {
        Add-Result 'Windows updates' 'WARN' "Could not search: $($_.Exception.Message). Use Settings > Windows Update."
        return $false
    }
    $count = @($pending.Install).Count
    Show-PendingUpdates -Pending $pending
    if ($count -eq 0) {
        $note = if (@($pending.Skipped).Count -gt 0) { "Nothing to install ($(@($pending.Skipped).Count) skipped, listed above)" } else { 'Nothing pending' }
        Add-Result 'Windows updates' 'PASS' $note
        return $false
    }
    if ($CheckOnly) {
        Add-Result 'Windows updates' 'INFO' "$count pending"
        return $false
    }
    if (-not (Confirm-Choice "Install these $count updates now? (this accepts their license terms)")) {
        Add-Result 'Windows updates' 'WARN' "$count not installed, by choice"
        return $false
    }
    if (Test-IsAdmin) {
        $null = Install-PendingUpdates -Session $session -Updates @($pending.Install)
    } else {
        Write-Host '  Windows will ask for permission. The installation runs in a second window.' -ForegroundColor Yellow
        $argLine = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -DriversOnly' -f $PSCommandPath
        try {
            Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argLine -Wait
        } catch {
            Add-Result 'Windows updates' 'WARN' 'Administrator permission was not given; nothing was installed'
            return $false
        }
    }
    # Ask Windows for the real state instead of trusting the second window.
    if (Test-RebootRequired) {
        Add-Result 'Windows updates' 'WARN' 'Installed; a restart is needed to finish'
        return $true
    }
    Write-Host '  Checking the result...' -ForegroundColor DarkGray
    try {
        $left = @((Find-PendingUpdates -Session $session).Install).Count
    } catch {
        Add-Result 'Windows updates' 'WARN' 'Could not check the result. Look in Settings > Windows Update.'
        return $false
    }
    if ($left -eq 0) { Add-Result 'Windows updates' 'PASS' 'All installed' }
    else { Add-Result 'Windows updates' 'WARN' "$left still pending. Restart and run this again, or use Settings > Windows Update." }
    return $false
}

function Test-Devices {
    # 22 = disabled on purpose, 45 = not connected right now
    $bad = @(Get-CimInstance Win32_PnPEntity -Filter 'ConfigManagerErrorCode <> 0' |
        Where-Object { @(22, 45) -notcontains $_.ConfigManagerErrorCode })
    if ($bad.Count -eq 0) {
        Add-Result 'Devices' 'PASS' 'No device is missing a driver'
        return
    }
    foreach ($b in $bad) {
        $name = if ($b.Name) { $b.Name } else { $b.DeviceID }
        $why = if ($b.ConfigManagerErrorCode -eq 28) { 'has no driver' } else { "reports problem code $($b.ConfigManagerErrorCode)" }
        Add-Result 'Device' 'WARN' "$name $why. Check the PC or motherboard maker's support page."
    }
}

# ---------------------------------------------------------------- graphics driver

function Get-MainGpu {
    # The PCI vendor number identifies the maker even when no graphics driver is installed yet.
    $makers = @(
        @{ Vendor = 'NVIDIA'; Pci = 'VEN_10DE'; Url = 'https://www.nvidia.com/en-us/software/nvidia-app/' },
        @{ Vendor = 'AMD';    Pci = 'VEN_1002'; Url = 'https://www.amd.com/en/support/download/drivers.html' },
        @{ Vendor = 'Intel';  Pci = 'VEN_8086'; Url = 'https://www.intel.com/content/www/us/en/support/detect.html' }
    )
    $cards = @(Get-CimInstance Win32_VideoController)
    foreach ($m in $makers) {
        $card = $cards | Where-Object { $_.PNPDeviceID -match $m.Pci } | Select-Object -First 1
        if ($card) { return [pscustomobject]@{ Vendor = $m.Vendor; Url = $m.Url; Card = $card } }
    }
    return $null
}

function Invoke-GraphicsStep {
    $gpu = Get-MainGpu
    if (-not $gpu) {
        Add-Result 'Graphics driver' 'WARN' 'No NVIDIA, AMD or Intel graphics card found'
        return
    }
    if ($gpu.Card.Name -match 'Basic Display') {
        Add-Result 'Graphics driver' 'WARN' "$($gpu.Vendor) card without its driver. Install it from the maker's page."
    } else {
        $date = if ($gpu.Card.DriverDate) { ' from {0:yyyy-MM-dd}' -f $gpu.Card.DriverDate } else { '' }
        Add-Result 'Graphics driver' 'INFO' "$($gpu.Card.Name), driver $($gpu.Card.DriverVersion)$date"
    }
    if ($CheckOnly) { return }
    if (Confirm-Choice "Open the $($gpu.Vendor) driver page to get the newest driver?") {
        Start-Process $gpu.Url
        $null = Read-Host '  Install the driver from that page, then press Enter here to continue'
    }
}

# ---------------------------------------------------------------- game

function Invoke-GameStep {
    $game = Get-AppxPackage -Name $GamePackage -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($game) {
        Add-Result 'Game' 'PASS' "Found, version $($game.Version). If the Xbox app still shows a download, let it finish."
        return
    }
    $missing = @()
    if (-not (Get-AppxPackage -Name 'Microsoft.GamingApp' -ErrorAction SilentlyContinue)) { $missing += 'Xbox app' }
    if (-not (Get-AppxPackage -Name 'Microsoft.GamingServices' -ErrorAction SilentlyContinue)) { $missing += 'Gaming Services' }
    if ($missing.Count -gt 0) {
        Add-Result 'Game' 'FAIL' "Missing: $($missing -join ', '). Run Run-Prep.cmd first."
        return
    }
    $disk = Get-CimInstance Win32_LogicalDisk -Filter 'DriveType = 3' | Sort-Object FreeSpace -Descending | Select-Object -First 1
    $freeGB = [math]::Floor($disk.FreeSpace / 1GB)
    if ($freeGB -lt $MinDiskGB) {
        Add-Result 'Game' 'FAIL' "Not enough space: $($disk.DeviceID) has $freeGB GB free and the game needs $MinDiskGB GB"
        return
    }
    if ($CheckOnly) {
        Add-Result 'Game' 'INFO' "Not installed yet. $($disk.DeviceID) has $freeGB GB free."
        return
    }
    if (-not (Confirm-Choice 'Is the product key already redeemed on the PLAYER''S Microsoft account?')) {
        Start-Process 'https://redeem.microsoft.com/'
        Write-Host '  Sign in as the player and check the account name: a redeemed key cannot be moved.' -ForegroundColor Yellow
        $null = Read-Host '  Press Enter here when the key is redeemed'
    }
    if (-not (Confirm-Choice 'Open the game''s Microsoft Store page?')) {
        Add-Result 'Game' 'INFO' 'Not installed yet. Install it from the Xbox app, under My Library.'
        return
    }
    Start-Process "ms-windows-store://pdp/?productid=$StorePageId"
    Write-Host ''
    Write-Host '  In the Store window:' -ForegroundColor White
    Write-Host '   - Check that the account at the top is the player''s.'
    Write-Host "   - Select Install. $($disk.DeviceID) has the most free space ($freeGB GB)."
    Write-Host '   - If it shows a PRICE, do not buy it again: the account is wrong or the key is not redeemed.' -ForegroundColor Yellow
    Write-Host '   - No Install button? Open the Xbox app, My Library, and install it from there.'
    Add-Result 'Game' 'INFO' 'Store page opened. Select Install there.'
}

# ---------------------------------------------------------------- main

if ($DriversOnly -and -not (Test-IsAdmin)) {
    Write-Host 'This part needs administrator rights. Double-click Run-Install.cmd instead.' -ForegroundColor Red
    exit 1
}

$logName = if ($DriversOnly) { 'MSFS2024-install-admin' } else { 'MSFS2024-install' }
$logPath = Join-Path $PSScriptRoot ('{0}-{1:yyyyMMdd-HHmmss}.log' -f $logName, (Get-Date))
try { Start-Transcript -Path $logPath | Out-Null }
catch {
    $logPath = Join-Path $env:TEMP (Split-Path $logPath -Leaf)
    try { Start-Transcript -Path $logPath | Out-Null } catch { $logPath = $null }
}

if ($DriversOnly) {
    Write-Host 'Installing Windows updates and drivers. Do not turn off the PC.' -ForegroundColor White
    try {
        $session = New-Object -ComObject Microsoft.Update.Session
        $pending = Find-PendingUpdates -Session $session
        $done = Install-PendingUpdates -Session $session -Updates @($pending.Install)
        Write-Host ''
        Write-Host "Installed: $($done.Ok)   Failed: $($done.Failed)"
    } catch {
        Write-Host "Stopped: $($_.Exception.Message)" -ForegroundColor Red
    }
    if ($logPath) { Stop-Transcript | Out-Null }
    $null = Read-Host 'Press Enter to close this window'
    exit 0
}

Write-Host 'Microsoft Flight Simulator 2024 - updates and drivers' -ForegroundColor White
Write-Host ('Windows user: {0}   Computer: {1}' -f $env:USERNAME, $env:COMPUTERNAME)
if ($CheckOnly) { Write-Host 'Mode: checks only (nothing is installed or opened)' -ForegroundColor Yellow }

Write-Step '1. Windows updates and drivers'
$mustRestart = Invoke-UpdateStep

if (-not $mustRestart) {
    Test-Devices
    Write-Step '2. Graphics driver'
    Invoke-GraphicsStep
    $mustRestart = Test-RebootRequired
}
if ($Game -and -not $mustRestart) {
    Write-Step '3. The game'
    Invoke-GameStep
}

Write-Step 'Summary'
$Results | Format-Table -Property Status, Check, Detail -AutoSize -Wrap | Out-Host
if ($mustRestart) {
    Write-Host 'RESTART THE PC NOW, then double-click Run-Install.cmd again to continue.' -ForegroundColor Yellow
}
if (-not $Game) {
    Write-Host 'The game is installed later. Do NOT redeem the product key yet.' -ForegroundColor White
}
if ($logPath) {
    Stop-Transcript | Out-Null
    Write-Host "Log saved to $logPath" -ForegroundColor DarkGray
}
