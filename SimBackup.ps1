#Requires -Version 5.1
<#
.SYNOPSIS
    SimBackup - back up and restore DCS World and sim-peripheral settings, so a fresh
    Windows / DCS install (on another drive, in another folder, on another PC) is up
    and running fast.

.DESCRIPTION
    Modes
      Scan      Show what would be backed up. Writes nothing. (default)
      Backup    Create SimBackup_<PC>_<date>.zip (default folder: .\Backups next to this script).
      Restore   Restore a backup onto this PC. Absolute paths inside config files are
                re-mapped to this PC (Saved Games, AppData, Documents, DCS install folder...).
                DCS controller binding files are re-mapped to this PC's device IDs.
      FixGuids  Only re-map DCS controller binding files to this PC's device IDs.

    What is covered
      DCS          Saved Games\DCS* (Config: options, Input bindings, MonitorSetup, autoexec.cfg,
                   views; Scripts: Export.lua, Hooks, DCS-BIOS, TelemFFB/SimShaker exports;
                   Kneeboard, Missions, Liveries, Mods ...). DCS install Config\MonitorSetup.
      MOZA, VPforce, TelemFFB, Virpil, TrackIR, Thrustmaster, StreamDeck, Extras
                   Vendor folders found in AppData (Roaming/Local/LocalLow), Documents,
                   Public Documents, ProgramData and Saved Games; config files from their
                   Program Files folders; their HKCU\Software registry keys.
      WindowsCalibration
                   Windows joystick calibration / DirectInput registry (restore is opt-in).
      Custom       Anything listed in extra-paths.txt.

.EXAMPLE
    .\SimBackup.ps1 -Mode Backup -Destination D:\SimBackups
.EXAMPLE
    .\SimBackup.ps1 -Mode Restore -BackupFile D:\SimBackups\SimBackup_RIG_2026-11-16_201500.zip
.EXAMPLE
    .\SimBackup.ps1 -Mode Restore -Only DCS,StreamDeck -DryRun
#>
[CmdletBinding()]
param(
    [ValidateSet('Scan', 'Backup', 'Restore', 'FixGuids', 'Detect')]
    [string]$Mode = 'Scan',
    [string]$Destination,
    [string]$BackupFile,
    [string[]]$Only,
    [string[]]$Skip,
    [string]$DcsInstallPath,
    [string]$DcsSavedGamesName,
    [string]$SavedGamesPath,
    [switch]$Lean,
    [switch]$IncludeTracks,
    [switch]$IncludeScreenshots,
    [switch]$IncludeProgramFiles,
    [switch]$RestoreWindowsCalibration,
    [switch]$NoRegistry,
    [switch]$NoZip,
    [int]$KeepLast = 0,
    [switch]$DryRun,
    [switch]$Force
)

