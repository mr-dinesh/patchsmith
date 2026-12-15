<#
.SYNOPSIS
    PatchSmith - keeps Windows 10/11, Office, Defender, browsers and apps up to date.

.DESCRIPTION
    The default run is a read-only check. Add -Install to apply updates.
    PatchSmith never restarts the computer; it only tells you when a restart is needed.

    Each task is a "step" with a check part and an install part. Steps run one after
    another and are isolated from each other: an error in one does not stop the rest.
    Everything is written to a log and a short report in
    %ProgramData%\PatchSmith.

    Security notes
      * Install runs the script elevated, so PatchSmith refuses to do that when the
        script (or its folder) can be changed by ordinary users.
      * While elevated it starts only programs from fixed system locations and only
        when they carry a valid signature from the expected publisher.
      * The reports folder is fixed and must be owned by an administrator.

.PARAMETER Install                Apply updates instead of only listing them.
.PARAMETER IncludeDrivers         Also offer driver updates from Windows Update.
.PARAMETER IncludeFeatureUpdates  Also offer feature upgrades (for example Windows 10 to 11).
.PARAMETER IncludePreview         Also offer optional "preview" updates.
.PARAMETER SkipWindowsUpdate      Leave Windows Update out.
.PARAMETER SkipApps               Leave application updates (winget) out.
.PARAMETER SkipOffice             Leave Microsoft Office out.
.PARAMETER SkipDefender           Leave Defender definitions out.
.PARAMETER SkipBrowsers           Leave browsers out.
.PARAMETER AppTimeoutMinutes      Stop the app update run after this many minutes (default 45).
.PARAMETER NoPause                Do not wait for Enter at the end of the administrator window.

.EXAMPLE
    .\PatchSmith.ps1                 # check only
    .\PatchSmith.ps1 -Install        # check and install
#>
[CmdletBinding()]
param(
    [switch]$Install,
    [switch]$IncludeDrivers,
    [switch]$IncludeFeatureUpdates,
    [switch]$IncludePreview,
    [switch]$SkipWindowsUpdate,
    [switch]$SkipApps,
    [switch]$SkipOffice,
    [switch]$SkipDefender,
    [switch]$SkipBrowsers,
    [ValidateRange(1, 600)]
    [int]$AppTimeoutMinutes = 45,

    # Internal: used when PatchSmith relaunches itself with administrator rights.
    [switch]$ElevatedPhase,
    [ValidatePattern('^[0-9]{8}-[0-9]{6}(-[0-9a-f]{8})?$')]
    [string]$RunStamp,
    [switch]$NoPause
)

Set-StrictMode -Version 1.0
$script:Bound = $PSBoundParameters      # the script's own parameters, for the elevated relaunch
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'

$script:Version = '2.0.2'
$script:ReportDir = Join-Path $env:ProgramData 'PatchSmith'
$script:SystemExe = Join-Path $env:SystemRoot 'System32'
$script:Lines = New-Object System.Collections.Generic.List[string]
$script:Todo = New-Object System.Collections.Generic.List[string]
$script:Failures = 0
$script:RestartNeeded = $false

# ============================================================================
#  Output helpers
# ============================================================================
function Show {
    param([string]$Text, [ValidateSet('info', 'ok', 'warn', 'fail')][string]$Level = 'info')
    switch ($Level) {
        'ok'   { $tag = '[ OK ] '; $color = 'Green' }
        'warn' { $tag = '[WARN] '; $color = 'Yellow' }
        'fail' { $tag = '[FAIL] '; $color = 'Red'; $script:Failures++ }
        default { $tag = '       '; $color = 'Gray' }
    }
    $line = $tag + $Text
    $script:Lines.Add($line)
    Write-Host $line -ForegroundColor $color
}

function Show-Heading {
    param([string]$Title)
    $bar = '=' * 68
    Write-Host ''
    Write-Host $bar
    Write-Host ('  ' + $Title)
    Write-Host $bar
    $script:Lines.Add('')
    $script:Lines.Add('== ' + $Title + ' ==')
}

function Add-Todo { param([string]$Text) $script:Todo.Add($Text) }

