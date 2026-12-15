<#
.SYNOPSIS
    PatchSmith GUI - a small Windows Forms front end for PatchSmith.ps1.

.DESCRIPTION
    Runs the engine (PatchSmith.ps1) in a hidden child process and shows its
    transcript live. "Check only" is read-only. "Install updates" runs the
    engine with -Install; Windows asks for administrator approval (UAC) once.
    The GUI never restarts the PC.
#>

Set-StrictMode -Version 2.0
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$script:Engine    = Join-Path $PSScriptRoot 'PatchSmith.ps1'
$script:ReportDir = Join-Path $env:ProgramData 'PatchSmith'
$script:PowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$script:Proc      = $null
$script:Stamp     = $null
$script:Offsets   = @{ user = 0L; admin = 0L }

if (-not (Test-Path -LiteralPath $script:Engine)) {
    [void][System.Windows.Forms.MessageBox]::Show("PatchSmith.ps1 was not found next to the GUI:`n$script:Engine", 'PatchSmith', 'OK', 'Error')
    exit 1
}

# ---------------------------------------------------------------- layout
$form = New-Object System.Windows.Forms.Form
$form.Text = 'PatchSmith - Windows and app updates'
$form.StartPosition = 'CenterScreen'
$form.ClientSize = New-Object System.Drawing.Size(780, 600)
$form.MinimumSize = New-Object System.Drawing.Size(640, 520)
$form.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$iconPath = Join-Path $PSScriptRoot 'patchsmith.ico'
if (Test-Path -LiteralPath $iconPath) { $form.Icon = New-Object System.Drawing.Icon($iconPath) }

$title = New-Object System.Windows.Forms.Label
$title.Text = 'PatchSmith'
$title.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 16)
$title.Location = New-Object System.Drawing.Point(16, 10)
$title.AutoSize = $true
$form.Controls.Add($title)

$sub = New-Object System.Windows.Forms.Label
$sub.Text = 'Keeps Windows and your apps patched. Check first, then install; it never restarts the PC by itself.'
$sub.ForeColor = [System.Drawing.Color]::DimGray
$sub.Location = New-Object System.Drawing.Point(18, 44)
$sub.AutoSize = $true
$form.Controls.Add($sub)

$grp = New-Object System.Windows.Forms.GroupBox
$grp.Text = 'Options'
$grp.Location = New-Object System.Drawing.Point(16, 72)
$grp.Size = New-Object System.Drawing.Size(748, 108)
$grp.Anchor = 'Top,Left,Right'
$form.Controls.Add($grp)

function New-Check([string]$text, [int]$x, [int]$y, [string]$tip) {
    $c = New-Object System.Windows.Forms.CheckBox
    $c.Text = $text
    $c.Location = New-Object System.Drawing.Point($x, $y)
    $c.AutoSize = $true
    $grp.Controls.Add($c)
    $tt.SetToolTip($c, $tip)
    return $c
}
$tt = New-Object System.Windows.Forms.ToolTip
$chkDrivers = New-Check 'Include driver updates'        14  22 'Also install optional driver updates from Windows Update.'
$chkFeature = New-Check 'Include feature upgrades'      14  48 'Allow upgrades such as Windows 10 to 11. Off by default.'
$chkPreview = New-Check 'Include preview updates'       250 22 'Optional non-security "preview" cumulative updates.'
$chkSkipWU  = New-Check 'Skip Windows Update'           250 48 'Leave Windows Update out of this run.'
$chkSkipApp = New-Check 'Skip apps (winget)'            500 22 'Leave application updates out of this run.'
$chkSkipOff = New-Check 'Skip Office / Defender'        500 48 'Leave Microsoft Office and Defender signature updates out.'
$chkSkipBrw = New-Check 'Skip browsers'                 14  74 'Do not ask Edge, Brave, Chrome or Firefox to update themselves.'

$btnCheck = New-Object System.Windows.Forms.Button
$btnCheck.Text = 'Check only'
$btnCheck.Location = New-Object System.Drawing.Point(16, 192)
$btnCheck.Size = New-Object System.Drawing.Size(130, 34)
$form.Controls.Add($btnCheck)
$tt.SetToolTip($btnCheck, 'Read-only. Reports what is out of date; changes nothing.')

$btnInstall = New-Object System.Windows.Forms.Button
$btnInstall.Text = 'Install updates'
$btnInstall.Location = New-Object System.Drawing.Point(156, 192)
$btnInstall.Size = New-Object System.Drawing.Size(150, 34)
$btnInstall.BackColor = [System.Drawing.Color]::FromArgb(0, 120, 212)
$btnInstall.ForeColor = [System.Drawing.Color]::White
$btnInstall.FlatStyle = 'Flat'
$form.Controls.Add($btnInstall)
$tt.SetToolTip($btnInstall, 'Installs updates. Windows will ask for administrator approval once.')

$btnReports = New-Object System.Windows.Forms.Button
$btnReports.Text = 'Open reports folder'
$btnReports.Location = New-Object System.Drawing.Point(614, 192)
$btnReports.Size = New-Object System.Drawing.Size(150, 34)
$btnReports.Anchor = 'Top,Right'
$form.Controls.Add($btnReports)

$bar = New-Object System.Windows.Forms.ProgressBar
$bar.Location = New-Object System.Drawing.Point(16, 236)
$bar.Size = New-Object System.Drawing.Size(748, 8)
$bar.Style = 'Continuous'
$bar.Anchor = 'Top,Left,Right'
$form.Controls.Add($bar)