$ErrorActionPreference = 'Continue'
$ToolName    = 'SimBackup'
$ToolVersion = '1.0.0'
$ScriptDir   = Split-Path -Parent $MyInvocation.MyCommand.Path
# Folder for Backups\ and extra-paths.txt: next to the scripts, unless SIMBACKUP_HOME points elsewhere.
$AppHome     = $ScriptDir
if ($env:SIMBACKUP_HOME -and (Test-Path -LiteralPath $env:SIMBACKUP_HOME)) { $AppHome = $env:SIMBACKUP_HOME.TrimEnd('\') }
$Stamp       = Get-Date -Format 'yyyy-MM-dd_HHmmss'
$script:Warnings    = New-Object System.Collections.Generic.List[string]
$script:ItemCounter = 0

# ---------------------------------------------------------------------------------------------
# Catalog
# ---------------------------------------------------------------------------------------------
# First match wins, so the more specific TelemFFB patterns come before VPforce.
$VendorCatalog = @(
    @{ Category = 'TelemFFB';     Patterns = @('*TelemFFB*', '*FFBTelem*', '*FFB-Telem*', '*FFB Telem*') }
    @{ Category = 'VPforce';      Patterns = @('VPforce*', 'VP-force*', 'VP force*') }
    @{ Category = 'MOZA';         Patterns = @('MOZA*', 'Gudsen*') }
    @{ Category = 'Virpil';       Patterns = @('VIRPIL*', 'VPC', 'VPC *', 'VPC_*', 'VPC-*') }
    @{ Category = 'TrackIR';      Patterns = @('NaturalPoint*', 'TrackIR*') }
    @{ Category = 'Thrustmaster'; Patterns = @('Thrustmaster*', 'Guillemot*', 'T.A.R.G.E.T*') }
    @{ Category = 'StreamDeck';   Patterns = @('Elgato*', 'StreamDeck*', 'Stream Deck*') }
    @{ Category = 'Extras';       Patterns = @('Tacview*', 'OpenKneeboard*', 'DCS-SimpleRadio*', 'DCS-SR*', 'DCS-BIOS*',
                                               'DCSFlightpanels*', 'DCS-ExportScript*', 'Helios*', 'Joystick Gremlin*',
                                               'JoystickGremlin*', 'VoiceAttack*', 'VAICOM*', 'OpenXR-Toolkit*', 'Quad-Views*',
                                               'XRFrameTools*', 'SimShaker*', 'DCSMonitorTool*', 'DCSNavLink*') }
)
$AllCategories = @('DCS', 'DCSInstall', 'MOZA', 'VPforce', 'TelemFFB', 'Virpil', 'TrackIR', 'Thrustmaster',
                   'StreamDeck', 'Extras', 'Custom', 'WindowsCalibration')

# Folder names that are caches / logs / installers, never settings.
$CacheDirs  = @('Cache', 'Code Cache', 'GPUCache', 'DawnCache', 'DawnGraphiteCache', 'DawnWebGPUCache', 'GrShaderCache',
                'ShaderCache', 'Crashpad', 'CrashDumps', 'CrashReports', 'crashes', 'blob_storage', 'Service Worker',
                'logs', 'log', 'temp', 'tmp', 'packages', 'app-*', '__pycache__', 'Squirrel*')
$JunkFiles  = @('*.log', '*.dmp', '*.tmp', '*.msi', '*.msp', '*.cab', '*.etl')
$BinaryFiles = @('*.exe', '*.dll', '*.sys', '*.inf', '*.cat')
# Program Files folders: only these file types are taken (settings, profiles, scripts).
$ConfigPatterns = @('*.json', '*.xml', '*.ini', '*.cfg', '*.conf', '*.lua', '*.preset', '*.vpconf', '*.vpcc', '*.tmc',
                    '*.fcf', '*.profile', '*.yaml', '*.yml', '*.settings')
$ProgramFilesSkipDirs = @('node_modules', 'locales', 'swiftshader', 'runtimes', 'x86', 'x64', 'Uninstall*', 'redist*',
                          'drivers', 'driver*', 'firmware*')
# Text files in which absolute paths get re-mapped on restore.
$TextExt = @('.lua', '.json', '.xml', '.ini', '.cfg', '.conf', '.txt', '.reg', '.preset', '.vpconf', '.vpcc', '.yaml',
             '.yml', '.tmc', '.settings', '.profile', '.csv')
$GuidRx = '[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}'
$PrivProps = 'HKCU:\System\CurrentControlSet\Control\MediaProperties\PrivateProperties'

# ---------------------------------------------------------------------------------------------
# Output helpers
# ---------------------------------------------------------------------------------------------
function Write-Head([string]$t) { Write-Host ''; Write-Host "== $t ==" -ForegroundColor Cyan }
function Write-Info([string]$t) { Write-Host "  $t" }
function Write-Good([string]$t) { Write-Host "  [OK] $t" -ForegroundColor Green }
function Add-Warn([string]$t)   { $script:Warnings.Add($t); Write-Host "  [!] $t" -ForegroundColor Yellow }

function Format-Size([double]$b) {
    if ($b -ge 1GB) { return '{0:N2} GB' -f ($b / 1GB) }
    if ($b -ge 1MB) { return '{0:N1} MB' -f ($b / 1MB) }
    if ($b -ge 1KB) { return '{0:N0} KB' -f ($b / 1KB) }
    return "$b B"
}

function Confirm-Step([string]$q) {
    if ($Force) { return $true }
    $a = Read-Host "$q [Y/n]"
    return ($a -eq '' -or $a -match '^(y|yes|j|ja)$')
}

function Split-List($a) {
    if (-not $a) { return @() }
    return @($a | ForEach-Object { $_ -split '[,;]' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

function Test-NameLike([string]$name, [string[]]$patterns) {
    foreach ($p in $patterns) { if ($name -like $p) { return $true } }
    return $false
}

$Only = Split-List $Only
$Skip = Split-List $Skip
foreach ($c in @(@($Only) + @($Skip) | Where-Object { $_ })) {
    if ($AllCategories -notcontains $c) { Add-Warn "Unknown category '$c'. Known: $($AllCategories -join ', ')" }
}
function Test-Category([string]$cat) {
    if ($Only.Count -and ($Only -notcontains $cat)) { return $false }
    if ($Skip -contains $cat) { return $false }
    return $true
}

# ---------------------------------------------------------------------------------------------
# Locations
# ---------------------------------------------------------------------------------------------
function Get-SavedGamesPath {
    if ($SavedGamesPath) { return $SavedGamesPath }
    try {
        $p = (New-Object -ComObject Shell.Application).NameSpace('shell:SavedGames').Self.Path
        if ($p -and (Test-Path -LiteralPath $p)) { return $p }
    } catch { }
    try {
        $v = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -ErrorAction Stop).'{4C5C32FF-BB9D-43b0-B5B4-2D72E54EAAA4}'
        if ($v) { return [Environment]::ExpandEnvironmentVariables($v) }
    } catch { }
    return (Join-Path $env:USERPROFILE 'Saved Games')
}

function Get-DcsVariantName([string]$install) {
    $f = Join-Path $install 'dcs_variant.txt'
    if (Test-Path -LiteralPath $f) {
        $v = (Get-Content -LiteralPath $f -Raw).Trim()
        if ($v) { return "DCS.$v" }
    }
    return 'DCS'
}

function Get-DcsInstalls {
    $found = New-Object System.Collections.Generic.List[string]
    foreach ($k in @('HKCU:\Software\Eagle Dynamics', 'HKLM:\SOFTWARE\Eagle Dynamics', 'HKLM:\SOFTWARE\WOW6432Node\Eagle Dynamics')) {
        if (Test-Path $k) {
            foreach ($sub in Get-ChildItem $k -ErrorAction SilentlyContinue) {
                $p = (Get-ItemProperty -LiteralPath $sub.PSPath -ErrorAction SilentlyContinue).Path
                if ($p) { $found.Add($p) }
            }
        }
    }
    foreach ($k in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Steam App 223750',
                     'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Steam App 223750')) {
        if (Test-Path $k) {
            $p = (Get-ItemProperty $k -ErrorAction SilentlyContinue).InstallLocation
            if ($p) { $found.Add($p) }
        }
    }
    $seen = @{}
    foreach ($p in $found) {
        $p = $p.TrimEnd('\')
        if ($seen.ContainsKey($p)) { continue }
        $seen[$p] = 1
        if (Test-Path -LiteralPath (Join-Path $p 'bin')) {
            [pscustomobject]@{ Path = $p; SavedGamesName = (Get-DcsVariantName $p) }
        }
    }
}

function Select-DcsInstall($installs, [switch]$NoPrompt) {
    if ($DcsInstallPath) {
        $p = $DcsInstallPath.TrimEnd('\')
        if (-not (Test-Path -LiteralPath (Join-Path $p 'bin'))) { Add-Warn "-DcsInstallPath '$p' has no bin folder - is that really DCS?" }
        return [pscustomobject]@{ Path = $p; SavedGamesName = (Get-DcsVariantName $p) }
    }
    $installs = @($installs)
    if ($installs.Count -eq 0) { return $null }
    if ($installs.Count -eq 1 -or $Force -or $NoPrompt) { return $installs[0] }
    Write-Head 'Several DCS installs found'
    for ($i = 0; $i -lt $installs.Count; $i++) { Write-Info ("[{0}] {1}  (Saved Games\{2})" -f ($i + 1), $installs[$i].Path, $installs[$i].SavedGamesName) }
    $a = Read-Host 'Which one? [1]'
    $n = 1
    if ($a -match '^\d+$') { $n = [int]$a }
    if ($n -lt 1 -or $n -gt $installs.Count) { $n = 1 }
    return $installs[$n - 1]
}

function Get-Roots($dcsInstall) {
    $r = [ordered]@{}
    $r.SAVEDGAMES      = Get-SavedGamesPath
    $r.APPDATA         = $env:APPDATA
    $r.LOCALAPPDATA    = $env:LOCALAPPDATA
    $r.LOCALLOW        = Join-Path $env:USERPROFILE 'AppData\LocalLow'
    $r.DOCUMENTS       = [Environment]::GetFolderPath('MyDocuments')
    $r.PUBLICDOCS      = [Environment]::GetFolderPath('CommonDocuments')
    $r.PROGRAMDATA     = $env:ProgramData
    $r.PROGRAMFILES    = $env:ProgramFiles
    $r.PROGRAMFILESX86 = ${env:ProgramFiles(x86)}
    $r.USERPROFILE     = $env:USERPROFILE
    $r.DCSINSTALL      = $null
    if ($dcsInstall) { $r.DCSINSTALL = $dcsInstall.Path }
    foreach ($k in @($r.Keys)) { if ($r[$k]) { $r[$k] = $r[$k].TrimEnd('\') } }
    return $r
}

function Get-TokenForPath([string]$full, $roots) {
    $best = $null
    foreach ($k in @($roots.Keys)) {
        $r = $roots[$k]
        if (-not $r) { continue }
        if ($full.Equals($r, [StringComparison]::OrdinalIgnoreCase) -or $full.StartsWith($r + '\', [StringComparison]::OrdinalIgnoreCase)) {
            if (-not $best -or $r.Length -gt $best.Len) {
                $best = @{ Token = $k; Rel = $full.Substring($r.Length).TrimStart('\'); Len = $r.Length }
            }
        }
    }
    if ($best) { return $best }
    return @{ Token = 'ABS'; Rel = $full; Len = 0 }
}

function Expand-TokenPath([string]$s, $roots) {
    foreach ($k in @($roots.Keys)) {
        if ($roots[$k]) { $s = $s -ireplace [regex]::Escape("%$k%"), $roots[$k].Replace('$', '$$') }
    }
    return [Environment]::ExpandEnvironmentVariables($s)
}

# ---------------------------------------------------------------------------------------------
# Items
# ---------------------------------------------------------------------------------------------
function New-BackupItem {
    param([string]$Category, [string]$Label, [string]$Kind = 'Dir', [string]$Token, [string]$Rel, [string]$Source,
          [string]$Mode = 'Full', [string[]]$XdNames = @(), [string[]]$XdFull = @(), [string[]]$Xf = @(),
          [string[]]$Include = @(), [bool]$Restore = $true, [bool]$ProgramFiles = $false, [string]$RegKey)
    $script:ItemCounter++
    [pscustomobject]@{
        Id = ('i{0:D3}' -f $script:ItemCounter); Category = $Category; Label = $Label; Kind = $Kind
        Token = $Token; Rel = $Rel; Source = $Source; Mode = $Mode
        XdNames = $XdNames; XdFull = $XdFull; Xf = $Xf; Include = $Include
        Restore = $Restore; ProgramFiles = $ProgramFiles; RegKey = $RegKey
        Files = 0; Bytes = [long]0; LastConfigWrite = $null
    }
}

function Get-VendorCategory([string]$name) {
    foreach ($v in $VendorCatalog) { if (Test-NameLike $name $v.Patterns) { return $v.Category } }
    return $null
}

function Get-DcsSavedGamesItems($roots) {
    $sg = $roots.SAVEDGAMES
    if (-not (Test-Path -LiteralPath $sg)) { return }
    foreach ($d in Get-ChildItem -LiteralPath $sg -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^DCS(\..+)?$' }) {
        $full = $d.FullName
        $xd = @('Logs', 'Temp', 'fxo', 'metashaders', 'metashaders2', '_SimBackup')
        if (-not $IncludeTracks)      { $xd += 'Tracks' }
        if (-not $IncludeScreenshots) { $xd += 'Screenshots' }
        if ($Lean)                    { $xd += 'Liveries'; $xd += 'Mods' }
        $xdFull = @($xd | ForEach-Object { Join-Path $full $_ })
        # network.vault holds the DCS auto-login token: machine bound and not something to carry around in a zip.
        $it = New-BackupItem -Category 'DCS' -Label "Saved Games\$($d.Name)" -Token 'SAVEDGAMES' -Rel $d.Name -Source $full `
                             -XdFull $xdFull -Xf @('network.vault', '*.log', '*.dmp', '*.tmp')
        $opt = Join-Path $full 'Config\options.lua'
        $t = $d.LastWriteTime
        if (Test-Path -LiteralPath $opt) { $t = (Get-Item -LiteralPath $opt).LastWriteTime }
        $it.LastConfigWrite = $t.ToString('o')
        $it
    }
}

function Get-DcsInstallItems($installs) {
    foreach ($inst in @($installs)) {
        $ms = Join-Path $inst.Path 'Config\MonitorSetup'
        if (Test-Path -LiteralPath $ms) {
            # Restored without overwriting: only your own monitor-setup files are added, stock files stay untouched.
            New-BackupItem -Category 'DCSInstall' -Label "$($inst.Path)\Config\MonitorSetup" -Token 'DCSINSTALL' `
                           -Rel 'Config\MonitorSetup' -Source $ms -Mode 'NoOverwrite'
        }
    }
}

function Find-VendorItems($roots) {
    $fullRoots = @('APPDATA', 'LOCALAPPDATA', 'LOCALLOW', 'DOCUMENTS', 'PUBLICDOCS', 'PROGRAMDATA', 'SAVEDGAMES')
    $pfRoots   = @('PROGRAMFILES', 'PROGRAMFILESX86')
    $seen = @{}
    foreach ($tok in @($fullRoots + $pfRoots)) {
        $base = $roots[$tok]
        if (-not $base -or -not (Test-Path -LiteralPath $base)) { continue }
        foreach ($d in Get-ChildItem -LiteralPath $base -Directory -Force -ErrorAction SilentlyContinue) {
            if ($tok -eq 'SAVEDGAMES' -and $d.Name -match '^DCS(\..+)?$') { continue }
            $cat = Get-VendorCategory $d.Name
            if (-not $cat) { continue }
            if ($seen.ContainsKey($d.FullName)) { continue }
            $seen[$d.FullName] = 1
            $label = "%$tok%\$($d.Name)"
            if ($pfRoots -contains $tok) {
                New-BackupItem -Category $cat -Label "$label (config files only)" -Token $tok -Rel $d.Name -Source $d.FullName `
                               -Mode 'ConfigOnly' -XdNames ($ProgramFilesSkipDirs + $CacheDirs) -Include $ConfigPatterns -ProgramFiles $true
            } else {
                $xf = $JunkFiles
                # Keep exe/dll in Roaming AppData: Stream Deck plugins (DCS Interface etc.) live there.
                if ($tok -ne 'APPDATA') { $xf = $JunkFiles + $BinaryFiles }
                New-BackupItem -Category $cat -Label $label -Token $tok -Rel $d.Name -Source $d.FullName -XdNames $CacheDirs -Xf $xf
            }
        }
    }
}

function Get-CustomItems($roots) {
    $f = Join-Path $AppHome 'extra-paths.txt'
    if (-not (Test-Path -LiteralPath $f)) { return }
    foreach ($line in Get-Content -LiteralPath $f) {
        $l = $line.Trim()
        if (-not $l -or $l.StartsWith('#')) { continue }
        $p = Expand-TokenPath $l $roots
        if (-not (Test-Path -LiteralPath $p)) { Add-Warn "extra-paths.txt: not found, skipped: $l"; continue }
        $p = (Resolve-Path -LiteralPath $p).ProviderPath.TrimEnd('\')
        $tk = Get-TokenForPath $p $roots
        $kind = 'Dir'
        if (Test-Path -LiteralPath $p -PathType Leaf) { $kind = 'File' }
        New-BackupItem -Category 'Custom' -Label $p -Kind $kind -Token $tk.Token -Rel $tk.Rel -Source $p
    }
}

function Get-RegistryItems {
    foreach ($k in Get-ChildItem 'HKCU:\Software' -ErrorAction SilentlyContinue) {
        $n = $k.PSChildName
        if ($n -eq 'Eagle Dynamics') {
            New-BackupItem -Category 'DCS' -Label "HKCU\Software\$n (reference only)" -Kind 'Registry' -RegKey "HKCU\Software\$n" -Restore $false
            continue
        }
        $cat = Get-VendorCategory $n
        if ($cat) { New-BackupItem -Category $cat -Label "HKCU\Software\$n" -Kind 'Registry' -RegKey "HKCU\Software\$n" }
    }
    foreach ($sub in @('DirectInput', 'Joystick')) {
        if (Test-Path "$PrivProps\$sub") {
            $key = "HKCU\System\CurrentControlSet\Control\MediaProperties\PrivateProperties\$sub"
            New-BackupItem -Category 'WindowsCalibration' -Label $key -Kind 'Registry' -RegKey $key
        }
    }
}

function Get-AllItems($roots, $installs) {
    $items = @()
    $items += @(Get-DcsSavedGamesItems $roots)
    $items += @(Get-DcsInstallItems $installs)
    $items += @(Find-VendorItems $roots)
    $items += @(Get-CustomItems $roots)
    if (-not $NoRegistry) { $items += @(Get-RegistryItems) }
    return @($items | Where-Object { $_ -and (Test-Category $_.Category) })
}

function Get-TreeStats($it) {
    $files = 0; $bytes = [long]0
    if ($it.Kind -eq 'File') {
        $fi = Get-Item -LiteralPath $it.Source -ErrorAction SilentlyContinue
        if ($fi) { return @{ Files = 1; Bytes = $fi.Length } }
        return @{ Files = 0; Bytes = 0 }
    }
    $root = Get-Item -LiteralPath $it.Source -ErrorAction SilentlyContinue
    if (-not $root) { return @{ Files = 0; Bytes = 0 } }
    $stack = New-Object System.Collections.Stack
    $stack.Push($root)
    while ($stack.Count) {
        $d = $stack.Pop()
        try { $entries = $d.GetFileSystemInfos() } catch { continue }
        foreach ($e in $entries) {
            if ($e -is [System.IO.DirectoryInfo]) {
                if ($e.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { continue }
                if (Test-NameLike $e.Name $it.XdNames) { continue }
                if ($it.XdFull -contains $e.FullName) { continue }
                $stack.Push($e)
            } else {
                if (Test-NameLike $e.Name $it.Xf) { continue }
                if ($it.Include.Count -and -not (Test-NameLike $e.Name $it.Include)) { continue }
                $files++; $bytes += $e.Length
            }
        }
    }
    return @{ Files = $files; Bytes = $bytes }
}

function Show-Items($items) {
    $items | Sort-Object Category, Label | Format-Table -AutoSize `
        @{ n = 'Category'; e = { $_.Category } },
        @{ n = 'Item'; e = { $_.Label } },
        @{ n = 'Files'; e = { if ($_.Kind -eq 'Registry') { 'reg' } else { $_.Files } } },
        @{ n = 'Size'; e = { if ($_.Kind -eq 'Registry') { '' } else { Format-Size $_.Bytes } } } |
        Out-String -Width 250 | Write-Host
    $total = ($items | Where-Object { $_.Kind -ne 'Registry' } | Measure-Object -Property Bytes -Sum).Sum
    Write-Info ("Total: {0} items, {1}" -f $items.Count, (Format-Size ([double]$total)))
    foreach ($big in $items | Where-Object { $_.Bytes -gt 2GB }) {
        Write-Info ("Large: {0} is {1}. Use -Lean to skip Liveries/Mods if you can re-download them." -f $big.Label, (Format-Size $big.Bytes))
    }
}

# ---------------------------------------------------------------------------------------------
# Copy / registry / text helpers
# ---------------------------------------------------------------------------------------------
function Invoke-Robo {
    param([string]$Src, [string]$Dst, [string[]]$Files = @(), [string[]]$Xd = @(), [string[]]$Xf = @(),
          [string[]]$Extra = @(), [string]$Recurse = '/E')
    $a = @($Src.TrimEnd('\'), $Dst.TrimEnd('\')) + @($Files)
    if ($Recurse) { $a += $Recurse }
    $a += @('/R:1', '/W:1', '/NP', '/NFL', '/NDL', '/NJH', '/NJS', '/XJ', '/MT:8')
    if ($Xd.Count) { $a += '/XD'; $a += $Xd }
    if ($Xf.Count) { $a += '/XF'; $a += $Xf }
    $a += $Extra
    $out = & robocopy.exe @a 2>&1
    $code = $LASTEXITCODE
    if ($code -ge 8) {
        Add-Warn "Copy problems (robocopy code $code): $Src -> $Dst"
        $out | Where-Object { "$_".Trim() } | Select-Object -Last 6 | ForEach-Object { Write-Host "      $_" -ForegroundColor DarkYellow }
    }
    return $code
}

function Update-TextFile([string]$path, $rxPairs) {
    $bytes = [System.IO.File]::ReadAllBytes($path)
    if ($bytes.Length -eq 0) { return $false }
    $bom = 0
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        $enc = New-Object System.Text.UTF8Encoding($true); $bom = 3
    } elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
        $enc = New-Object System.Text.UnicodeEncoding($false, $true); $bom = 2
    } elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF) {
        $enc = New-Object System.Text.UnicodeEncoding($true, $true); $bom = 2
    } else {
        try {
            [void](New-Object System.Text.UTF8Encoding($false, $true)).GetString($bytes)
            $enc = New-Object System.Text.UTF8Encoding($false)
        } catch {
            $enc = [System.Text.Encoding]::GetEncoding(28591)   # byte-preserving fallback for ANSI files
        }
    }
    $text = $enc.GetString($bytes, $bom, $bytes.Length - $bom)
    $new = $text
    foreach ($p in $rxPairs) { $new = $p.Regex.Replace($new, $p.Replacement) }
    if ($new -ceq $text) { return $false }
    [System.IO.File]::WriteAllText($path, $new, $enc)
    return $true
}

function New-PathRegexPairs($pairs) {
    $out = @()
    $seen = @{}
    foreach ($p in @($pairs | Sort-Object { $_.Old.Length } -Descending)) {
        $o = "$($p.Old)".TrimEnd('\'); $n = "$($p.New)".TrimEnd('\')
        if (-not $o -or -not $n -or $o -eq $n) { continue }
        $variants = @(@($o, $n), @($o.Replace('\', '\\'), $n.Replace('\', '\\')), @($o.Replace('\', '/'), $n.Replace('\', '/')))
        foreach ($v in $variants) {
            if ($seen.ContainsKey($v[0])) { continue }
            $seen[$v[0]] = 1
            $out += [pscustomobject]@{
                Regex       = [regex]::new([regex]::Escape($v[0]) + '(?![\w.\-])', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
                Replacement = $v[1].Replace('$', '$$')
            }
        }
    }
    return $out
}

function Update-PathsInTree([string]$dir, $rxPairs) {
    $n = 0
    if (-not $rxPairs -or -not (Test-Path -LiteralPath $dir)) { return 0 }
    foreach ($f in [System.IO.Directory]::EnumerateFiles($dir, '*', 'AllDirectories')) {
        if ($TextExt -notcontains [System.IO.Path]::GetExtension($f).ToLower()) { continue }
        try {
            if ((New-Object System.IO.FileInfo($f)).Length -gt 20MB) { continue }
            if (Update-TextFile $f $rxPairs) { $n++ }
        } catch { Add-Warn "Could not re-map paths in $f : $($_.Exception.Message)" }
    }
    return $n
}

function New-WorkDir([string]$tag) {
    # Short work folder (C:\~SimBk\...) so deep Liveries/Mods paths stay below the 260-character limit.
    foreach ($base in @("$env:SystemDrive\~SimBk", (Join-Path $env:TEMP 'SimBk'))) {
        try {
            $d = Join-Path $base "$tag$((Get-Date).ToString('HHmmss'))"
            [void][System.IO.Directory]::CreateDirectory($d)
            return $d
        } catch { }
    }
    throw 'Could not create a work folder.'
}

function Remove-WorkDir([string]$dir) {
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    $parent = Split-Path $dir -Parent
    if ((Split-Path $parent -Leaf) -in '~SimBk', 'SimBk' -and -not (Get-ChildItem -LiteralPath $parent -Force -ErrorAction SilentlyContinue)) {
        Remove-Item -LiteralPath $parent -Force -ErrorAction SilentlyContinue
    }
}

function Compress-Tree([string]$dir, [string]$zip) {
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $root = (Resolve-Path -LiteralPath $dir).ProviderPath.TrimEnd('\')
    $fs = [System.IO.File]::Open($zip, [System.IO.FileMode]::CreateNew)
    $za = New-Object System.IO.Compression.ZipArchive($fs, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($f in [System.IO.Directory]::EnumerateFiles($root, '*', 'AllDirectories')) {
            $name = $f.Substring($root.Length + 1).Replace('\', '/')
            [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($za, $f, $name, [System.IO.Compression.CompressionLevel]::Fastest)
        }
    } finally { $za.Dispose(); $fs.Dispose() }
}

function Save-Overwritten([string]$staged, [string]$target, [string]$safety) {
    $n = 0
    if (-not (Test-Path -LiteralPath $target)) { return 0 }
    foreach ($f in [System.IO.Directory]::EnumerateFiles($staged, '*', 'AllDirectories')) {
        $rel = $f.Substring($staged.Length).TrimStart('\')
        $t = Join-Path $target $rel
        try {
            if ([System.IO.File]::Exists($t)) {
                $s = Join-Path $safety $rel
                [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($s))
                [System.IO.File]::Copy($t, $s, $true)
                $n++
            }
        } catch { }
    }
    return $n
}

# ---------------------------------------------------------------------------------------------
# DCS device IDs
# ---------------------------------------------------------------------------------------------
function Format-DcsGuid([guid]$g) {
    # DCS writes device GUIDs like {DFB5CF00-3EC4-11ea-8001-444553540000}
    $p = $g.ToString('D').Split('-')
    return ('{0}-{1}-{2}-{3}-{4}' -f $p[0].ToUpper(), $p[1].ToUpper(), $p[2].ToLower(), $p[3].ToUpper(), $p[4].ToUpper())
}

function Get-DirectInputGuidMap {
    $base = "$PrivProps\DirectInput"
    $oem  = "$PrivProps\Joystick\OEM"
    if (-not (Test-Path $base)) { return }
    foreach ($dev in Get-ChildItem $base -ErrorAction SilentlyContinue) {
        $calRoot = Join-Path $dev.PSPath 'Calibration'
        if (-not (Test-Path -LiteralPath $calRoot)) { continue }
        $oemName = $null
        $op = Join-Path $oem $dev.PSChildName
        if (Test-Path -LiteralPath $op) { $oemName = (Get-ItemProperty -LiteralPath $op -ErrorAction SilentlyContinue).OEMName }
        foreach ($cal in Get-ChildItem -LiteralPath $calRoot -ErrorAction SilentlyContinue) {
            $v = (Get-ItemProperty -LiteralPath $cal.PSPath -ErrorAction SilentlyContinue).GUID
            if ($v -is [byte[]] -and $v.Length -eq 16) {
                [pscustomobject]@{ Key = $dev.PSChildName; Index = $cal.PSChildName; Guid = (Format-DcsGuid ([guid]::new($v))); OemName = $oemName }
            }
        }
    }
}

function Get-DcsInputInventory([string]$sgDcs) {
    $inp = Join-Path $sgDcs 'Config\Input'
    if (-not (Test-Path -LiteralPath $inp)) { return }
    $rx = "^(?<dev>.+?) \{(?<guid>$GuidRx)\}(?<rest>.*)$"
    foreach ($f in Get-ChildItem -LiteralPath $inp -Recurse -File -ErrorAction SilentlyContinue) {
        $m = [regex]::Match($f.Name, $rx)
        if ($m.Success) {
            [pscustomobject]@{ Name = $m.Groups['dev'].Value; Guid = $m.Groups['guid'].Value; File = $f.FullName; Time = $f.LastWriteTime }
        }
    }
}

function Get-DcsLogDevices([string]$sgDcs) {
    $res = [ordered]@{}
    foreach ($ln in @('dcs.log', 'dcs.log.old')) {
        $f = Join-Path $sgDcs "Logs\$ln"
        if (-not (Test-Path -LiteralPath $f)) { continue }
        $text = Get-Content -LiteralPath $f -Raw -ErrorAction SilentlyContinue
        if (-not $text) { continue }
        foreach ($m in [regex]::Matches($text, "\[([^\[\]\r\n{}]+?) \{($GuidRx)\}\]")) {
            $g = $m.Groups[2].Value
            if (-not $res.Contains($g.ToLower())) { $res[$g.ToLower()] = [pscustomobject]@{ Name = $m.Groups[1].Value.Trim(); Guid = $g } }
        }
        foreach ($line in ($text -split "`r?`n")) {
            if ($line -notmatch 'INPUT' -or $line -notmatch "\{$GuidRx\}") { continue }
            $m = [regex]::Match($line, "(?:created\s+|:\s+)([^\r\n:{}\[\]]+?) \{($GuidRx)\}")
            if ($m.Success) {
                $g = $m.Groups[2].Value
                if (-not $res.Contains($g.ToLower())) { $res[$g.ToLower()] = [pscustomobject]@{ Name = $m.Groups[1].Value.Trim(); Guid = $g } }
            }
        }
    }
    return @($res.Values)
}

function Invoke-FixGuids([string]$SgDcs, $OldRegMap) {
    Write-Head "DCS controller IDs: $SgDcs"
    $inv = @(Get-DcsInputInventory $SgDcs)
    if (-not $inv.Count) { Write-Info 'No device-specific binding files found - nothing to do.'; return }
    $logDev = @(Get-DcsLogDevices $SgDcs)
    $regDev = @(Get-DirectInputGuidMap)
    if (-not $logDev.Count -and -not $regDev.Count) {
        Add-Warn 'This PC has no device list yet. Plug in all controllers, start DCS once to the main menu, quit, then run "4 - Fix DCS device IDs.cmd".'
        return
    }
    if ($logDev.Count) {
        $pool = $logDev
        Write-Info "Devices DCS sees on this PC (from dcs.log): $($logDev.Count)"
    } else {
        $pool = @($regDev | ForEach-Object { [pscustomobject]@{ Name = $_.OemName; Guid = $_.Guid } })
        Write-Info 'No dcs.log yet - matching via the Windows DirectInput registry (less reliable).'
        Write-Info 'Best result: start DCS once to the main menu, quit, then run "4 - Fix DCS device IDs.cmd" again.'
    }
    $known = @{}
    foreach ($d in $logDev) { $known[$d.Guid.ToLower()] = 1 }
    foreach ($d in $regDev) { $known[$d.Guid.ToLower()] = 1 }

    $map = @{}
    $unresolved = @()
    foreach ($g in ($inv | Group-Object { $_.Guid.ToLower() })) {
        $old = $g.Group[0]
        $ol = $old.Guid.ToLower()
        if ($known.ContainsKey($ol)) { continue }
        $name = $old.Name
        $cands = @($pool | Where-Object { $_.Name -and $_.Name -eq $name })
        $viaReg = $null
        $oldReg = @($OldRegMap | Where-Object { $_ -and $_.Guid -and $_.Guid.ToLower() -eq $ol }) | Select-Object -First 1
        if ($oldReg) { $viaReg = $regDev | Where-Object { $_.Key -eq $oldReg.Key -and "$($_.Index)" -eq "$($oldReg.Index)" } | Select-Object -First 1 }
        $new = $null; $how = ''
        if ($cands.Count -eq 1) {
            $new = $cands[0].Guid; $how = 'same name'
        } elseif ($cands.Count -gt 1 -and $viaReg) {
            $c = $cands | Where-Object { $_.Guid.ToLower() -eq $viaReg.Guid.ToLower() } | Select-Object -First 1
            if ($c) { $new = $c.Guid; $how = 'name + USB id' }
        } elseif ($cands.Count -eq 0 -and $viaReg) {
            $new = $viaReg.Guid; $how = 'USB id'
        }
        if ($new) {
            $map[$ol] = [pscustomobject]@{ Name = $name; Old = $old.Guid; New = $new; How = $how; Files = $g.Count }
        } elseif ($cands.Count -gt 1) {
            $unresolved += "$name {$($old.Guid)} - several identical devices, cannot tell which"
        } else {
            $unresolved += "$name {$($old.Guid)} - device not seen on this PC"
        }
    }
    if (-not $map.Count) {
        Write-Good 'All binding files already match devices on this PC (or none could be matched).'
    } else {
        Write-Info 'Re-map:'
        foreach ($e in $map.Values | Sort-Object Name) { Write-Info ("  {0}: {{{1}}} -> {{{2}}}  ({3} files, by {4})" -f $e.Name, $e.Old, $e.New, $e.Files, $e.How) }
    }
    foreach ($u in $unresolved) { Write-Info "  left as is: $u" }
    if (-not $map.Count -or $DryRun) { return }
    if (-not (Confirm-Step 'Apply these device-ID changes?')) { return }

    $inp = Join-Path $SgDcs 'Config\Input'
    $safety = Join-Path $SgDcs "_SimBackup\Input_$Stamp"
    [void](Invoke-Robo $inp $safety)
    Write-Info "Previous Input folder saved to $safety"

    $renamed = @{}
    $count = 0
    foreach ($f in $inv) {
        $k = $f.Guid.ToLower()
        if (-not $map.ContainsKey($k)) { continue }
        $leaf = Split-Path $f.File -Leaf
        $newLeaf = $leaf -ireplace [regex]::Escape($f.Guid), $map[$k].New
        $target = Join-Path (Split-Path $f.File -Parent) $newLeaf
        try {
            if (Test-Path -LiteralPath $target) {
                if ($renamed.ContainsKey($target.ToLower())) {
                    # Two old IDs of the same device (stale files from earlier installs): keep the newest.
                    if ((Get-Item -LiteralPath $target).LastWriteTime -ge $f.Time) { Remove-Item -LiteralPath $f.File -Force -ErrorAction Stop; continue }
                }
                # Otherwise the existing file was created on this PC; the restored bindings win (it is in the safety copy).
                Remove-Item -LiteralPath $target -Force -ErrorAction Stop
            }
            Move-Item -LiteralPath $f.File -Destination $target -ErrorAction Stop
            $renamed[$target.ToLower()] = 1
            $count++
        } catch { Add-Warn "Could not rename $($f.File): $($_.Exception.Message)" }
    }
    $pairs = @($map.Values | ForEach-Object {
        [pscustomobject]@{ Regex = [regex]::new([regex]::Escape($_.Old), [System.Text.RegularExpressions.RegexOptions]::IgnoreCase); Replacement = $_.New } })
    $edited = 0
    $cfg = Join-Path $SgDcs 'Config'
    foreach ($f in [System.IO.Directory]::EnumerateFiles($cfg, '*.lua', 'AllDirectories')) {
        try { if (Update-TextFile $f $pairs) { $edited++ } } catch { }
    }
    Write-Good "Renamed $count binding files, updated device references in $edited other files."
}

# ---------------------------------------------------------------------------------------------
# Apps that must be closed before a restore
# ---------------------------------------------------------------------------------------------
function Stop-SimApps {
    $namePat = '^(DCS|DCS_server|DCS_updater|StreamDeck|TrackIR5|TrackIR|MOZA.*|VPforce.*|.*TelemFFB.*|VPC.*|TARGETGUI|ThrustMapper|OpenKneeboard.*|Tacview.*|SR-ClientRadio|VoiceAttack|JoystickGremlin.*|joystick_gremlin.*)$'
    $pathPat = '\\(MOZA|Gudsen|VPforce|TelemFFB|VIRPIL|VPC Software|NaturalPoint|Thrustmaster|Elgato\\StreamDeck|Eagle Dynamics|DCS World)'
    $procs = @(Get-Process -ErrorAction SilentlyContinue | Where-Object {
        $pp = $null
        try { $pp = $_.Path } catch { }
        $_.Id -ne $PID -and ($_.ProcessName -match $namePat -or ($pp -and $pp -match $pathPat))
    })
    if (-not $procs.Count) { return }
    Write-Head 'These apps are running and would overwrite restored settings when they exit'
    foreach ($p in $procs) { Write-Info "$($p.ProcessName) (pid $($p.Id))" }
    if (-not (Confirm-Step 'Close them now?')) { Add-Warn 'Apps left running - they may overwrite restored settings when they exit.'; return }
    foreach ($p in $procs) { try { [void]$p.CloseMainWindow() } catch { } }
    Start-Sleep -Seconds 5
    foreach ($p in $procs) {
        try {
            $p.Refresh()
            if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction Stop }
        } catch { Add-Warn "Could not close $($p.ProcessName): $($_.Exception.Message) (close it by hand)" }
    }
}

# ---------------------------------------------------------------------------------------------
# Scan / Backup
# ---------------------------------------------------------------------------------------------
function Get-DefaultDestination { if ($Destination) { return $Destination } return (Join-Path $AppHome 'Backups') }

function Show-Environment($roots, $installs) {
    Write-Head 'This PC'
    foreach ($k in $roots.Keys) { if ($roots[$k]) { Write-Info ("{0,-16} {1}" -f $k, $roots[$k]) } }
    $installs = @($installs)
    if (-not $installs.Count) { Write-Info 'DCS install: not found in registry (use -DcsInstallPath to point at it)' }
    foreach ($i in $installs) { Write-Info "DCS install: $($i.Path)  (Saved Games\$($i.SavedGamesName))" }
}

function Get-Inventory($roots, $installs) {
    $items = Get-AllItems $roots $installs
    foreach ($it in $items) {
        if ($it.Kind -ne 'Registry') { $s = Get-TreeStats $it; $it.Files = $s.Files; $it.Bytes = [long]$s.Bytes }
    }
    return $items
}

function Get-DeviceInventory($items) {
    $list = @()
    foreach ($it in @($items | Where-Object { $_.Category -eq 'DCS' -and $_.Kind -eq 'Dir' })) {
        foreach ($g in @(Get-DcsInputInventory $it.Source) | Group-Object { "$($_.Name)|$($_.Guid.ToLower())" }) {
            $list += [pscustomobject]@{ SavedGames = $it.Rel; Name = $g.Group[0].Name; Guid = $g.Group[0].Guid; Files = $g.Count }
        }
    }
    return $list
}

function Invoke-Scan {
    $installs = @(Get-DcsInstalls)
    $roots = Get-Roots (Select-DcsInstall $installs -NoPrompt)
    Show-Environment $roots $installs
    Write-Head 'Would be backed up'
    $items = @(Get-Inventory $roots $installs)
    Show-Items $items
    $dev = @(Get-DeviceInventory $items)
    if ($dev.Count) {
        Write-Head 'DCS controller binding sets'
        $dev | Sort-Object SavedGames, Name | Format-Table -AutoSize SavedGames, Name, Guid, Files | Out-String -Width 250 | Write-Host
    }
}

function Invoke-Backup {
    $dest = Get-DefaultDestination
    [void][System.IO.Directory]::CreateDirectory($dest)
    $installs = @(Get-DcsInstalls)
    $roots = Get-Roots (Select-DcsInstall $installs -NoPrompt)
    Show-Environment $roots $installs
    Write-Head 'Backing up'
    $items = @(Get-Inventory $roots $installs)
    Show-Items $items
    if (-not $items.Count) { throw 'Nothing found to back up.' }

    $name = "SimBackup_$($env:COMPUTERNAME)_$Stamp"
    if ($NoZip) { $stage = Join-Path $dest $name } else { $stage = New-WorkDir 'b' }
    $stageItems = Join-Path $stage 'items'
    $stageReg   = Join-Path $stage 'registry'
    [void][System.IO.Directory]::CreateDirectory($stageItems)
    [void][System.IO.Directory]::CreateDirectory($stageReg)

    foreach ($it in $items) {
        Write-Host ("  {0,-12} {1}" -f $it.Category, $it.Label)
        try {
            switch ($it.Kind) {
                'Registry' {
                    $null = & reg.exe export $it.RegKey (Join-Path $stageReg "$($it.Id).reg") /y 2>&1
                    if ($LASTEXITCODE -ne 0) { Add-Warn "Registry export failed: $($it.RegKey)" }
                }
                'File' {
                    $dst = Join-Path $stageItems $it.Id
                    [void](Invoke-Robo (Split-Path $it.Source -Parent) $dst -Files @(Split-Path $it.Source -Leaf) -Recurse '')
                }
                default {
                    $dst = Join-Path $stageItems $it.Id
                    if ($it.Mode -eq 'ConfigOnly') {
                        [void](Invoke-Robo $it.Source $dst -Files $it.Include -Xd $it.XdNames -Xf $it.Xf -Extra @('/MAX:5242880') -Recurse '/S')
                    } else {
                        [void](Invoke-Robo $it.Source $dst -Xd (@($it.XdNames) + @($it.XdFull)) -Xf $it.Xf)
                    }
                }
            }
        } catch { Add-Warn "Failed: $($it.Label): $($_.Exception.Message)" }
    }

    $manifest = [ordered]@{
        Tool               = $ToolName
        ToolVersion        = $ToolVersion
        Created            = (Get-Date).ToString('s')
        Computer           = $env:COMPUTERNAME
        Roots              = $roots
        DcsInstalls        = @($installs | ForEach-Object { [ordered]@{ Path = $_.Path; SavedGamesName = $_.SavedGamesName } })
        Options            = [ordered]@{ Lean = [bool]$Lean; IncludeTracks = [bool]$IncludeTracks; IncludeScreenshots = [bool]$IncludeScreenshots }
        Items              = @($items | Select-Object Id, Category, Label, Kind, Token, Rel, Source, Mode, Restore, ProgramFiles, RegKey, Files, Bytes, LastConfigWrite)
        DirectInputDevices = @(Get-DirectInputGuidMap)
        DcsDevices         = @(Get-DeviceInventory $items)
    }
    $manifest | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $stage 'manifest.json') -Encoding UTF8

    # Ship the tool inside every backup so a fresh PC needs nothing else.
    $toolDir = Join-Path $stage '_tool'
    [void][System.IO.Directory]::CreateDirectory($toolDir)
    Get-ChildItem -LiteralPath $ScriptDir -File | Where-Object { $_.Extension -in '.ps1', '.cmd', '.md' } |
        ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $toolDir }
    $assets = Join-Path $ScriptDir 'assets'
    if (Test-Path -LiteralPath $assets) { Copy-Item -LiteralPath $assets -Destination $toolDir -Recurse }
    foreach ($xp in @((Join-Path $AppHome 'extra-paths.txt'), (Join-Path $ScriptDir 'extra-paths.txt'))) {
        if (Test-Path -LiteralPath $xp) { Copy-Item -LiteralPath $xp -Destination $toolDir; break }
    }

    $readme = @(
        "SimBackup $ToolVersion - backup of $($env:COMPUTERNAME), $(Get-Date -Format 'yyyy-MM-dd HH:mm')",
        '',
        'To restore on a new PC: copy the _tool folder out of this zip, double-click SimBackup.cmd and pick this zip on the Restore page.',
        '',
        'Contents:'
    ) + @($items | Sort-Object Category, Label | ForEach-Object { "  [{0}] {1}" -f $_.Category, $_.Label })
    Set-Content -LiteralPath (Join-Path $stage 'README.txt') -Value $readme -Encoding UTF8

    if ($NoZip) {
        Write-Good "Backup written to $stage"
    } else {
        $zip = Join-Path $dest "$name.zip"
        Write-Info 'Compressing...'
        try {
            Compress-Tree $stage $zip
            Remove-WorkDir $stage
            Write-Good ("Backup written to {0} ({1})" -f $zip, (Format-Size (Get-Item -LiteralPath $zip).Length))
        } catch {
            Add-Warn "Zipping failed ($($_.Exception.Message)). The unzipped backup is kept in $stage - restore works from that folder too."
        }
    }

    if ($KeepLast -gt 0) {
        $old = @(Get-ChildItem -LiteralPath $dest -Filter 'SimBackup_*.zip' -File | Sort-Object LastWriteTime -Descending | Select-Object -Skip $KeepLast)
        foreach ($o in $old) { Remove-Item -LiteralPath $o.FullName -Force; Write-Info "Removed old backup $($o.Name)" }
    }
}

# ---------------------------------------------------------------------------------------------
# Restore
# ---------------------------------------------------------------------------------------------
function Resolve-BackupSource {
    if ($BackupFile) {
        if (-not (Test-Path -LiteralPath $BackupFile)) { throw "Backup not found: $BackupFile" }
        return (Resolve-Path -LiteralPath $BackupFile).ProviderPath
    }
    $dir = Get-DefaultDestination
    try {
        Add-Type -AssemblyName System.Windows.Forms
        $owner = New-Object System.Windows.Forms.Form -Property @{ TopMost = $true }
        $dlg = New-Object System.Windows.Forms.OpenFileDialog
        $dlg.Title = 'Choose a SimBackup zip (or manifest.json of an unzipped backup)'
        $dlg.Filter = 'SimBackup (*.zip;manifest.json)|*.zip;manifest.json|All files (*.*)|*.*'
        if (Test-Path -LiteralPath $dir) { $dlg.InitialDirectory = $dir }
        if ($dlg.ShowDialog($owner) -eq [System.Windows.Forms.DialogResult]::OK) { return $dlg.FileName }
        throw 'No backup selected.'
    } catch {
        if ($_.Exception.Message -eq 'No backup selected.') { throw }
        $p = Read-Host 'Path to the backup zip'
        if (-not $p -or -not (Test-Path -LiteralPath $p)) { throw 'No backup selected.' }
        return $p
    }
}

function Read-ZipManifest([string]$zip) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $z = [System.IO.Compression.ZipFile]::OpenRead($zip)
    try {
        $e = $z.GetEntry('manifest.json')
        if (-not $e) { return $null }
        $sr = New-Object System.IO.StreamReader($e.Open())
        try { return ($sr.ReadToEnd() | ConvertFrom-Json) } finally { $sr.Dispose() }
    } finally { $z.Dispose() }
}

function Invoke-Restore {
    $src = Resolve-BackupSource
    $extracted = $false
    if ((Split-Path $src -Leaf) -ieq 'manifest.json') { $src = Split-Path $src -Parent }
    if (Test-Path -LiteralPath $src -PathType Container) {
        $work = $src
    } else {
        $work = New-WorkDir 'r'
        Write-Info "Unpacking $src ..."
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::ExtractToDirectory($src, $work)
        $extracted = $true
    }
    try {
        $mf = Join-Path $work 'manifest.json'
        if (-not (Test-Path -LiteralPath $mf)) { throw "Not a SimBackup backup (no manifest.json): $src" }
        $m = Get-Content -LiteralPath $mf -Raw -Encoding UTF8 | ConvertFrom-Json
        Write-Head "Backup of $($m.Computer), made $($m.Created) (SimBackup $($m.ToolVersion))"

        $installs = @(Get-DcsInstalls)
        $inst = Select-DcsInstall $installs
        $roots = Get-Roots $inst
        Show-Environment $roots $installs

        # Saved Games folder name: map the main DCS folder of the backup onto the one this DCS install uses.
        $nameMap = @{}
        $dcsItems = @($m.Items | Where-Object { $_.Category -eq 'DCS' -and $_.Kind -eq 'Dir' })
        $targetName = $null
        if ($DcsSavedGamesName) { $targetName = $DcsSavedGamesName } elseif ($inst) { $targetName = $inst.SavedGamesName }
        if ($dcsItems.Count -and $targetName -and -not ($dcsItems | Where-Object { $_.Rel -eq $targetName })) {
            $primary = $dcsItems | Sort-Object { [datetime]$_.LastConfigWrite } -Descending | Select-Object -First 1
            $nameMap[$primary.Rel] = $targetName
            Write-Info "Saved Games\$($primary.Rel) will be restored as Saved Games\$targetName (the folder this DCS install uses)."
        }

        $plan = @()
        foreach ($it in $m.Items) {
            if (-not (Test-Category $it.Category)) { continue }
            $p = [pscustomobject]@{ Item = $it; Target = $null; Action = 'restore'; Note = '' }
            if ($it.Kind -eq 'Registry') {
                $p.Target = $it.RegKey
                if ($NoRegistry) { $p.Action = 'skip'; $p.Note = '-NoRegistry' }
                elseif (-not $it.Restore) { $p.Action = 'skip'; $p.Note = 'kept for reference only' }
                elseif ($it.Category -eq 'WindowsCalibration' -and -not $RestoreWindowsCalibration) { $p.Action = 'skip'; $p.Note = 'opt-in: -RestoreWindowsCalibration' }
            } else {
                $rel = $it.Rel
                if ($it.Category -eq 'DCS' -and $nameMap.ContainsKey($rel)) { $rel = $nameMap[$rel] }
                $t = $null
                if ($it.Token -eq 'ABS') {
                    $t = $rel
                    $drive = [System.IO.Path]::GetPathRoot($t)
                    if (-not (Test-Path -LiteralPath $drive)) { $p.Action = 'skip'; $p.Note = "drive $drive not present" }
                } else {
                    $r = $roots[$it.Token]
                    if (-not $r) {
                        $p.Action = 'skip'
                        if ($it.Token -eq 'DCSINSTALL') { $p.Note = 'DCS install not found (install DCS or use -DcsInstallPath)' } else { $p.Note = "no $($it.Token) on this PC" }
                    } else { $t = Join-Path $r $rel }
                }
                if ($it.ProgramFiles -and $p.Action -eq 'restore') {
                    if (-not $IncludeProgramFiles) { $p.Action = 'skip'; $p.Note = 'Program Files config: opt-in -IncludeProgramFiles' }
                    elseif (-not (Test-Path -LiteralPath $t)) { $p.Action = 'skip'; $p.Note = 'app not installed yet' }
                }
                $p.Target = $t
            }
            $plan += $p
        }

        Write-Head 'Restore plan'
        $plan | Sort-Object { $_.Item.Category }, { $_.Item.Label } | Format-Table -AutoSize `
            @{ n = 'Category'; e = { $_.Item.Category } },
            @{ n = 'Action'; e = { $_.Action } },
            @{ n = 'To'; e = { if ($_.Action -eq 'restore') { $_.Target } else { $_.Note } } } |
            Out-String -Width 250 | Write-Host
        $todo = @($plan | Where-Object { $_.Action -eq 'restore' })
        if (-not $todo.Count) { Write-Info 'Nothing to restore.'; return }
        if ($DryRun) { Write-Info 'Dry run - nothing changed.'; return }
        if (-not (Confirm-Step "Restore $($todo.Count) items onto this PC?")) { Write-Info 'Cancelled.'; return }

        Stop-SimApps

        # Re-map absolute paths of the old PC to this PC inside the restored config files.
        $pairs = @()
        foreach ($tok in @($roots.Keys)) {
            $old = $m.Roots.$tok
            $new = $roots[$tok]
            if ($old -and $new) { $pairs += @{ Old = $old; New = $new } }
        }
        foreach ($k in $nameMap.Keys) {
            $pairs += @{ Old = (Join-Path $m.Roots.SAVEDGAMES $k); New = (Join-Path $roots.SAVEDGAMES $nameMap[$k]) }
        }
        $rx = @(New-PathRegexPairs $pairs)
        if ($rx.Count) {
            Write-Head 'Re-mapping paths of the old PC'
            foreach ($pr in $pairs | Where-Object { "$($_.Old)".TrimEnd('\') -ne "$($_.New)".TrimEnd('\') }) { Write-Info "$($pr.Old) -> $($pr.New)" }
            $changed = 0
            foreach ($p in $todo) {
                if ($p.Item.Kind -eq 'Registry') {
                    $rf = Join-Path $work "registry\$($p.Item.Id).reg"
                    if ((Test-Path -LiteralPath $rf) -and (Update-TextFile $rf $rx)) { $changed++ }
                } else {
                    $changed += Update-PathsInTree (Join-Path $work "items\$($p.Item.Id)") $rx
                }
            }
            Write-Good "Updated paths in $changed files."
        }

        $safety = Join-Path $env:LOCALAPPDATA "SimBackup\PreRestore_$Stamp"
        Write-Head 'Restoring'
        $saved = 0
        foreach ($p in $todo) {
            $it = $p.Item
            try {
                if ($it.Kind -eq 'Registry') {
                    $rf = Join-Path $work "registry\$($it.Id).reg"
                    if (-not (Test-Path -LiteralPath $rf)) { Add-Warn "Missing registry export for $($it.Label)"; continue }
                    $null = & reg.exe query $it.RegKey 2>&1
                    if ($LASTEXITCODE -eq 0) {
                        [void][System.IO.Directory]::CreateDirectory($safety)
                        $null = & reg.exe export $it.RegKey (Join-Path $safety "$($it.Id).reg") /y 2>&1
                    }
                    $null = & reg.exe import $rf 2>&1
                    if ($LASTEXITCODE -ne 0) { Add-Warn "Registry import failed: $($it.RegKey)" } else { Write-Good $it.Label }
                    continue
                }
                $staged = Join-Path $work "items\$($it.Id)"
                if (-not (Test-Path -LiteralPath $staged)) { Write-Info "(empty) $($it.Label)"; continue }
                if ($it.Kind -eq 'File') {
                    $tdir = Split-Path $p.Target -Parent
                    $leaf = Split-Path $p.Target -Leaf
                    $saved += Save-Overwritten $staged $tdir (Join-Path $safety $it.Id)
                    $code = Invoke-Robo $staged $tdir -Files @($leaf) -Recurse ''
                } else {
                    $extra = @()
                    if ($it.Mode -eq 'NoOverwrite') { $extra = @('/XC', '/XN', '/XO') }
                    else { $saved += Save-Overwritten $staged $p.Target (Join-Path $safety $it.Id) }
                    $code = Invoke-Robo $staged $p.Target -Extra $extra
                }
                if ($code -lt 8) { Write-Good "$($it.Label) -> $($p.Target)" }
                elseif ($it.ProgramFiles) { Add-Warn "Program Files needs admin rights: run the restore as administrator for $($it.Label)" }
            } catch { Add-Warn "Failed: $($it.Label): $($_.Exception.Message)" }
        }
        if ($saved) { Write-Info "$saved existing files that were overwritten are saved in $safety" }

        foreach ($p in $todo | Where-Object { $_.Item.Category -eq 'DCS' -and $_.Item.Kind -eq 'Dir' }) {
            Invoke-FixGuids $p.Target @($m.DirectInputDevices)
        }

        Write-Head 'Next steps'
        Write-Info '1. Plug in all controllers. If DCS has not run on this PC yet: start it once to the main menu, quit,'
        Write-Info '   then run "4 - Fix DCS device IDs.cmd" so your bindings follow the new device IDs.'
        Write-Info '2. Start Stream Deck, MOZA Cockpit, VPforce/TelemFFB, VPC, TrackIR and check your profiles.'
        Write-Info '3. Device-side settings (Virpil / Rhino / MOZA base firmware profiles) live on the device itself;'
        Write-Info '   re-import your exported profile files from the restored folders only if a device was reset.'
        if ($plan | Where-Object { $_.Item.ProgramFiles -and $_.Action -eq 'skip' }) {
            Write-Info '4. Config files from Program Files were not restored. Once the apps are installed you can run:'
            Write-Info '   SimBackup.ps1 -Mode Restore -IncludeProgramFiles -Only <Category>   (as administrator)'
        }
    } finally {
        if ($extracted) { Remove-WorkDir $work }
    }
}

function Invoke-FixGuidsMode {
    $installs = @(Get-DcsInstalls)
    $inst = Select-DcsInstall $installs
    $roots = Get-Roots $inst
    $oldReg = @()
    $zip = $BackupFile
    if (-not $zip) {
        $zip = Get-ChildItem -LiteralPath (Get-DefaultDestination) -Filter 'SimBackup_*.zip' -File -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1 -ExpandProperty FullName
    }
    if ($zip -and (Test-Path -LiteralPath $zip -PathType Leaf)) {
        try {
            $m = Read-ZipManifest $zip
            if ($m) { $oldReg = @($m.DirectInputDevices); Write-Info "Using USB device IDs recorded in $(Split-Path $zip -Leaf)" }
        } catch { }
    }
    $names = @()
    if ($DcsSavedGamesName) { $names = @($DcsSavedGamesName) }
    else {
        $names = @(Get-ChildItem -LiteralPath $roots.SAVEDGAMES -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^DCS(\..+)?$' -and (Test-Path -LiteralPath (Join-Path $_.FullName 'Config\Input')) } |
            ForEach-Object { $_.Name })
    }
    if (-not $names.Count) { Write-Info "No Saved Games\DCS*\Config\Input folder found in $($roots.SAVEDGAMES)."; return }
    foreach ($n in $names) { Invoke-FixGuids (Join-Path $roots.SAVEDGAMES $n) $oldReg }
}

# ---------------------------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------------------------
if ($Mode -eq 'Detect') {
    # Machine-readable info for the GUI.
    [pscustomobject]@{
        Version            = $ToolVersion
        Installs           = @(Get-DcsInstalls)
        SavedGames         = (Get-SavedGamesPath)
        DefaultDestination = (Join-Path $AppHome 'Backups')
    } | ConvertTo-Json -Compress -Depth 4
    exit 0
}

Write-Host "$ToolName $ToolVersion - $Mode" -ForegroundColor Cyan
$exitCode = 0
try {
    switch ($Mode) {
        'Scan'     { Invoke-Scan }
        'Backup'   { Invoke-Backup }
        'Restore'  { Invoke-Restore }
        'FixGuids' { Invoke-FixGuidsMode }
    }
} catch {
    Write-Host ''
    Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
    $exitCode = 1
}
if ($script:Warnings.Count) {
    Write-Head "$($script:Warnings.Count) warning(s)"
    foreach ($w in $script:Warnings) { Write-Host "  - $w" -ForegroundColor Yellow }
}
exit $exitCode
