<#
.SYNOPSIS
    Prepares a Windows PC for Microsoft Flight Simulator 2024 (Microsoft Store / Xbox app version).

.DESCRIPTION
    1. Checks the PC against the official MSFS 2024 minimum and recommended specs.
    2. Installs or updates the Xbox app and Gaming Services (winget, Microsoft Store source).
    3. Optionally opens Windows Update, the graphics driver page, the code redeem page and the Xbox app.

    It does NOT redeem the product key or download the game. Both need the owner's
    Microsoft account sign-in and are done by hand (see the install guide).

    Run it while signed in to Windows as the person who will play: Store apps install per user.
    Administrator rights are not required. A log is saved next to this script.

.PARAMETER CheckOnly
    Only run the checks. Installs nothing and opens nothing.

.EXAMPLE
    Double-click Run-Prep.cmd
.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\Prepare-MSFS2024.ps1 -CheckOnly
#>
[CmdletBinding()]
param(
    [switch]$CheckOnly
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# Official requirements: https://www.flightsimulator.com/guide/which-platform-is-right-for-me/
$MinRamGB  = 16; $RecRamGB  = 32
$MinVramGB = 4;  $RecVramGB = 8
$MinDiskGB = 50; $RecDiskGB = 100   # 50 GB official; 100 GB leaves room for updates and cache

$StorePackages = @(
    @{ Name = 'Xbox app';        StoreId = '9MV0B5HZVK9Z'; Appx = 'Microsoft.GamingApp' },
    @{ Name = 'Gaming Services'; StoreId = '9MWPM2CQNLHN'; Appx = 'Microsoft.GamingServices' }
)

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

# ---------------------------------------------------------------- checks

function Test-WindowsVersion {
    $os = Get-CimInstance Win32_OperatingSystem
    $build = [int]$os.BuildNumber
    $detail = '{0} (build {1}, {2})' -f $os.Caption, $os.BuildNumber, $os.OSArchitecture
    if ($os.OSArchitecture -notmatch '64') {
        Add-Result 'Windows' 'FAIL' "$detail - 64-bit Windows is required"
    } elseif ($build -ge 22000) {
        Add-Result 'Windows' 'PASS' $detail
    } elseif ($build -ge 19045) {
        Add-Result 'Windows' 'OK' "$detail - Windows 10 22H2 is the minimum"
    } else {
        Add-Result 'Windows' 'FAIL' "$detail - update to Windows 10 22H2 or Windows 11"
    }
}

function Test-PendingReboot {
    $keys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
    )
    $pending = $false
    foreach ($k in $keys) { if (Test-Path $k) { $pending = $true } }
    if ($pending) {
        Add-Result 'Pending restart' 'WARN' 'Windows is waiting for a restart. Restart, then run this script again.'
    } else {
        Add-Result 'Pending restart' 'PASS' 'None'
    }
    return $pending
}

function Test-Cpu {
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $name = ($cpu.Name -replace '\s+', ' ').Trim()
    $detail = '{0} - {1} cores / {2} threads' -f $name, $cpu.NumberOfCores, $cpu.NumberOfLogicalProcessors
    if ($cpu.NumberOfCores -lt 6) {
        Add-Result 'Processor' 'WARN' "$detail. The minimum CPUs have 6 cores; compare the model with the guide's table."
    } else {
        Add-Result 'Processor' 'INFO' "$detail. Compare the model with the guide's table."
    }
}