# ============================================================================
#  Security helpers
# ============================================================================
function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return ([Security.Principal.WindowsPrincipal]$id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# True when Everyone, Authenticated Users or Users may change the file or folder.
function Test-ChangeableByStandardUsers {
    param([string]$Path)
    $risky = @('S-1-1-0', 'S-1-5-11', 'S-1-5-32-545')
    $R = [Security.AccessControl.FileSystemRights]
    $mask = $R::WriteData -bor $R::AppendData -bor $R::Delete -bor $R::DeleteSubdirectoriesAndFiles -bor $R::ChangePermissions -bor $R::TakeOwnership
    try { $aces = (Get-Acl -LiteralPath $Path -ErrorAction Stop).Access }
    catch { return $true }          # cannot read the permissions: treat as unsafe
    foreach ($ace in $aces) {
        if ($ace.AccessControlType -ne 'Allow') { continue }
        try { $sid = $ace.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value }
        catch { $sid = [string]$ace.IdentityReference }
        if (($risky -contains $sid) -and (($ace.FileSystemRights -band $mask) -ne 0)) { return $true }
    }
    return $false
}

function Test-ScriptLocationSafe {
    $self = $PSCommandPath
    if (-not $self) { return $false }
    foreach ($p in @($self, (Split-Path $self -Parent))) {
        if (Test-ChangeableByStandardUsers $p) { return $false }
    }
    return $true
}

# The reports folder must be a real folder owned by an administrator, so a standard
# user cannot redirect what an elevated PatchSmith writes.
function Test-ReportDirTrusted {
    $d = Get-Item -LiteralPath $script:ReportDir -Force -ErrorAction SilentlyContinue
    if (-not $d -or -not $d.PSIsContainer) { return $false }
    if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $false }
    try { $owner = (Get-Acl -LiteralPath $d.FullName -ErrorAction Stop).Owner } catch { return $false }
    return ($owner -match '^(BUILTIN\\Administrators|NT AUTHORITY\\SYSTEM|NT SERVICE\\TrustedInstaller)$')
}

# A program is run with administrator rights only if it is signed by the publisher we expect.
function Test-TrustedProgram {
    param([string]$Path, [string]$Publisher)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $false }
    $sig = Get-AuthenticodeSignature -LiteralPath $Path
    if ($sig.Status -ne 'Valid' -or -not $sig.SignerCertificate) { return $false }
    $subject = $sig.SignerCertificate.Subject -replace '"', ''     # some publishers quote their name
    return ($subject -match [regex]::Escape($Publisher))
}

# ============================================================================
#  Small utilities
# ============================================================================
function Test-RestartPending {
    $keys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
    )
    foreach ($k in $keys) { if (Test-Path $k) { return $true } }
    $sm = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -ErrorAction SilentlyContinue
    return [bool]($sm -and $sm.PSObject.Properties['PendingFileRenameOperations'] -and $sm.PendingFileRenameOperations)
}

function ConvertTo-VersionOrNull {
    param([string]$Text)
    $v = $null
    if ($Text -and [version]::TryParse($Text, [ref]$v)) { return $v }
    return $null
}

function Get-FileVersionOrNull {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return $null }
    return ConvertTo-VersionOrNull (Get-Item -LiteralPath $Path).VersionInfo.ProductVersion
}

function Get-FirstExisting {
    param([string[]]$Paths)
    foreach ($p in $Paths) { if ($p -and (Test-Path -LiteralPath $p)) { return $p } }
    return $null
}

