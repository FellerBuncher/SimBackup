#Requires -Version 5.1
<#
.SYNOPSIS
    SimBackup GUI - Windows front end for SimBackup.ps1. Start it with "SimBackup.cmd".
    All work is done by SimBackup.ps1; this window builds the command, streams its output
    and asks for confirmation before anything is changed.
#>
$ErrorActionPreference = 'Continue'
$GuiPath      = $MyInvocation.MyCommand.Path
$ScriptDir    = Split-Path -Parent $GuiPath
$Engine       = Join-Path $ScriptDir 'SimBackup.ps1'
$PsExe        = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$SettingsFile = Join-Path $env:APPDATA 'SimBackup\gui.json'
$AppHome      = $ScriptDir   # Backups\ and extra-paths.txt live here (SIMBACKUP_HOME can override)
if ($env:SIMBACKUP_HOME -and (Test-Path -LiteralPath $env:SIMBACKUP_HOME)) { $AppHome = $env:SIMBACKUP_HOME.TrimEnd('\') }
$LogoFile     = Join-Path $ScriptDir 'assets\logo.png'
$IconFile     = Join-Path $ScriptDir 'assets\icon.ico'

$Categories = @('DCS', 'DCSInstall', 'MOZA', 'VPforce', 'TelemFFB', 'Virpil', 'TrackIR', 'Thrustmaster',
                'StreamDeck', 'Extras', 'Custom', 'WindowsCalibration')
$CategoryText = @{
    DCS = 'DCS (Saved Games)'; DCSInstall = 'DCS install monitor setups'; MOZA = 'MOZA Cockpit'
    VPforce = 'VPforce Rhino'; TelemFFB = 'TelemFFB'; Virpil = 'Virpil VPC'; TrackIR = 'TrackIR 5'
    Thrustmaster = 'Thrustmaster'; StreamDeck = 'Stream Deck'; Extras = 'Extras (SRS, Tacview, ...)'
    Custom = 'extra-paths.txt'; WindowsCalibration = 'Windows calibration'
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
try {
    Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class SbNative { [DllImport("user32.dll")] public static extern bool SetProcessDPIAware(); [DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string id); }'
} catch { }
try { [void][SbNative]::SetProcessDPIAware() } catch { }
# Own taskbar identity, so the window groups as SimBackup with its own icon instead of under PowerShell.
try { [void][SbNative]::SetCurrentProcessExplicitAppUserModelID('SimBackup.DCS') } catch { }
[System.Windows.Forms.Application]::EnableVisualStyles()

# ---------------------------------------------------------------------------------------------
# Look
# ---------------------------------------------------------------------------------------------
function Get-Color([string]$hex) { [System.Drawing.ColorTranslator]::FromHtml($hex) }
$C = @{
    Header      = Get-Color '#121821'
    HeaderMuted = Get-Color '#8C99AD'
    Side        = Get-Color '#1A212D'
    SideHover   = Get-Color '#232D3D'
    SideSel     = Get-Color '#26324A'
    SideText    = Get-Color '#B9C4D6'
    Accent      = Get-Color '#2F80ED'
    AccentHover = Get-Color '#4A93F5'
    Bg          = Get-Color '#F3F5F8'
    Card        = Get-Color '#FFFFFF'
    Hover       = Get-Color '#EAF1FD'
    Text        = Get-Color '#1B2330'
    Muted       = Get-Color '#677489'
    Border      = Get-Color '#D5DBE5'
    LogBar      = Get-Color '#161C26'
    LogBg       = Get-Color '#0E131B'
    LogText     = Get-Color '#D3DBE6'
    Ok          = Get-Color '#5FD38D'
    Warn        = Get-Color '#F2C14E'
    Head        = Get-Color '#6CB6FF'
    Err         = Get-Color '#FF6B6B'
    Dim         = Get-Color '#7E8BA0'
}
$White     = [System.Drawing.Color]::White
$FontBase  = New-Object System.Drawing.Font('Segoe UI', 9.75)
$FontSemi  = New-Object System.Drawing.Font('Segoe UI Semibold', 9.75)
$FontTitle = New-Object System.Drawing.Font('Segoe UI Semibold', 17)
$FontPage  = New-Object System.Drawing.Font('Segoe UI Semibold', 15)
$FontNav   = New-Object System.Drawing.Font('Segoe UI', 11)
$FontLog   = New-Object System.Drawing.Font('Consolas', 9.5)

# Layout is designed at 96 DPI and scaled by hand (WinForms auto-scaling is unreliable for code-built forms).
$Scale = 1.0
try { $g0 = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero); $Scale = $g0.DpiX / 96; $g0.Dispose() } catch { }
function ScalePx($v) { [int][Math]::Round($v * $Scale) }
function New-Point($x, $y) { New-Object System.Drawing.Point((ScalePx $x), (ScalePx $y)) }
function New-Size($w, $h)  { New-Object System.Drawing.Size((ScalePx $w), (ScalePx $h)) }
function New-Pad($l, $t, $r, $b) { New-Object System.Windows.Forms.Padding((ScalePx $l), (ScalePx $t), (ScalePx $r), (ScalePx $b)) }

function New-Label {
    param($Text, $X, $Y, $W, $H, $Font = $FontBase, $Color = $C.Text, $Anchor = 'Top,Left')
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $Text; $l.Location = New-Point $X $Y; $l.Size = New-Size $W $H
    $l.Font = $Font; $l.ForeColor = $Color; $l.BackColor = [System.Drawing.Color]::Transparent
    $l.Anchor = $Anchor
    $l
}

function New-Button {
    param($Text, $X, $Y, $W, $H = 34, [switch]$Primary, $Anchor = 'Top,Left')
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text; $b.Location = New-Point $X $Y; $b.Size = New-Size $W $H; $b.Anchor = $Anchor
    $b.FlatStyle = 'Flat'; $b.UseVisualStyleBackColor = $false; $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    if ($Primary) {
        $b.BackColor = $C.Accent; $b.ForeColor = $White; $b.Font = $FontSemi
        $b.FlatAppearance.BorderSize = 0; $b.FlatAppearance.MouseOverBackColor = $C.AccentHover
    } else {
        $b.BackColor = $C.Card; $b.ForeColor = $C.Text; $b.Font = $FontBase
        $b.FlatAppearance.BorderColor = $C.Border; $b.FlatAppearance.MouseOverBackColor = $C.Hover
    }
    $b
}

function New-Check {
    param($Text, $X, $Y, $W, [bool]$Checked = $false)
    $chk = New-Object System.Windows.Forms.CheckBox
    $chk.Text = $Text; $chk.Location = New-Point $X $Y; $chk.Size = New-Size $W 26; $chk.Checked = $Checked
    $chk.ForeColor = $C.Text; $chk.BackColor = [System.Drawing.Color]::Transparent; $chk.Cursor = [System.Windows.Forms.Cursors]::Hand
    $chk
}

function New-TextBox {
    param($X, $Y, $W)
    $t = New-Object System.Windows.Forms.TextBox
    $t.Location = New-Point $X $Y; $t.Size = New-Size $W 28; $t.Anchor = 'Top,Left,Right'; $t.Font = $FontBase
    $t
}

function New-Link {
    param($Text, $X, $Y, $W, $Anchor = 'Top,Left', $Color = $C.Accent)
    $l = New-Object System.Windows.Forms.LinkLabel
    $l.Text = $Text; $l.Location = New-Point $X $Y; $l.Size = New-Size $W 22; $l.Anchor = $Anchor
    $l.LinkColor = $Color; $l.ActiveLinkColor = $C.AccentHover; $l.VisitedLinkColor = $Color
    $l.LinkBehavior = 'HoverUnderline'; $l.BackColor = [System.Drawing.Color]::Transparent
    $l
}

function New-CategoryList {
    param($X, $Y, $W, $H)
    $l = New-Object System.Windows.Forms.CheckedListBox
    $l.Location = New-Point $X $Y; $l.Size = New-Size $W $H; $l.Anchor = 'Top,Left,Right'
    $l.MultiColumn = $true; $l.ColumnWidth = (ScalePx 200); $l.CheckOnClick = $true; $l.IntegralHeight = $false
    $l.BorderStyle = 'FixedSingle'; $l.BackColor = $C.Card; $l.ForeColor = $C.Text
    foreach ($k in $Categories) { [void]$l.Items.Add($CategoryText[$k], $true) }
    $l
}

function New-Page {
    $p = New-Object System.Windows.Forms.Panel
    $p.Size = New-Size 850 410; $p.BackColor = $C.Bg; $p.AutoScroll = $true; $p.Visible = $false
    $p
}

function New-AppBitmap([int]$size) {
    $bmp = New-Object System.Drawing.Bitmap($size, $size)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.TextRenderingHint = 'AntiAliasGridFit'
    $g.Clear([System.Drawing.Color]::Transparent)
    $br = New-Object System.Drawing.SolidBrush($C.Accent)
    $g.FillEllipse($br, 1, 1, $size - 2, $size - 2)
    $pen = New-Object System.Drawing.Pen($White, [Math]::Max(2, $size / 14))
    $m = $size * 0.27
    # stylised "restore" arrow: an open circle with an arrow head
    $g.DrawArc($pen, $m, $m, $size - 2 * $m, $size - 2 * $m, 300, 300)
    $tip = New-Object System.Drawing.PointF(($size * 0.72), ($size * 0.22))
    $pts = [System.Drawing.PointF[]]@(
        (New-Object System.Drawing.PointF(($size * 0.60), ($size * 0.30))),
        (New-Object System.Drawing.PointF(($size * 0.79), ($size * 0.39))),
        $tip)
    $g.FillPolygon((New-Object System.Drawing.SolidBrush($White)), $pts)
    $g.Dispose()
    $bmp
}

# ---------------------------------------------------------------------------------------------
# Settings / detection
# ---------------------------------------------------------------------------------------------
$S = @{ Destination = ''; KeepLast = 0; Tracks = $false; Shots = $false; Lean = $false; LastZip = ''; DcsInstall = '' }
if (Test-Path -LiteralPath $SettingsFile) {
    try {
        $j = Get-Content -LiteralPath $SettingsFile -Raw | ConvertFrom-Json
        foreach ($p in $j.PSObject.Properties) { $S[$p.Name] = $p.Value }
    } catch { }
}

function Save-Settings {
    try {
        [void][System.IO.Directory]::CreateDirectory((Split-Path $SettingsFile -Parent))
        $o = [ordered]@{
            Destination = $tbDest.Text; KeepLast = [int]$numKeep.Value; Tracks = $ckTracks.Checked
            Shots = $ckShots.Checked; Lean = $ckLean.Checked; LastZip = $tbZip.Text; DcsInstall = $cbInstall.Text
        }
        $o | ConvertTo-Json | Set-Content -LiteralPath $SettingsFile -Encoding UTF8
    } catch { }
}

function Invoke-Detect {
    try {
        $out = & $PsExe -NoProfile -ExecutionPolicy Bypass -File $Engine -Mode Detect 2>$null
        $line = @($out | Where-Object { "$_".StartsWith('{') }) | Select-Object -Last 1
        if ($line) { return ($line | ConvertFrom-Json) }
    } catch { }
    return $null
}

function Get-NewestZip([string]$dir) {
    if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { return $null }
    Get-ChildItem -LiteralPath $dir -Filter 'SimBackup_*.zip' -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1 -ExpandProperty FullName
}

function Show-Msg([string]$text, [string]$icon = 'Information') {
    [void][System.Windows.Forms.MessageBox]::Show($form, $text, 'SimBackup', 'OK', $icon)
}

function Confirm-Msg([string]$text) {
    return ([System.Windows.Forms.MessageBox]::Show($form, $text, 'SimBackup', 'YesNo', 'Warning') -eq 'Yes')
}

# ---------------------------------------------------------------------------------------------
# Form skeleton
# ---------------------------------------------------------------------------------------------
$form = New-Object System.Windows.Forms.Form
$form.AutoScaleMode = 'None'
$form.Text = 'SimBackup - DCS World & sim peripherals'
$form.ClientSize = New-Size 1060 790
$form.MinimumSize = New-Size 900 640
$form.StartPosition = 'CenterScreen'
$form.BackColor = $C.Bg
$form.Font = $FontBase
# Never open larger than the screen (laptops at 150% scaling are small).
$wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$form.Size = New-Object System.Drawing.Size([Math]::Min($form.Width, [int]($wa.Width * 0.96)), [Math]::Min($form.Height, [int]($wa.Height * 0.96)))
function Get-ScaledImage([string]$file, [int]$px) {
    # High-quality downscale of the big logo PNG to the exact pixel size shown.
    $src = [System.Drawing.Image]::FromFile($file)
    try {
        $bmp = New-Object System.Drawing.Bitmap($px, $px)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.InterpolationMode = 'HighQualityBicubic'; $g.SmoothingMode = 'AntiAlias'; $g.PixelOffsetMode = 'HighQuality'
        $g.DrawImage($src, 0, 0, $px, $px)
        $g.Dispose()
        return $bmp
    } finally { $src.Dispose() }
}

$appBmp = $null
if (Test-Path -LiteralPath $LogoFile) { try { $appBmp = Get-ScaledImage $LogoFile (ScalePx 58) } catch { } }
if (-not $appBmp) { $appBmp = New-AppBitmap 64 }
try {
    if (Test-Path -LiteralPath $IconFile) { $form.Icon = New-Object System.Drawing.Icon($IconFile) }
    else { $form.Icon = [System.Drawing.Icon]::FromHandle((New-AppBitmap 64).GetHicon()) }
} catch { }

# Right-hand area: pages on top, output log below.
$split = New-Object System.Windows.Forms.SplitContainer
$split.Size = New-Size 850 664
$split.Orientation = 'Horizontal'
$split.SplitterWidth = 5
$split.BackColor = $C.Border
$split.FixedPanel = 'Panel2'
$split.Panel1.BackColor = $C.Bg
$split.Panel2.BackColor = $C.LogBg
$split.Dock = 'Fill'

$sidebar = New-Object System.Windows.Forms.Panel
$sidebar.Size = New-Size 210 664; $sidebar.Dock = 'Left'; $sidebar.BackColor = $C.Side

$strip = New-Object System.Windows.Forms.Panel
$strip.Size = New-Size 1060 56; $strip.Dock = 'Top'; $strip.BackColor = $C.Card

$header = New-Object System.Windows.Forms.Panel
$header.Size = New-Size 1060 70; $header.Dock = 'Top'; $header.BackColor = $C.Header

# Dock order: the control added first is laid out last (fills what remains).
$form.Controls.Add($split)
$form.Controls.Add($sidebar)
$form.Controls.Add($strip)
$form.Controls.Add($header)

# Header
$logo = New-Object System.Windows.Forms.PictureBox
$logo.Image = $appBmp; $logo.SizeMode = 'CenterImage'; $logo.Location = New-Point 14 6; $logo.Size = New-Size 58 58
$logo.BackColor = [System.Drawing.Color]::Transparent
$header.Controls.Add($logo)
$header.Controls.Add((New-Label 'SimBackup' 80 8 300 34 $FontTitle $White))
$header.Controls.Add((New-Label 'Backup and restore for DCS World, controller bindings and sim peripherals' 82 42 700 22 $FontBase $C.HeaderMuted))
$lblVersion = New-Label '' 900 26 140 20 $FontBase $C.HeaderMuted 'Top,Right'
$lblVersion.TextAlign = 'MiddleRight'
$header.Controls.Add($lblVersion)

# DCS install strip
$strip.Controls.Add((New-Label 'DCS install' 22 18 90 22 $FontSemi))
$cbInstall = New-Object System.Windows.Forms.ComboBox
$cbInstall.Location = New-Point 112 14; $cbInstall.Size = New-Size 470 28; $cbInstall.Anchor = 'Top,Left,Right'
$cbInstall.DropDownStyle = 'DropDown'; $cbInstall.Font = $FontBase
$strip.Controls.Add($cbInstall)
$btnInstBrowse = New-Button 'Browse...' 590 12 96 31 -Anchor 'Top,Right'
$strip.Controls.Add($btnInstBrowse)
$lblSg = New-Label '' 700 18 340 24 $FontBase $C.Muted 'Top,Right'
$lblSg.AutoEllipsis = $true
$strip.Controls.Add($lblSg)
$stripLine = New-Object System.Windows.Forms.Panel
$stripLine.Height = 1; $stripLine.Dock = 'Bottom'; $stripLine.BackColor = $C.Border
$strip.Controls.Add($stripLine)

# Sidebar navigation
$navBar = New-Object System.Windows.Forms.Panel
$navBar.Size = New-Size 4 48; $navBar.BackColor = $C.Accent; $navBar.Location = New-Point 0 18
$sidebar.Controls.Add($navBar)
$nav = @{}
function New-NavButton([string]$key, [string]$text, [int]$y) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $text; $b.Tag = $key; $b.Location = New-Point 0 $y; $b.Size = New-Size 210 48
    $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 0; $b.FlatAppearance.MouseOverBackColor = $C.SideHover
    $b.BackColor = $C.Side; $b.ForeColor = $C.SideText; $b.Font = $FontNav; $b.TextAlign = 'MiddleLeft'
    $b.Padding = New-Pad 22 0 0 0; $b.TabStop = $false
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand; $b.UseVisualStyleBackColor = $false
    $b.Add_Click({ Select-Page $this.Tag })
    $sidebar.Controls.Add($b)
    $script:nav[$key] = $b
}
New-NavButton 'backup'  'Back up'         18
New-NavButton 'restore' 'Restore'         66
New-NavButton 'fix'     'Fix device IDs'  114
$navBar.BringToFront()
$lnkShortcut    = New-Link 'Create desktop shortcut' 22 560 180 'Bottom,Left' $C.SideText
$sidebar.Controls.Add($lnkShortcut)
$lnkOpenBackups = New-Link 'Open backups folder' 22 586 180 'Bottom,Left' $C.SideText
$lnkReadme      = New-Link 'Read me'             22 612 180 'Bottom,Left' $C.SideText
$sidebar.Controls.Add($lnkOpenBackups)
$sidebar.Controls.Add($lnkReadme)

# ---------------------------------------------------------------------------------------------
# Page: Back up
# ---------------------------------------------------------------------------------------------
$pBackup = New-Page
$pBackup.Controls.Add((New-Label 'Back up' 24 16 600 34 $FontPage))
$pBackup.Controls.Add((New-Label 'Saves DCS settings, controller bindings, monitor setups, export scripts and your peripheral software settings into one zip.' 26 52 800 22 $FontBase $C.Muted 'Top,Left,Right'))
$pBackup.Controls.Add((New-Label 'Save backups to' 24 92 300 20 $FontSemi))
$tbDest = New-TextBox 24 116 698
$pBackup.Controls.Add($tbDest)
$btnDest = New-Button 'Browse...' 730 114 96 31 -Anchor 'Top,Right'
$pBackup.Controls.Add($btnDest)
$ckTracks = New-Check 'Include tracks' 24 158 150
$ckShots  = New-Check 'Include screenshots' 184 158 180
$ckLean   = New-Check 'Lean (skip Liveries && Mods)' 374 158 240
$pBackup.Controls.AddRange(@($ckTracks, $ckShots, $ckLean))
$pBackup.Controls.Add((New-Label 'Keep last' 628 161 66 22 $FontBase $C.Text))
$numKeep = New-Object System.Windows.Forms.NumericUpDown
$numKeep.Location = New-Point 696 158; $numKeep.Size = New-Size 56 28; $numKeep.Minimum = 0; $numKeep.Maximum = 999
$pBackup.Controls.Add($numKeep)
$pBackup.Controls.Add((New-Label 'zips (0 = all)' 758 161 92 22 $FontBase $C.Muted))
$pBackup.Controls.Add((New-Label 'What to include' 24 198 130 22 $FontSemi))
$lnkBAll  = New-Link 'All' 156 199 30
$lnkBNone = New-Link 'None' 190 199 40
$pBackup.Controls.AddRange(@($lnkBAll, $lnkBNone))
$clBackup = New-CategoryList 24 224 802 82
$pBackup.Controls.Add($clBackup)
$btnBackup = New-Button 'Create backup' 24 324 170 40 -Primary
$btnScan   = New-Button 'Preview' 204 324 120 40
$pBackup.Controls.AddRange(@($btnBackup, $btnScan))
$lnkExtra = New-Link 'Edit extra-paths.txt' 344 334 170
$pBackup.Controls.Add($lnkExtra)

# ---------------------------------------------------------------------------------------------
# Page: Restore
# ---------------------------------------------------------------------------------------------
$pRestore = New-Page
$pRestore.Controls.Add((New-Label 'Restore' 24 16 600 34 $FontPage))
$pRestore.Controls.Add((New-Label 'Puts everything back on this PC - another drive or folder is fine. Paths and controller IDs are re-mapped automatically.' 26 52 800 22 $FontBase $C.Muted 'Top,Left,Right'))
$pRestore.Controls.Add((New-Label 'Backup to restore' 24 92 300 20 $FontSemi))
$tbZip = New-TextBox 24 116 698
$pRestore.Controls.Add($tbZip)
$btnZip = New-Button 'Browse...' 730 114 96 31 -Anchor 'Top,Right'
$pRestore.Controls.Add($btnZip)
$ckPF    = New-Check 'Program Files config files (needs admin)' 24 158 290
$ckCal   = New-Check 'Windows joystick calibration' 324 158 230
$ckNoReg = New-Check 'Skip registry' 564 158 150
$pRestore.Controls.AddRange(@($ckPF, $ckCal, $ckNoReg))
$pRestore.Controls.Add((New-Label 'What to restore' 24 198 130 22 $FontSemi))
$lnkRAll  = New-Link 'All' 156 199 30
$lnkRNone = New-Link 'None' 190 199 40
$pRestore.Controls.AddRange(@($lnkRAll, $lnkRNone))
$clRestore = New-CategoryList 24 224 802 82
$pRestore.Controls.Add($clRestore)
$btnRestore = New-Button 'Restore' 24 324 170 40 -Primary
$btnRPrev   = New-Button 'Preview plan' 204 324 130 40
$pRestore.Controls.AddRange(@($btnRestore, $btnRPrev))
$pRestore.Controls.Add((New-Label 'Best order: install DCS and your apps, plug in all controllers, start DCS once to the main menu and quit - then restore. Running sim apps are closed during restore; files that get overwritten are kept in %LOCALAPPDATA%\SimBackup.' 24 376 802 40 $FontBase $C.Muted 'Top,Left,Right'))

# ---------------------------------------------------------------------------------------------
# Page: Fix device IDs
# ---------------------------------------------------------------------------------------------
$pFix = New-Page
$pFix.Controls.Add((New-Label 'Fix DCS device IDs' 24 16 600 34 $FontPage))
$pFix.Controls.Add((New-Label ('DCS names controller binding files after the ID Windows gives each controller, for example ' +
    '"Joystick - HOTAS Warthog {GUID}.diff.lua". That ID changes after a Windows reinstall or on another USB port, and DCS ' +
    'then seems to have lost your bindings. This renames your binding files to the IDs on this PC.') 26 54 800 62 $FontBase $C.Muted 'Top,Left,Right'))
$pFix.Controls.Add((New-Label 'Before you run it' 24 128 300 22 $FontSemi))
$pFix.Controls.Add((New-Label ("1.  Plug in all controllers.`r`n2.  Start DCS once to the main menu, then quit. This logs the new device IDs.`r`n3.  Click Preview to see the changes, then Apply fix.") 26 152 800 70 $FontBase $C.Text 'Top,Left,Right'))
$btnFix     = New-Button 'Apply fix' 24 234 170 40 -Primary
$btnFixPrev = New-Button 'Preview' 204 234 120 40
$pFix.Controls.AddRange(@($btnFix, $btnFixPrev))
$pFix.Controls.Add((New-Label 'Your current Input folder is copied to Saved Games\DCS\_SimBackup before anything is renamed.' 24 290 802 22 $FontBase $C.Muted 'Top,Left,Right'))

$pages = @{ backup = $pBackup; restore = $pRestore; fix = $pFix }
foreach ($p in $pages.Values) { $split.Panel1.Controls.Add($p); $p.Dock = 'Fill' }

# ---------------------------------------------------------------------------------------------
# Output log
# ---------------------------------------------------------------------------------------------
$logWrap = New-Object System.Windows.Forms.Panel
$logWrap.Size = New-Size 850 220; $logWrap.BackColor = $C.LogBg
$logWrap.Padding = New-Pad 14 8 6 6
$rtb = New-Object System.Windows.Forms.RichTextBox
$rtb.Dock = 'Fill'; $rtb.ReadOnly = $true; $rtb.BorderStyle = 'None'; $rtb.BackColor = $C.LogBg
$rtb.ForeColor = $C.LogText; $rtb.Font = $FontLog; $rtb.WordWrap = $false; $rtb.HideSelection = $false
$rtb.DetectUrls = $false
$logWrap.Controls.Add($rtb)

$logBar = New-Object System.Windows.Forms.Panel
$logBar.Size = New-Size 850 38; $logBar.BackColor = $C.LogBar
$logBar.Controls.Add((New-Label 'Output' 16 10 60 20 $FontSemi $White))
$lblStatus = New-Label 'Ready' 80 9 470 24 $FontBase $C.Dim 'Top,Left,Right'
$lblStatus.AutoEllipsis = $true
$logBar.Controls.Add($lblStatus)
$progress = New-Object System.Windows.Forms.ProgressBar
$progress.Style = 'Marquee'; $progress.MarqueeAnimationSpeed = 25; $progress.Location = New-Point 586 14
$progress.Size = New-Size 140 10; $progress.Anchor = 'Top,Right'; $progress.Visible = $false
$logBar.Controls.Add($progress)
$btnCancel = New-Button 'Cancel' 736 5 96 28 -Anchor 'Top,Right'
$btnCancel.BackColor = $C.LogBar; $btnCancel.ForeColor = $White; $btnCancel.FlatAppearance.BorderColor = Get-Color '#3A4558'
$btnCancel.FlatAppearance.MouseOverBackColor = Get-Color '#2A3445'; $btnCancel.Visible = $false
$logBar.Controls.Add($btnCancel)
$lnkCopy  = New-Link 'Copy' 736 10 44 'Top,Right' $C.Head
$lnkClear = New-Link 'Clear' 786 10 50 'Top,Right' $C.Head
$logBar.Controls.AddRange(@($lnkCopy, $lnkClear))

$split.Panel2.Controls.Add($logWrap); $logWrap.Dock = 'Fill'
$split.Panel2.Controls.Add($logBar);  $logBar.Dock = 'Top'

function Write-Log([string]$text, $color = $C.LogText) {
    $rtb.SelectionStart = $rtb.TextLength
    $rtb.SelectionLength = 0
    $rtb.SelectionColor = $color
    $rtb.AppendText($text + [Environment]::NewLine)
    $rtb.ScrollToCaret()
}

$script:InWarnings = $false
function Write-EngineLine([string]$line) {
    $col = $C.LogText
    if ($line -match '^== \d+ warning') { $script:InWarnings = $true; $col = $C.Warn }
    elseif ($line -match '^\s*\[OK\]') { $col = $C.Ok }
    elseif ($line -match '^\s*\[!\]') { $col = $C.Warn }
    elseif ($line -match '^== ') { $col = $C.Head; $script:InWarnings = $false }
    elseif ($line -match '^ERROR') { $col = $C.Err }
    elseif ($script:InWarnings -and $line -match '^\s+- ') { $col = $C.Warn }
    elseif ($line -match '^\s*(Category|--------)') { $col = $C.Dim }
    Write-Log $line $col
}

# ---------------------------------------------------------------------------------------------
# Running the engine (async, output streamed into the log)
# ---------------------------------------------------------------------------------------------
$script:Proc = $null
$script:OnDone = $null
$actionButtons = @($btnBackup, $btnScan, $btnRestore, $btnRPrev, $btnFix, $btnFixPrev)
$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 60

function Set-Status([string]$text, $color = $C.Dim) { $lblStatus.Text = $text; $lblStatus.ForeColor = $color }

function Set-Busy([bool]$busy) {
    foreach ($b in $actionButtons) { $b.Enabled = -not $busy }
    $cbInstall.Enabled = -not $busy; $btnInstBrowse.Enabled = -not $busy
    $progress.Visible = $busy; $btnCancel.Visible = $busy
    $lnkCopy.Visible = -not $busy; $lnkClear.Visible = -not $busy
    if ($busy) { $form.Cursor = [System.Windows.Forms.Cursors]::AppStarting } else { $form.Cursor = [System.Windows.Forms.Cursors]::Default }
}

function ConvertTo-ArgString([string[]]$a) {
    ($a | ForEach-Object {
        $s = "$_"
        if ($s -eq '' -or $s -match '[\s"]') { '"' + $s.Replace('"', '\"') + '"' } else { $s }
    }) -join ' '
}

function Start-Engine([string]$name, [string[]]$engineArgs, [scriptblock]$onDone) {
    if ($script:Proc) { return }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $PsExe
    $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File ' + (ConvertTo-ArgString @($Engine)) + ' ' + (ConvertTo-ArgString $engineArgs)
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.RedirectStandardInput = $true
    $psi.CreateNoWindow = $true
    $enc = [System.Text.Encoding]::GetEncoding([System.Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage)
    $psi.StandardOutputEncoding = $enc; $psi.StandardErrorEncoding = $enc
    Write-Log ''
    Write-Log ("> {0}   ({1})" -f $name, (Get-Date -Format 'HH:mm:ss')) $C.Accent
    try {
        $script:Proc = [System.Diagnostics.Process]::Start($psi)
    } catch {
        Write-Log "Could not start PowerShell: $($_.Exception.Message)" $C.Err
        return
    }
    $script:Proc.StandardInput.Close()
    $script:OutTask = $script:Proc.StandardOutput.ReadLineAsync()
    $script:ErrTask = $script:Proc.StandardError.ReadLineAsync()
    $script:OutDone = $false; $script:ErrDone = $false
    $script:OnDone = $onDone; $script:InWarnings = $false
    Set-Busy $true
    Set-Status "$name running..." $C.Head
    $timer.Start()
}

$timer.Add_Tick({
    $n = 0
    while (-not $script:OutDone -and $script:OutTask.IsCompleted -and $n -lt 400) {
        try {
            $line = $script:OutTask.Result
            if ($null -eq $line) { $script:OutDone = $true } else { Write-EngineLine $line; $script:OutTask = $script:Proc.StandardOutput.ReadLineAsync() }
        } catch { $script:OutDone = $true }
        $n++
    }
    while (-not $script:ErrDone -and $script:ErrTask.IsCompleted -and $n -lt 400) {
        try {
            $line = $script:ErrTask.Result
            if ($null -eq $line) { $script:ErrDone = $true } else { Write-Log $line $C.Err; $script:ErrTask = $script:Proc.StandardError.ReadLineAsync() }
        } catch { $script:ErrDone = $true }
        $n++
    }
    if ($script:OutDone -and $script:ErrDone) {
        $timer.Stop()
        $code = -1
        try { $script:Proc.WaitForExit(); $code = $script:Proc.ExitCode; $script:Proc.Dispose() } catch { }
        $script:Proc = $null
        Set-Busy $false
        $cb = $script:OnDone; $script:OnDone = $null
        if ($cb) { & $cb $code }
    }
})

function Stop-Engine {
    if (-not $script:Proc) { return }
    try { $null = & taskkill.exe /PID $script:Proc.Id /T /F 2>&1 } catch { }
    Write-Log 'Cancelled.' $C.Warn
}

# ---------------------------------------------------------------------------------------------
# Actions
# ---------------------------------------------------------------------------------------------
function Get-SelectedCategories($list) {
    $sel = @()
    for ($i = 0; $i -lt $list.Items.Count; $i++) { if ($list.GetItemChecked($i)) { $sel += $Categories[$i] } }
    $sel
}

function Test-Selection($list) {
    if (@(Get-SelectedCategories $list).Count -eq 0) { Show-Msg 'Tick at least one item to include.' 'Warning'; return $false }
    return $true
}

function Get-CommonArgs($list) {
    $a = @('-Force')
    $inst = $cbInstall.Text.Trim().TrimEnd('\')
    if ($inst) { $a += @('-DcsInstallPath', $inst) }
    $sel = @(Get-SelectedCategories $list)
    if ($list -and $sel.Count -lt $Categories.Count) { $a += @('-Only', ($sel -join ',')) }
    $a
}

function Get-BackupArgs {
    $a = @(Get-CommonArgs $clBackup) + @('-Destination', $tbDest.Text.Trim().TrimEnd('\'))
    if ($ckTracks.Checked) { $a += '-IncludeTracks' }
    if ($ckShots.Checked)  { $a += '-IncludeScreenshots' }
    if ($ckLean.Checked)   { $a += '-Lean' }
    $a
}

function Get-RestoreArgs {
    $a = @(Get-CommonArgs $clRestore) + @('-BackupFile', $tbZip.Text.Trim())
    if ($ckPF.Checked)    { $a += '-IncludeProgramFiles' }
    if ($ckCal.Checked)   { $a += '-RestoreWindowsCalibration' }
    if ($ckNoReg.Checked) { $a += '-NoRegistry' }
    $a
}

function Test-Dest {
    if (-not $tbDest.Text.Trim()) { Show-Msg 'Choose a folder to save backups to.' 'Warning'; return $false }
    return $true
}

function Test-Zip {
    $z = $tbZip.Text.Trim()
    if (-not $z -or -not (Test-Path -LiteralPath $z)) { Show-Msg 'Choose the backup zip to restore.' 'Warning'; return $false }
    return $true
}

$btnScan.Add_Click({
    if (-not (Test-Selection $clBackup) -or -not (Test-Dest)) { return }
    Start-Engine 'Preview backup' (@(Get-BackupArgs) + @('-Mode', 'Scan')) {
        param($code) if ($code -eq 0) { Set-Status 'Preview done - nothing was written.' $C.Ok } else { Set-Status 'Preview failed - see output.' $C.Err }
    }
})

$btnBackup.Add_Click({
    if (-not (Test-Selection $clBackup) -or -not (Test-Dest)) { return }
    $a = @(Get-BackupArgs) + @('-Mode', 'Backup')
    if ($numKeep.Value -gt 0) { $a += @('-KeepLast', [string][int]$numKeep.Value) }
    Save-Settings
    Start-Engine 'Backup' $a {
        param($code)
        if ($code -eq 0) {
            Set-Status 'Backup finished.' $C.Ok
            $z = Get-NewestZip $tbDest.Text.Trim()
            if ($z) { $tbZip.Text = $z }
        } else { Set-Status 'Backup finished with errors - see output.' $C.Err }
    }
})

$btnRPrev.Add_Click({
    if (-not (Test-Selection $clRestore) -or -not (Test-Zip)) { return }
    Start-Engine 'Preview restore' (@(Get-RestoreArgs) + @('-Mode', 'Restore', '-DryRun')) {
        param($code) if ($code -eq 0) { Set-Status 'Plan shown - nothing was changed.' $C.Ok } else { Set-Status 'Preview failed - see output.' $C.Err }
    }
})

$btnRestore.Add_Click({
    if (-not (Test-Selection $clRestore) -or -not (Test-Zip)) { return }
    $msg = "Restore $(Split-Path $tbZip.Text.Trim() -Leaf) onto this PC?`r`n`r`n" +
           "- Running sim apps (DCS, Stream Deck, TrackIR, MOZA, VPforce, VPC, ...) will be closed.`r`n" +
           "- Files that get overwritten are saved to %LOCALAPPDATA%\SimBackup first."
    if ($ckPF.Checked) { $msg += "`r`n- Program Files config files need this window to run as administrator." }
    if (-not (Confirm-Msg $msg)) { return }
    Save-Settings
    Start-Engine 'Restore' (@(Get-RestoreArgs) + @('-Mode', 'Restore')) {
        param($code) if ($code -eq 0) { Set-Status 'Restore finished - check the next steps in the output.' $C.Ok } else { Set-Status 'Restore finished with errors - see output.' $C.Err }
    }
})

function Get-FixArgs {
    $a = @(Get-CommonArgs $null) + @('-Mode', 'FixGuids')
    $z = $tbZip.Text.Trim()
    if ($z -and (Test-Path -LiteralPath $z -PathType Leaf)) { $a += @('-BackupFile', $z) }
    elseif ($tbDest.Text.Trim()) { $a += @('-Destination', $tbDest.Text.Trim().TrimEnd('\')) }
    $a
}

$btnFixPrev.Add_Click({
    Start-Engine 'Preview device-ID fix' (@(Get-FixArgs) + @('-DryRun')) {
        param($code) if ($code -eq 0) { Set-Status 'Preview done - nothing was changed.' $C.Ok } else { Set-Status 'Preview failed - see output.' $C.Err }
    }
})

$btnFix.Add_Click({
    if (-not (Confirm-Msg "Rename DCS binding files to the device IDs of this PC?`r`n`r`nClose DCS first. Your Input folder is copied to Saved Games\DCS\_SimBackup before anything changes.")) { return }
    Start-Engine 'Fix device IDs' @(Get-FixArgs) {
        param($code) if ($code -eq 0) { Set-Status 'Device IDs checked - see output.' $C.Ok } else { Set-Status 'Fix failed - see output.' $C.Err }
    }
})

$btnCancel.Add_Click({ Stop-Engine })

function Select-Folder([string]$desc, [string]$start) {
    $d = New-Object System.Windows.Forms.FolderBrowserDialog
    $d.Description = $desc; $d.ShowNewFolderButton = $true
    if ($start -and (Test-Path -LiteralPath $start)) { $d.SelectedPath = $start }
    if ($d.ShowDialog($form) -eq 'OK') { return $d.SelectedPath }
    return $null
}

$btnDest.Add_Click({
    $p = Select-Folder 'Folder to save SimBackup zips in (preferably not the system drive)' $tbDest.Text
    if ($p) { $tbDest.Text = $p }
})
$btnInstBrowse.Add_Click({
    $p = Select-Folder 'DCS World install folder (the one that contains "bin")' $cbInstall.Text
    if ($p) { $cbInstall.Text = $p }
})
$btnZip.Add_Click({
    $d = New-Object System.Windows.Forms.OpenFileDialog
    $d.Title = 'Choose a SimBackup zip'
    $d.Filter = 'SimBackup (*.zip)|*.zip|All files (*.*)|*.*'
    $start = $tbDest.Text
    if ($tbZip.Text -and (Test-Path -LiteralPath $tbZip.Text)) { $start = Split-Path $tbZip.Text -Parent }
    if ($start -and (Test-Path -LiteralPath $start)) { $d.InitialDirectory = $start }
    if ($d.ShowDialog($form) -eq 'OK') { $tbZip.Text = $d.FileName }
})

function Set-AllChecked($list, [bool]$value) { for ($i = 0; $i -lt $list.Items.Count; $i++) { $list.SetItemChecked($i, $value) } }
$lnkBAll.Add_LinkClicked({ Set-AllChecked $clBackup $true })
$lnkBNone.Add_LinkClicked({ Set-AllChecked $clBackup $false })
$lnkRAll.Add_LinkClicked({ Set-AllChecked $clRestore $true })
$lnkRNone.Add_LinkClicked({ Set-AllChecked $clRestore $false })

$lnkExtra.Add_LinkClicked({
    $f = Join-Path $AppHome 'extra-paths.txt'
    if (-not (Test-Path -LiteralPath $f)) {
        $tpl = Join-Path $ScriptDir 'extra-paths.txt'
        try {
            if (Test-Path -LiteralPath $tpl) { Copy-Item -LiteralPath $tpl -Destination $f -ErrorAction Stop }
            else { Set-Content -LiteralPath $f -Value '# One file or folder per line.' -ErrorAction Stop }
        } catch { Show-Msg "Cannot create $f`r`n$($_.Exception.Message)`r`n`r`nPut SimBackup.exe in a folder you can write to." 'Warning'; return }
    }
    Start-Process notepad.exe -ArgumentList "`"$f`""
})
$lnkShortcut.Add_LinkClicked({
    # A plain Windows shortcut to PowerShell with the SimBackup logo as icon (no exe involved).
    try {
        $desk = [Environment]::GetFolderPath('Desktop')
        $file = Join-Path $desk 'SimBackup.lnk'
        $ws = New-Object -ComObject WScript.Shell
        $lnk = $ws.CreateShortcut($file)
        $lnk.TargetPath = $PsExe
        $lnk.Arguments = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$GuiPath`""
        $lnk.WorkingDirectory = $ScriptDir
        $lnk.WindowStyle = 7
        $lnk.Description = 'SimBackup - backup and restore for DCS World and sim peripherals'
        if (Test-Path -LiteralPath $IconFile) { $lnk.IconLocation = "$IconFile,0" }
        $lnk.Save()
        Set-Status "Shortcut created: $file" $C.Ok
    } catch { Show-Msg "Could not create the shortcut:`r`n$($_.Exception.Message)" 'Warning' }
})
$lnkReadme.Add_LinkClicked({ Start-Process notepad.exe -ArgumentList "`"$(Join-Path $ScriptDir 'README.md')`"" })
$lnkOpenBackups.Add_LinkClicked({
    $d = $tbDest.Text.Trim()
    if ($d -and -not (Test-Path -LiteralPath $d)) { [void][System.IO.Directory]::CreateDirectory($d) }
    if ($d) { Start-Process explorer.exe -ArgumentList "`"$d`"" }
})
$lnkCopy.Add_LinkClicked({ if ($rtb.TextLength) { [System.Windows.Forms.Clipboard]::SetText($rtb.Text); Set-Status 'Output copied to clipboard.' } })
$lnkClear.Add_LinkClicked({ $rtb.Clear(); Set-Status 'Ready' })

function Select-Page([string]$key) {
    foreach ($k in $pages.Keys) { $pages[$k].Visible = ($k -eq $key) }
    foreach ($k in $nav.Keys) {
        $b = $nav[$k]
        if ($k -eq $key) { $b.BackColor = $C.SideSel; $b.ForeColor = $White; $b.Font = $FontSemi }
        else { $b.BackColor = $C.Side; $b.ForeColor = $C.SideText; $b.Font = $FontNav }
    }
    $navBar.Top = $nav[$key].Top
    $navBar.Height = $nav[$key].Height
}

# ---------------------------------------------------------------------------------------------
# Start-up
# ---------------------------------------------------------------------------------------------
$script:InstallInfo = @{}
function Update-SgLabel {
    $p = $cbInstall.Text.Trim().TrimEnd('\')
    $name = $script:InstallInfo[$p]
    if ($name) { $lblSg.Text = "uses Saved Games\$name" } elseif ($p) { $lblSg.Text = 'not found in registry - path used as given' } else { $lblSg.Text = 'not found - restore DCS items after installing' }
}
$cbInstall.Add_TextChanged({ Update-SgLabel })

$form.Add_Shown({
    try { $split.SplitterDistance = [int]([Math]::Max((ScalePx 260), $split.Height - (ScalePx 230))) } catch { }
    $form.Refresh()

    $info = Invoke-Detect
    if ($info) {
        $lblVersion.Text = "v$($info.Version)"
        foreach ($i in @($info.Installs)) {
            if (-not $i) { continue }
            [void]$cbInstall.Items.Add($i.Path)
            $script:InstallInfo[$i.Path.TrimEnd('\')] = $i.SavedGamesName
        }
    }
    if ($S.DcsInstall -and (Test-Path -LiteralPath $S.DcsInstall)) { $cbInstall.Text = $S.DcsInstall }
    elseif ($cbInstall.Items.Count) { $cbInstall.SelectedIndex = 0 }
    Update-SgLabel

    $defaultDest = Join-Path $AppHome 'Backups'
    if ($info -and $info.DefaultDestination) { $defaultDest = $info.DefaultDestination }
    if ($S.Destination) { $tbDest.Text = $S.Destination } else { $tbDest.Text = $defaultDest }
    $numKeep.Value = [Math]::Min(999, [Math]::Max(0, [int]$S.KeepLast))
    $ckTracks.Checked = [bool]$S.Tracks; $ckShots.Checked = [bool]$S.Shots; $ckLean.Checked = [bool]$S.Lean
    if ($S.LastZip -and (Test-Path -LiteralPath $S.LastZip)) { $tbZip.Text = $S.LastZip }
    else { $z = Get-NewestZip $tbDest.Text; if ($z) { $tbZip.Text = $z } }

    Write-Log 'SimBackup ready.' $C.Head
    if ($info) {
        Write-Log "Saved Games: $($info.SavedGames)" $C.Dim
        $n = @($info.Installs | Where-Object { $_ }).Count
        if ($n) { Write-Log "DCS installs found: $n" $C.Dim } else { Write-Log 'No DCS install found in the registry. Pick its folder at the top if DCS is installed.' $C.Warn }
    } else {
        Write-Log 'Could not query SimBackup.ps1 - is it next to this file?' $C.Err
    }
    Write-Log 'Tip: "Preview" shows what will happen without changing anything.' $C.Dim
})

$form.Add_FormClosing({
    param($sender, $e)
    if ($script:Proc) {
        if (-not (Confirm-Msg 'A task is still running. Stop it and close?')) { $e.Cancel = $true; return }
        Stop-Engine
    }
    Save-Settings
})

Select-Page 'backup'
if ($env:SIMBACKUP_GUI_NOSHOW) { return }   # lets a test harness dot-source this file and drive the form
try {
    [void]$form.ShowDialog()
} catch {
    [void][System.Windows.Forms.MessageBox]::Show("SimBackup GUI error:`r`n$($_.Exception.Message)", 'SimBackup', 'OK', 'Error')
}