function Test-Memory {
    $bytes = (Get-CimInstance Win32_PhysicalMemory | Measure-Object -Property Capacity -Sum).Sum
    if (-not $bytes) { $bytes = (Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory }
    $gb = [math]::Round($bytes / 1GB)
    if ($gb -ge $RecRamGB) {
        Add-Result 'Memory (RAM)' 'PASS' "$gb GB"
    } elseif ($gb -ge $MinRamGB) {
        Add-Result 'Memory (RAM)' 'OK' "$gb GB - meets the $MinRamGB GB minimum; $RecRamGB GB recommended"
    } else {
        Add-Result 'Memory (RAM)' 'FAIL' "$gb GB - below the $MinRamGB GB minimum"
    }
}

function Get-DxDiagText {
    # dxdiag's text report keeps English labels on any Windows language.
    $out = Join-Path $env:TEMP 'msfs2024-dxdiag.txt'
    Remove-Item -Path $out -ErrorAction SilentlyContinue
    Write-Host '  Running dxdiag (takes up to a minute)...' -ForegroundColor DarkGray
    try {
        $proc = Start-Process -FilePath 'dxdiag.exe' -ArgumentList @('/whql:off', '/t', "`"$out`"") -PassThru -WindowStyle Hidden
        $null = $proc.WaitForExit(120000)
    } catch {
        return $null
    }
    $deadline = (Get-Date).AddSeconds(20)
    while (-not (Test-Path $out) -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 1 }
    if (-not (Test-Path $out)) { return $null }
    return (Get-Content -Path $out -Raw)
}

function Get-DxDiagGpus {
    # One entry per graphics device, with DEDICATED memory (integrated chips report shared RAM elsewhere).
    param([string]$DxText)
    $gpus = @()
    if (-not $DxText) { return $gpus }
    $segments = $DxText -split 'Card name:'
    for ($i = 1; $i -lt $segments.Count; $i++) {
        $seg = $segments[$i]
        $name = ($seg -split "`r?`n")[0].Trim()
        $m = [regex]::Match($seg, 'Dedicated Memory:\s*(\d+)\s*MB')
        if (-not $name -or -not $m.Success) { continue }
        if ($name -match 'Basic Display|Basic Render|Remote|Virtual|Parsec|Citrix|Hyper-V') { continue }
        $driver = [regex]::Match($seg, 'Driver Version:\s*(\S+)')
        $gpus += [pscustomobject]@{
            Name          = $name
            VramGB        = [math]::Round([double]$m.Groups[1].Value / 1024, 1)
            DriverVersion = if ($driver.Success) { $driver.Groups[1].Value } else { $null }
            DriverDate    = $null
        }
    }
    # dxdiag repeats a card once per monitor
    return @($gpus | Sort-Object -Property Name -Unique)
}

function Get-GpuList {
    # Fallback when dxdiag fails. Win32_VideoController.AdapterRAM tops out at 4 GB, so read the
    # driver's registry key. On integrated graphics this number is shared system RAM, not VRAM.
    $classKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}'
    $gpus = @()
    $subkeys = Get-ChildItem -Path $classKey -ErrorAction SilentlyContinue |
        Where-Object { $_.PSChildName -match '^\d{4}$' }
    foreach ($k in $subkeys) {
        $p = Get-ItemProperty -Path $k.PSPath -ErrorAction SilentlyContinue
        if (-not $p -or -not $p.PSObject.Properties['DriverDesc']) { continue }
        $vram = $null
        if ($p.PSObject.Properties['HardwareInformation.qwMemorySize']) {
            $vram = [double]$p.'HardwareInformation.qwMemorySize'
        } elseif ($p.PSObject.Properties['HardwareInformation.MemorySize']) {
            $raw = $p.'HardwareInformation.MemorySize'
            if ($raw -is [byte[]]) {
                if ($raw.Length -ge 8) { $vram = [double][BitConverter]::ToUInt64($raw, 0) }
                elseif ($raw.Length -ge 4) { $vram = [double][BitConverter]::ToUInt32($raw, 0) }
            } else {
                $vram = [double][uint32]$raw
            }
        }
        if ($p.DriverDesc -match 'Basic Display|Basic Render|Remote|Virtual|Parsec|Citrix|Hyper-V') { continue }
        $driverVersion = $null
        if ($p.PSObject.Properties['DriverVersion']) { $driverVersion = $p.DriverVersion }
        $driverDate = $null
        if ($p.PSObject.Properties['DriverDate']) { $driverDate = $p.DriverDate }
        $gpus += [pscustomobject]@{
            Name          = $p.DriverDesc
            VramGB        = if ($vram) { [math]::Round($vram / 1GB, 1) } else { $null }
            DriverVersion = $driverVersion
            DriverDate    = $driverDate
        }
    }
    if (-not $gpus) {
        foreach ($vc in (Get-CimInstance Win32_VideoController)) {
            $gpus += [pscustomobject]@{
                Name          = $vc.Name
                VramGB        = $null
                DriverVersion = $vc.DriverVersion
                DriverDate    = $null
            }
        }
    }
    return $gpus
}

function Get-GpuVendor {
    param([string]$Name)
    if ($Name -match 'NVIDIA|GeForce|Quadro|RTX|GTX') { return 'NVIDIA' }
    if ($Name -match 'AMD|Radeon') { return 'AMD' }
    if ($Name -match 'Intel|Arc') { return 'Intel' }
    return 'Unknown'
}

function Test-Gpu {
    param([string]$DxText)
    $gpus = @(Get-DxDiagGpus -DxText $DxText)
    $fromRegistry = $false
    if (-not $gpus) {
        $gpus = @(Get-GpuList)
        $fromRegistry = $true
    }
    if (-not $gpus) {
        Add-Result 'Graphics card' 'WARN' 'Could not detect a graphics card'
        return $null
    }
    $best = $gpus | Sort-Object -Property @{ Expression = { if ($_.VramGB) { $_.VramGB } else { 0 } } } -Descending |
        Select-Object -First 1
    foreach ($g in $gpus) {
        if ($g -ne $best) { Add-Result 'Other graphics' 'INFO' $g.Name }
    }
    $driver = ''
    if ($best.DriverVersion) { $driver = ", driver $($best.DriverVersion)" }
    if ($best.DriverDate) { $driver += " ($($best.DriverDate))" }
    if ($null -eq $best.VramGB) {
        Add-Result 'Graphics card' 'WARN' "$($best.Name)$driver - could not read its memory; compare with the guide's table"
    } elseif ($fromRegistry -and $best.Name -match 'UHD|Iris|HD Graphics|Intel\(R\) Arc\(TM\) Graphics$|Radeon\(TM\) Graphics$|Radeon Graphics$|Vega') {
        Add-Result 'Graphics card' 'WARN' "$($best.Name)$driver - looks like integrated graphics, which is below the minimum; check for a separate graphics card"
    } elseif ($best.VramGB -ge $RecVramGB) {
        Add-Result 'Graphics card' 'PASS' "$($best.Name), $($best.VramGB) GB VRAM$driver"
    } elseif ($best.VramGB -ge $MinVramGB) {
        Add-Result 'Graphics card' 'OK' "$($best.Name), $($best.VramGB) GB VRAM$driver - meets the $MinVramGB GB minimum; $RecVramGB GB recommended"
    } else {
        Add-Result 'Graphics card' 'FAIL' "$($best.Name), $($best.VramGB) GB VRAM$driver - below the $MinVramGB GB minimum (integrated graphics are not enough)"
    }
    return $best
}

function Test-DirectX {
    param([string]$DxText)
    if (-not $DxText) {
        Add-Result 'DirectX 12' 'WARN' 'dxdiag gave no report. Check by hand: Win+R, dxdiag, Display tab.'
        return
    }
    $text = $DxText
    $ddi = @([regex]::Matches($text, 'DDI Version:\s*(\d+)') | ForEach-Object { [int]$_.Groups[1].Value })
    $levels = @([regex]::Matches($text, 'Feature Levels:\s*(\d+)_(\d+)') | ForEach-Object { [int]$_.Groups[1].Value })
    $maxDdi = ($ddi | Measure-Object -Maximum).Maximum
    $maxLevel = ($levels | Measure-Object -Maximum).Maximum
    if ($maxDdi -ge 12 -and $maxLevel -ge 12) {
        Add-Result 'DirectX 12' 'PASS' "Supported (DDI $maxDdi, feature level $maxLevel)"
    } elseif ($maxDdi -ge 12) {
        Add-Result 'DirectX 12' 'OK' "DDI $maxDdi; feature level not confirmed"
    } elseif ($ddi.Count -eq 0) {
        Add-Result 'DirectX 12' 'WARN' "Couldn't read the dxdiag report. Check by hand: Win+R, dxdiag, Display tab."
    } else {
        Add-Result 'DirectX 12' 'FAIL' "Graphics driver reports DDI $maxDdi - update the graphics driver"
    }
}

function Test-Storage {
    $vols = @(Get-Volume | Where-Object { $_.DriveType -eq 'Fixed' -and $_.DriveLetter } | Sort-Object DriveLetter)
    $best = $null
    foreach ($v in $vols) {
        $freeGB = [math]::Round($v.SizeRemaining / 1GB)
        $media = 'unknown type'
        try {
            $disk = Get-Partition -DriveLetter $v.DriveLetter -ErrorAction Stop | Get-Disk -ErrorAction Stop
            $pd = Get-PhysicalDisk -ErrorAction Stop | Where-Object { $_.DeviceId -eq [string]$disk.Number } | Select-Object -First 1
            if ($pd) {
                if ([string]$pd.BusType -eq 'NVMe') { $media = 'NVMe SSD' }
                elseif ([string]$pd.MediaType -eq 'SSD') { $media = 'SSD' }
                elseif ([string]$pd.MediaType -eq 'HDD') { $media = 'HDD' }
            }
        } catch { }
        Add-Result "Drive $($v.DriveLetter):" 'INFO' "$freeGB GB free, $media"
        $isSsd = $media -match 'SSD'
        $score = $freeGB + $(if ($isSsd) { 100000 } else { 0 })
        if (-not $best -or $score -gt $best.Score) {
            $best = [pscustomobject]@{ Letter = $v.DriveLetter; FreeGB = $freeGB; Media = $media; IsSsd = $isSsd; Score = $score }
        }
    }
    if (-not $best) {
        Add-Result 'Install drive' 'WARN' 'Could not read the drives'
        return
    }
    $where = "$($best.Letter): ($($best.FreeGB) GB free, $($best.Media))"
    if ($best.FreeGB -lt $MinDiskGB) {
        Add-Result 'Install drive' 'FAIL' "$where - needs at least $MinDiskGB GB free"
    } elseif (-not $best.IsSsd -and $best.Media -eq 'HDD') {
        Add-Result 'Install drive' 'WARN' "$where - an SSD is strongly recommended"
    } elseif ($best.FreeGB -lt $RecDiskGB) {
        Add-Result 'Install drive' 'OK' "$where - enough for the game; $RecDiskGB GB leaves room for updates and cache"
    } else {
        Add-Result 'Install drive' 'PASS' $where
    }
}

function Test-Internet {
    try {
        $r = Invoke-WebRequest -Uri 'http://www.msftconnecttest.com/connecttest.txt' -UseBasicParsing -TimeoutSec 15
        if ($r.Content -match 'Microsoft Connect Test') {
            Add-Result 'Internet' 'PASS' 'Connected'
        } else {
            Add-Result 'Internet' 'WARN' 'Unexpected reply - a sign-in page or proxy may be in the way'
        }
    } catch {
        Add-Result 'Internet' 'FAIL' 'No connection - the installs and the game need internet'
    }
}

function Test-StoreApps {
    foreach ($pkg in $StorePackages) {
        $installed = Get-AppxPackage -Name $pkg.Appx -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($installed) {
            Add-Result $pkg.Name 'INFO' "Installed, version $($installed.Version)"
        } else {
            Add-Result $pkg.Name 'INFO' 'Not installed yet'
        }
    }
}

# ---------------------------------------------------------------- installs

function Get-WingetPath {
    $cmd = Get-Command winget.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    Write-Host '  winget not found - registering App Installer...' -ForegroundColor DarkGray
    try {
        Add-AppxPackage -RegisterByFamilyName -MainPackage 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe' -ErrorAction Stop
    } catch { }
    $cmd = Get-Command winget.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $alias = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'
    if (Test-Path $alias) { return $alias }
    return $null
}

function Install-StorePackage {
    param([string]$Winget, [hashtable]$Pkg)
    $before = Get-AppxPackage -Name $Pkg.Appx -ErrorAction SilentlyContinue | Select-Object -First 1
    $verb = if ($before) { 'upgrade' } else { 'install' }
    Write-Host "  $($Pkg.Name): winget $verb..." -ForegroundColor DarkGray
    $wgArgs = @($verb, '--id', $Pkg.StoreId, '--source', 'msstore', '--exact',
                '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
    & $Winget @wgArgs | Out-Host
    $code = $LASTEXITCODE
    $after = Get-AppxPackage -Name $Pkg.Appx -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($after) {
        if ($before -and $before.Version -eq $after.Version) {
            Add-Result $Pkg.Name 'PASS' "Installed, version $($after.Version) (no newer version found)"
        } else {
            Add-Result $Pkg.Name 'PASS' "Installed, version $($after.Version)"
        }
        return $true
    }
    Add-Result $Pkg.Name 'FAIL' ("winget exit code {0}. Opening its Microsoft Store page; select Get or Install there." -f $code)
    Start-Process "ms-windows-store://pdp/?productid=$($Pkg.StoreId)"
    return $false
}

function Get-DriverUrl {
    param([string]$Vendor)
    switch ($Vendor) {
        'NVIDIA' { return 'https://www.nvidia.com/en-us/software/nvidia-app/' }
        'AMD'    { return 'https://www.amd.com/en/support/download/drivers.html' }
        'Intel'  { return 'https://www.intel.com/content/www/us/en/support/detect.html' }
        default  { return $null }
    }
}

function Start-XboxApp {
    $app = Get-StartApps | Where-Object { $_.AppID -like 'Microsoft.GamingApp_*' } | Select-Object -First 1
    if ($app) {
        Start-Process -FilePath 'explorer.exe' -ArgumentList "shell:AppsFolder\$($app.AppID)"
        return $true
    }
    return $false
}

# ---------------------------------------------------------------- main

$logDir = $PSScriptRoot
if (-not $logDir) { $logDir = (Get-Location).Path }
$logPath = Join-Path $logDir ('MSFS2024-prep-{0:yyyyMMdd-HHmmss}.log' -f (Get-Date))
try { Start-Transcript -Path $logPath | Out-Null }
catch {
    $logPath = Join-Path $env:TEMP (Split-Path $logPath -Leaf)
    try { Start-Transcript -Path $logPath | Out-Null } catch { $logPath = $null }
}

Write-Host 'Microsoft Flight Simulator 2024 - PC preparation' -ForegroundColor White
Write-Host ("Windows user: {0}   Computer: {1}" -f $env:USERNAME, $env:COMPUTERNAME)
if ($CheckOnly) { Write-Host 'Mode: checks only (nothing is installed or opened)' -ForegroundColor Yellow }

Write-Step '1. Checking the PC'
Test-WindowsVersion
$rebootPending = Test-PendingReboot
Test-Cpu
Test-Memory
$dxText = Get-DxDiagText
$gpu = Test-Gpu -DxText $dxText
Test-DirectX -DxText $dxText
Test-Storage
Test-Internet
Test-StoreApps

if (-not $CheckOnly) {
    Write-Step '2. Installing the Xbox app and Gaming Services'
    if ($rebootPending) {
        Write-Host '  Windows needs a restart first; installs can fail until then.' -ForegroundColor Yellow
    }
    $winget = Get-WingetPath
    if (-not $winget) {
        Add-Result 'winget' 'FAIL' 'Not available. Opening the Store page for App Installer; update it, then run this script again.'
        Start-Process 'ms-windows-store://pdp/?productid=9NBLGGH4NNS1'
    } else {
        foreach ($pkg in $StorePackages) { $null = Install-StorePackage -Winget $winget -Pkg $pkg }
    }

    Write-Step '3. Opening the next pages'
    if (Confirm-Choice 'Open Windows Update to install pending updates?') {
        Start-Process 'ms-settings:windowsupdate'
    }
    $vendor = 'Unknown'
    if ($gpu) { $vendor = Get-GpuVendor -Name $gpu.Name }
    $driverUrl = Get-DriverUrl -Vendor $vendor
    if ($driverUrl -and (Confirm-Choice "Open the $vendor graphics driver download page?")) {
        Start-Process $driverUrl
    }
    if (Confirm-Choice 'Open redeem.microsoft.com to redeem the product key? (sign in with the player''s account)') {
        Start-Process 'https://redeem.microsoft.com/'
    }
    if (Confirm-Choice 'Open the Xbox app?') {
        if (-not (Start-XboxApp)) {
            Write-Host '  Xbox app not found in the Start menu yet. Restart the PC, then open it from Start.' -ForegroundColor Yellow
        }
    }
}

Write-Step 'Summary'
$Results | Format-Table -Property Status, Check, Detail -AutoSize -Wrap | Out-Host
$fails = @($Results | Where-Object { $_.Status -eq 'FAIL' })
if ($fails.Count -gt 0) {
    Write-Host ("{0} item(s) marked FAIL. Fix them before installing the game." -f $fails.Count) -ForegroundColor Red
} else {
    Write-Host 'No blocking problems found.' -ForegroundColor Green
}
Write-Host ''
Write-Host 'Next (by hand, see the guide):' -ForegroundColor White
Write-Host '  a) Redeem the product key at https://redeem.microsoft.com with the player''s Microsoft account.'
Write-Host '  b) Open the Xbox app, sign in with that same account, find Microsoft Flight Simulator 2024 and select Install.'
if ($logPath) {
    Stop-Transcript | Out-Null
    Write-Host ''
    Write-Host "Log saved to $logPath" -ForegroundColor DarkGray
}