# ============================================================================
#  Step: this computer
# ============================================================================
function Step-System {
    param([bool]$Apply)
    Show-Heading 'This computer'
    $os = Get-CimInstance Win32_OperatingSystem
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $disp = if ($cv.PSObject.Properties['DisplayVersion']) { $cv.DisplayVersion } else { $cv.ReleaseId }
    Show ("{0} - {1}" -f $env:COMPUTERNAME, $os.Caption)
    Show ("Version {0}, build {1}.{2}" -f $disp, $cv.CurrentBuild, $cv.UBR)
    Show ("Last started {0}" -f $os.LastBootUpTime.ToString('yyyy-MM-dd HH:mm'))

    $last = Get-HotFix -ErrorAction SilentlyContinue | Where-Object { $_.InstalledOn } | Sort-Object InstalledOn -Descending | Select-Object -First 1
    if ($last) {
        $days = [int]((Get-Date) - $last.InstalledOn).TotalDays
        $lvl = if ($days -gt 45) { 'warn' } else { 'ok' }
        Show ("Latest Windows update: {0}, {1} days ago" -f $last.HotFixID, $days) $lvl
        if ($days -gt 45) { Add-Todo 'Windows has not been updated for over 45 days.' }
    } else {
        Show 'Could not read the list of installed Windows updates.' 'warn'
    }
    if (Test-RestartPending) {
        $script:RestartNeeded = $true
        Show 'A restart is already waiting from earlier updates.' 'warn'
    }
}

# ============================================================================
#  Step: Microsoft Defender
# ============================================================================
function Step-Defender {
    param([bool]$Apply)
    Show-Heading 'Microsoft Defender'
    try { $mp = Get-MpComputerStatus -ErrorAction Stop }
    catch { Show 'Defender status is not available (another antivirus may be in charge).' 'warn'; return }

    $rt = [bool]$mp.RealTimeProtectionEnabled
    Show ("Real-time protection: {0}" -f $(if ($rt) { 'on' } else { 'OFF' })) $(if ($rt) { 'ok' } else { 'warn' })
    if (-not $rt) { Add-Todo 'Defender real-time protection is off.' }
    $age = [int]$mp.AntivirusSignatureAge
    Show ("Virus definitions: {0}, {1} day(s) old" -f $mp.AntivirusSignatureVersion, $age) $(if ($age -gt 3) { 'warn' } else { 'ok' })

    if (-not $Apply) { return }
    try {
        Update-MpSignature -ErrorAction Stop
        Show ("Definitions refreshed, now {0}" -f (Get-MpComputerStatus).AntivirusSignatureVersion) 'ok'
        Add-Todo 'Defender: definitions refreshed.'
    } catch {
        Show ("Could not refresh definitions: {0}" -f $_.Exception.Message) 'fail'
    }
}

# ============================================================================
#  Step: Microsoft Office (Click-to-Run)
# ============================================================================
function Step-Office {
    param([bool]$Apply)
    Show-Heading 'Microsoft Office'
    $cfg = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration' -ErrorAction SilentlyContinue
    if (-not $cfg) { Show 'Office (Click-to-Run) is not installed. Nothing to do.'; return }
    Show ("{0}, version {1}" -f $cfg.ProductReleaseIds, $cfg.VersionToReport)
    if (-not $Apply) { Show 'Office updates itself. Install asks it to check right now.'; return }

    $client = Join-Path ${env:ProgramFiles} 'Common Files\Microsoft Shared\ClickToRun\OfficeC2RClient.exe'
    if (-not (Test-TrustedProgram $client 'O=Microsoft Corporation')) {
        Show 'The Office update program is missing or not signed by Microsoft, so it was not started.' 'warn'
        return
    }
    try {
        Start-Process -FilePath $client -ArgumentList '/update', 'user', 'displaylevel=false', 'forceappshutdown=false'
        Show 'Asked Office to check for updates. It finishes in the background.' 'ok'
        Add-Todo 'Office: update check started (finishes in the background).'
    } catch {
        Show ("Could not start the Office update: {0}" -f $_.Exception.Message) 'fail'
    }
}