$log = New-Object System.Windows.Forms.TextBox
$log.Multiline = $true
$log.ReadOnly = $true
$log.ScrollBars = 'Both'
$log.WordWrap = $false
$log.Font = New-Object System.Drawing.Font('Consolas', 9)
$log.BackColor = [System.Drawing.Color]::FromArgb(24, 24, 24)
$log.ForeColor = [System.Drawing.Color]::Gainsboro
$log.Location = New-Object System.Drawing.Point(16, 252)
$log.Size = New-Object System.Drawing.Size(748, 302)
$log.Anchor = 'Top,Bottom,Left,Right'
$form.Controls.Add($log)

$status = New-Object System.Windows.Forms.Label
$status.Text = 'Ready.'
$status.Location = New-Object System.Drawing.Point(16, 566)
$status.Size = New-Object System.Drawing.Size(748, 22)
$status.Anchor = 'Bottom,Left,Right'
$form.Controls.Add($status)

# ---------------------------------------------------------------- logic
function Set-Busy([bool]$busy) {
    $btnCheck.Enabled = -not $busy
    $btnInstall.Enabled = -not $busy
    $grp.Enabled = -not $busy
    if ($busy) { $bar.Style = 'Marquee' } else { $bar.Style = 'Continuous'; $bar.Value = 0 }
}

function Read-NewLog([string]$phase) {
    $path = Join-Path $script:ReportDir ("PatchSmith-{0}-{1}.log" -f $script:Stamp, $phase)
    if (-not (Test-Path -LiteralPath $path)) { return }
    try {
        $fs = New-Object System.IO.FileStream($path, 'Open', 'Read', 'ReadWrite')
        try {
            if ($fs.Length -le $script:Offsets[$phase]) { return }
            [void]$fs.Seek($script:Offsets[$phase], 'Begin')
            $buf = New-Object byte[] ($fs.Length - $script:Offsets[$phase])
            $n = $fs.Read($buf, 0, $buf.Length)
            $script:Offsets[$phase] += $n
            $text = [System.Text.Encoding]::UTF8.GetString($buf, 0, $n).TrimStart([char]0xFEFF)
            if ($phase -eq 'admin' -and $script:Offsets[$phase] -eq $n) { $text = "`r`n---- administrator phase ----`r`n" + $text }
            $log.AppendText($text)
        } finally { $fs.Dispose() }
    } catch { }   # file briefly locked; try again on the next tick
}

function Start-Run([bool]$install) {
    $script:Stamp = (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 8)
    $script:Offsets = @{ user = 0L; admin = 0L }
    $log.Clear()

    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $script:Engine), '-NoPause', '-RunStamp', $script:Stamp)
    if ($install)             { $a += '-Install' }
    if ($chkDrivers.Checked)  { $a += '-IncludeDrivers' }
    if ($chkFeature.Checked)  { $a += '-IncludeFeatureUpdates' }
    if ($chkPreview.Checked)  { $a += '-IncludePreview' }
    if ($chkSkipWU.Checked)   { $a += '-SkipWindowsUpdate' }
    if ($chkSkipApp.Checked)  { $a += '-SkipApps' }
    if ($chkSkipOff.Checked)  { $a += '-SkipOffice'; $a += '-SkipDefender' }
    if ($chkSkipBrw.Checked)  { $a += '-SkipBrowsers' }

    Set-Busy $true
    if ($install) { $status.Text = 'Installing... approve the administrator prompt when Windows asks. Close browsers and mail first.' }
    else          { $status.Text = 'Checking (read-only)...' }
    $script:Proc = Start-Process -FilePath $script:PowerShell -ArgumentList $a -WindowStyle Hidden -PassThru
    $timer.Start()
}

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 700
$timer.Add_Tick({
    Read-NewLog 'user'
    Read-NewLog 'admin'
    if ($script:Proc -and $script:Proc.HasExited) {
        $timer.Stop()
        Read-NewLog 'user'; Read-NewLog 'admin'
        $code = $script:Proc.ExitCode
        Set-Busy $false
        if ($code -eq 0) { $status.Text = 'Finished. Scroll the log for the Summary; a restart is needed only if it says so.' }
        else             { $status.Text = "Finished with problems (exit $code). Read the log above and the reports folder." }
    }
})

$btnCheck.Add_Click({ Start-Run $false })
$btnInstall.Add_Click({
    $r = [System.Windows.Forms.MessageBox]::Show("Install updates now?`n`nClose browsers, mail and password managers first. PatchSmith will not restart the PC.", 'PatchSmith', 'OKCancel', 'Question')
    if ($r -eq 'OK') { Start-Run $true }
})
$btnReports.Add_Click({
    if (-not (Test-Path -LiteralPath $script:ReportDir)) {
        [void][System.Windows.Forms.MessageBox]::Show('There are no reports yet. Run a check first.', 'PatchSmith', 'OK', 'Information')
        return
    }
    Start-Process -FilePath (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList ('"{0}"' -f $script:ReportDir)
})
$form.Add_FormClosing({
    param($s, $e)
    if ($script:Proc -and -not $script:Proc.HasExited) {
        $r = [System.Windows.Forms.MessageBox]::Show('An update run is still in progress. Closing this window does not stop it. Close anyway?', 'PatchSmith', 'YesNo', 'Warning')
        if ($r -ne 'Yes') { $e.Cancel = $true }
    }
})

[void]$form.ShowDialog()