# ============================================================================
#  Step: Windows Update
# ============================================================================
function Get-WindowsUpdateList {
    $session = New-Object -ComObject Microsoft.Update.Session
    $query = 'IsInstalled=0 and IsHidden=0'
    if (-not $IncludeDrivers) { $query += " and Type='Software'" }
    $hits = $session.CreateUpdateSearcher().Search($query).Updates

    $all = @()
    for ($i = 0; $i -lt $hits.Count; $i++) {
        $u = $hits.Item($i)
        $cats = @(for ($c = 0; $c -lt $u.Categories.Count; $c++) { $u.Categories.Item($c).Name })
        $kind = 'Update'
        if ($cats -contains 'Upgrades') { $kind = 'Feature upgrade' }
        elseif ($u.Type -eq 2) { $kind = 'Driver' }
        elseif ($u.Title -match 'Preview') { $kind = 'Preview' }
        $all += [pscustomobject]@{ Title = $u.Title; Kind = $kind; SizeMB = [math]::Round($u.MaxDownloadSize / 1MB, 1); Com = $u }
    }
    $wanted = @($all | Where-Object { ($_.Kind -ne 'Feature upgrade' -or $IncludeFeatureUpdates) -and ($_.Kind -ne 'Preview' -or $IncludePreview) })
    $held = @($all | Where-Object { $wanted -notcontains $_ })
    return [pscustomobject]@{ Session = $session; Wanted = $wanted; Held = $held }
}

function Step-WindowsUpdate {
    param([bool]$Apply)
    Show-Heading 'Windows Update'
    Show 'Looking for updates (this can take a few minutes)...'
    try { $r = Get-WindowsUpdateList }
    catch { Show ("Windows Update search failed: {0}" -f $_.Exception.Message) 'fail'; return }

    foreach ($h in $r.Held) { Show ("Held back ({0}): {1}" -f $h.Kind, $h.Title) }
    if ($r.Wanted.Count -eq 0) {
        Show 'Windows is up to date. Nothing to install.' 'ok'
        Add-Todo 'Windows Update: nothing pending.'
        return
    }
    foreach ($u in $r.Wanted) { Show ("{0}  [{1}, {2} MB]" -f $u.Title, $u.Kind, $u.SizeMB) }
    if (-not $Apply) { Add-Todo ("Windows Update: {0} update(s) available." -f $r.Wanted.Count); return }

    $toGet = New-Object -ComObject Microsoft.Update.UpdateColl
    foreach ($u in $r.Wanted) {
        if (-not $u.Com.EulaAccepted) { $u.Com.AcceptEula() }
        [void]$toGet.Add($u.Com)
    }
    Show 'Downloading...'
    $dl = $r.Session.CreateUpdateDownloader()
    $dl.Updates = $toGet
    [void]$dl.Download()

    $ready = New-Object -ComObject Microsoft.Update.UpdateColl
    for ($i = 0; $i -lt $toGet.Count; $i++) { if ($toGet.Item($i).IsDownloaded) { [void]$ready.Add($toGet.Item($i)) } }
    if ($ready.Count -eq 0) { Show 'Nothing could be downloaded.' 'fail'; return }

    Show ("Installing {0} update(s)..." -f $ready.Count)
    $inst = $r.Session.CreateUpdateInstaller()
    $inst.Updates = $ready
    $res = $inst.Install()

    $words = @{ 2 = 'installed'; 3 = 'installed with warnings'; 4 = 'FAILED'; 5 = 'cancelled' }
    $good = 0
    for ($i = 0; $i -lt $ready.Count; $i++) {
        $code = [int]$res.GetUpdateResult($i).ResultCode
        $ok = ($code -eq 2 -or $code -eq 3)
        if ($ok) { $good++ }
        $word = if ($words.ContainsKey($code)) { $words[$code] } else { "code $code" }
        Show ("{0}: {1}" -f $ready.Item($i).Title, $word) $(if ($ok) { 'ok' } else { 'fail' })
    }
    Add-Todo ("Windows Update: {0} of {1} installed." -f $good, $ready.Count)
    if ($res.RebootRequired) {
        $script:RestartNeeded = $true
        Show 'These updates need a restart to finish.' 'warn'
    }
}

# ============================================================================
#  Step: browsers
# ============================================================================
function Get-BrowserList {
    $pf = ${env:ProgramFiles}; $pf86 = ${env:ProgramFiles(x86)}; $la = $env:LOCALAPPDATA
    # Updaters are only ever taken from Program Files: a per-user folder is writable by
    # the user and must not be run with administrator rights.
    return @(
        @{ Name = 'Microsoft Edge'; Process = 'msedge'; Publisher = 'O=Microsoft Corporation'
           Exe = @("$pf86\Microsoft\Edge\Application\msedge.exe", "$pf\Microsoft\Edge\Application\msedge.exe")
           Updater = @("$pf86\Microsoft\EdgeUpdate\MicrosoftEdgeUpdate.exe") },
        @{ Name = 'Brave'; Process = 'brave'; Publisher = 'O=Brave Software'
           Exe = @("$pf\BraveSoftware\Brave-Browser\Application\brave.exe", "$la\BraveSoftware\Brave-Browser\Application\brave.exe")
           Updater = @("$pf86\BraveSoftware\Update\BraveUpdate.exe") },
        @{ Name = 'Google Chrome'; Process = 'chrome'; Publisher = 'O=Google LLC'
           Exe = @("$pf\Google\Chrome\Application\chrome.exe", "$pf86\Google\Chrome\Application\chrome.exe", "$la\Google\Chrome\Application\chrome.exe")
           Updater = @("$pf86\Google\Update\GoogleUpdate.exe") },
        @{ Name = 'Mozilla Firefox'; Process = 'firefox'; Publisher = 'O=Mozilla Corporation'
           Exe = @("$pf\Mozilla Firefox\firefox.exe", "$pf86\Mozilla Firefox\firefox.exe")
           Updater = @() }
    )
}

# Chromium browsers keep one folder per installed version beside the program file.
# A folder newer than the program means an update is downloaded but not yet in use.
function Get-StagedVersion {
    param([string]$ExePath)
    $best = $null
    foreach ($d in Get-ChildItem -LiteralPath (Split-Path $ExePath -Parent) -Directory -ErrorAction SilentlyContinue) {
        $v = ConvertTo-VersionOrNull $d.Name
        if ($v -and (-not $best -or $v -gt $best)) { $best = $v }
    }
    return $best
}

function Step-Browsers {
    param([bool]$Apply)
    Show-Heading 'Browsers'
    $seen = 0
    foreach ($b in Get-BrowserList) {
        $exe = Get-FirstExisting $b.Exe
        if (-not $exe) { continue }
        $seen++
        $before = Get-FileVersionOrNull $exe
        $open = if (Get-Process -Name $b.Process -ErrorAction SilentlyContinue) { ' (open)' } else { '' }
        Show ("{0} {1}{2}" -f $b.Name, $before, $open)

        if ($Apply -and $b.Updater.Count -gt 0) {
            $upd = Get-FirstExisting $b.Updater
            if (-not $upd) {
                Show ("{0}: no machine-wide updater found; the browser updates itself when opened." -f $b.Name)
            } elseif (-not (Test-TrustedProgram $upd $b.Publisher)) {
                Show ("{0}: its updater is not signed by {1}, so it was not started." -f $b.Name, $b.Publisher.Substring(2)) 'warn'
            } else {
                try {
                    $p = Start-Process -FilePath $upd -ArgumentList '/ua', '/installsource', 'scheduler' -PassThru -WindowStyle Hidden
                    if (-not $p.WaitForExit(180000)) { Show ("{0}: the updater is still working; leaving it." -f $b.Name) 'warn' }
                } catch {
                    Show ("{0}: could not start its updater ({1})" -f $b.Name, $_.Exception.Message) 'warn'
                }
            }
        }

        if ($b.Updater.Count -gt 0) {
            $staged = Get-StagedVersion $exe
            $now = Get-FileVersionOrNull $exe
            if ($staged -and $now -and $staged -gt $now) {
                Show ("{0}: version {1} is downloaded. Close and reopen the browser to use it." -f $b.Name, $staged) 'warn'
                Add-Todo ("{0}: reopen the browser to finish updating to {1}." -f $b.Name, $staged)
            } elseif ($Apply -and $before -and $now -and $now -gt $before) {
                Show ("{0}: updated to {1}" -f $b.Name, $now) 'ok'
            }
        } else {
            Show ("{0} updates itself in the background." -f $b.Name)
        }
    }
    if ($seen -eq 0) { Show 'No supported browsers found.' }
    elseif (-not $Apply) { Add-Todo 'Browsers: versions listed; Install asks each one to update.' }
}

# ============================================================================
#  Step: applications (winget)
# ============================================================================
# winget is only used from the places Windows installs it, never from a random PATH entry.
function Get-WingetExe {
    $c = Get-Command winget.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $c) { return $null }
    $ok = @((Join-Path ${env:ProgramFiles} 'WindowsApps'), (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps'))
    foreach ($root in $ok) { if ($c.Source.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { return $c.Source } }
    return $null
}

# winget prints a fixed-width table; read it using the column position of each header word.
function Get-OutdatedApps {
    param([string]$Winget)
    [Console]::OutputEncoding = [Text.Encoding]::UTF8
    $text = & $Winget upgrade --include-unknown --accept-source-agreements --disable-interactivity 2>&1 | Out-String
    $rows = $text -split "`r?`n"
    $head = $rows | Where-Object { $_ -match '^Name\s+Id\s+Version' } | Select-Object -First 1
    if (-not $head) { return @() }
    $iId = $head.IndexOf('Id'); $iVer = $head.IndexOf('Version'); $iAvail = $head.IndexOf('Available')
    if ($iAvail -lt 0) { return @() }
    $apps = @()
    for ($i = [array]::IndexOf($rows, $head) + 2; $i -lt $rows.Count; $i++) {
        $r = $rows[$i]
        if ($r.Length -le $iAvail -or $r -match 'upgrades? available') { break }
        $apps += [pscustomobject]@{
            Name = $r.Substring(0, $iId).Trim()
            Id = $r.Substring($iId, $iVer - $iId).Trim()
            Current = $r.Substring($iVer, $iAvail - $iVer).Trim()
            Latest = ($r.Substring($iAvail).Trim() -split '\s+')[0]
        }
    }
    return $apps
}

function Read-Appended {
    param([string]$Path, [long]$From)
    $fs = $null
    try {
        $fs = New-Object IO.FileStream($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        if ($fs.Length -le $From) { return [pscustomobject]@{ Text = ''; Next = $From } }
        [void]$fs.Seek($From, [IO.SeekOrigin]::Begin)
        $buf = New-Object byte[] ($fs.Length - $From)
        $n = $fs.Read($buf, 0, $buf.Length)
        return [pscustomobject]@{ Text = [Text.Encoding]::UTF8.GetString($buf, 0, $n); Next = $From + $n }
    } catch {
        return [pscustomobject]@{ Text = ''; Next = $From }
    } finally {
        if ($fs) { $fs.Dispose() }
    }
}

# Print winget's output but drop its progress bars and spinner lines.
function Write-AppOutput {
    param([string]$Text)
    $bar = '[' + [char]0x2588 + [char]0x2592 + ']'
    foreach ($ln in ($Text -split "`r?`n|`r")) {
        $t = $ln.Trim()
        if ($t.Length -ge 4 -and $t -match '[A-Za-z]{3}' -and $t -notmatch $bar) { Write-Host ('       ' + $t) }
    }
}

function Invoke-WithTimeLimit {
    param([string]$Exe, [string[]]$Arguments, [int]$Minutes)
    $capture = Join-Path $env:TEMP ('patchsmith-' + [guid]::NewGuid().ToString('N') + '.txt')
    $proc = Start-Process -FilePath $Exe -ArgumentList $Arguments -NoNewWindow -PassThru -RedirectStandardOutput $capture
    $null = $proc.Handle          # keeps the exit code readable after the process ends
    $pos = 0L
    $deadline = (Get-Date).AddMinutes($Minutes)
    $timedOut = $false
    while (-not $proc.HasExited) {
        if ((Get-Date) -ge $deadline) { $timedOut = $true; break }
        $chunk = Read-Appended $capture $pos
        $pos = $chunk.Next
        Write-AppOutput $chunk.Text
        Start-Sleep -Milliseconds 800
    }
    if ($timedOut) {
        & (Join-Path $script:SystemExe 'taskkill.exe') /PID $proc.Id /T /F | Out-Null
    } else {
        Write-AppOutput (Read-Appended $capture $pos).Text
    }
    $code = $null
    if (-not $timedOut) { $code = $proc.ExitCode }
    Remove-Item -LiteralPath $capture -Force -ErrorAction SilentlyContinue
    return [pscustomobject]@{ TimedOut = $timedOut; ExitCode = $code }
}

function Step-Apps {
    param([bool]$Apply)
    Show-Heading 'Applications (winget)'
    $wg = Get-WingetExe
    if (-not $wg) {
        Show 'winget was not found in a trusted location, so apps were not checked. Install "App Installer" from the Microsoft Store.' 'warn'
        return
    }
    $outdated = @(Get-OutdatedApps $wg)
    if ($outdated.Count -eq 0) {
        Show 'All apps that winget knows about are up to date.' 'ok'
        Add-Todo 'Apps: all up to date.'
        return
    }
    foreach ($a in $outdated) { Show ("{0}  {1} -> {2}" -f $a.Name, $a.Current, $a.Latest) }
    if (-not $Apply) { Add-Todo ("Apps: {0} update(s) available." -f $outdated.Count); return }

    Show ("Updating {0} app(s). Giving up after {1} minutes." -f $outdated.Count, $AppTimeoutMinutes)
    $run = Invoke-WithTimeLimit -Exe $wg -Minutes $AppTimeoutMinutes -Arguments @(
        'upgrade', '--all', '--include-unknown', '--silent',
        '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
    if ($run.TimedOut) {
        Show ("The app update run took longer than {0} minutes and was stopped." -f $AppTimeoutMinutes) 'warn'
    } elseif ($run.ExitCode -ne 0) {
        Show ("winget finished with code {0}. Some apps may have failed; often they were open." -f $run.ExitCode) 'warn'
    }

    $left = @(Get-OutdatedApps $wg)
    if ($left.Count -eq 0) {
        Show 'Every app is now up to date.' 'ok'
        Add-Todo 'Apps: all updated.'
    } else {
        $names = ($left | ForEach-Object { $_.Name }) -join ', '
        Show ("Still out of date: {0}. Apps that were open finish updating after you close and reopen them; apps with a broken download link need a manual update." -f $names) 'warn'
        Add-Todo ("Apps: {0} updated; still listed as out of date: {1} (close and reopen them, or update by hand)." -f [math]::Max(0, $outdated.Count - $left.Count), $names)
    }
}

# ============================================================================
#  Run plan and elevation
# ============================================================================
function Get-Plan {
    return @(
        @{ Name = 'This computer';             Skip = $false;             Run = { param($a) Step-System $a } },
        @{ Name = 'Microsoft Defender';        Skip = $SkipDefender;      Run = { param($a) Step-Defender $a } },
        @{ Name = 'Microsoft Office';          Skip = $SkipOffice;        Run = { param($a) Step-Office $a } },
        @{ Name = 'Windows Update';            Skip = $SkipWindowsUpdate; Run = { param($a) Step-WindowsUpdate $a } },
        @{ Name = 'Browsers';                  Skip = $SkipBrowsers;      Run = { param($a) Step-Browsers $a } },
        @{ Name = 'Applications (winget)';     Skip = $SkipApps;          Run = { param($a) Step-Apps $a } }
    )
}

function Start-ElevatedCopy {
    param([string]$Stamp)
    $argv = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $PSCommandPath),
              '-Install', '-ElevatedPhase', '-RunStamp', $Stamp)
    if ($NoPause) { $argv += '-NoPause' }
    foreach ($k in $script:Bound.Keys) {
        if ($k -in 'Install', 'ElevatedPhase', 'RunStamp', 'NoPause') { continue }
        $v = $script:Bound[$k]
        if ($v -is [System.Management.Automation.SwitchParameter]) { if ($v.IsPresent) { $argv += "-$k" } }
        else { $argv += "-$k"; $argv += [string][int]$v }     # the only value parameter is an integer
    }
    $ps = Join-Path $script:SystemExe 'WindowsPowerShell\v1.0\powershell.exe'
    try {
        $p = Start-Process -FilePath $ps -ArgumentList $argv -Verb RunAs -PassThru -Wait
        return $p.ExitCode
    } catch {
        Write-Host ('Administrator approval was not given: ' + $_.Exception.Message) -ForegroundColor Yellow
        return -1
    }
}

# ============================================================================
#  Main
# ============================================================================
$isAdmin = Test-IsAdmin
$phase = if ($isAdmin) { 'admin' } else { 'user' }
$stamp = if ($RunStamp) { $RunStamp } else { (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + ([guid]::NewGuid().ToString('N').Substring(0, 8)) }

if (-not (Test-Path -LiteralPath $script:ReportDir)) {
    New-Item -ItemType Directory -Path $script:ReportDir -Force | Out-Null
}
if ($isAdmin -and -not (Test-ReportDirTrusted)) {
    Write-Host ("[FAIL] {0} is not a trusted folder (it must be a normal folder owned by an administrator)." -f $script:ReportDir) -ForegroundColor Red
    Write-Host '       Run the PatchSmith setup again, or delete that folder and start PatchSmith once more.'
    if ($ElevatedPhase -and -not $NoPause) { [void](Read-Host 'Press Enter to close') }
    exit 1
}
if ($Install -and -not (Test-ScriptLocationSafe)) {
    Write-Host '[FAIL] PatchSmith will not install updates from here: this script or its folder can be changed by ordinary users.' -ForegroundColor Red
    Write-Host '       Install PatchSmith with its setup program (it goes to Program Files), then try again.'
    if ($ElevatedPhase -and -not $NoPause) { [void](Read-Host 'Press Enter to close') }
    exit 1
}

$logPath = Join-Path $script:ReportDir ("PatchSmith-{0}-{1}.log" -f $stamp, $phase)
$reportPath = Join-Path $script:ReportDir ("PatchSmith-{0}-{1}-report.txt" -f $stamp, $phase)

# --- user phase of an install: just ask for administrator rights and wait ----------
if ($Install -and -not $isAdmin) {
    Start-Transcript -Path $logPath -NoClobber | Out-Null
    Write-Host ("PatchSmith {0} - install requested. Asking Windows for administrator approval..." -f $script:Version)
    $code = Start-ElevatedCopy -Stamp $stamp
    $adminLog = Join-Path $script:ReportDir ("PatchSmith-{0}-admin.log" -f $stamp)
    if ($code -eq 0 -and (Test-Path -LiteralPath $adminLog)) {
        Write-Host 'The administrator part finished. Its log is shown above.'
    } else {
        if ($code -eq 0) { $code = 1 }
        Write-Host ("[FAIL] The administrator part did not complete (exit code {0})." -f $code) -ForegroundColor Red
    }
    Stop-Transcript | Out-Null
    exit $(if ($code -eq 0) { 0 } else { 1 })
}

# --- the real work -------------------------------------------------------------------
Start-Transcript -Path $logPath -NoClobber | Out-Null
try {
    $mode = if ($Install) { 'INSTALL' } else { 'CHECK ONLY (nothing is changed)' }
    Show-Heading ("PatchSmith {0} - {1}" -f $script:Version, $mode)
    Show ("Run started {0}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm'))

    foreach ($step in Get-Plan) {
        if ($step.Skip) { Show-Heading $step.Name; Show 'Skipped as requested.'; continue }
        try { & $step.Run $Install.IsPresent }
        catch { Show ("{0} stopped with an error: {1}" -f $step.Name, $_.Exception.Message) 'fail' }
    }

    Show-Heading 'Summary'
    foreach ($t in $script:Todo) { Show $t }
    if ($script:RestartNeeded) { Show 'RESTART NEEDED to finish updates. PatchSmith never restarts the PC by itself.' 'warn' }
    if (-not $Install) { Show "This was a check only. Use 'Install updates' (or -Install) to apply updates." }
    if ($script:Failures -gt 0) { Show ("{0} problem(s) were reported above." -f $script:Failures) 'fail' }

    $script:Lines | Set-Content -LiteralPath $reportPath -Encoding UTF8
    Write-Host ''
    Write-Host ("Report: {0}" -f $reportPath)
    Write-Host ("Log:    {0}" -f $logPath)
} finally {
    Stop-Transcript | Out-Null
}

if ($ElevatedPhase -and -not $NoPause) { [void](Read-Host 'Press Enter to close') }
exit $(if ($script:Failures -gt 0) { 1 } else { 0 })
