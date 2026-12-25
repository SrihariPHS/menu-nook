# Nook and Flick together on a PC, as somebody would meet them: Connect in Nook puts Flick in place, Flick asks before Nook may show it,
# and from then on opening either one brings out the same pill. Everything has a home of its own, but Flick's program goes where it
# always goes, so this only runs on GitHub's machines.
param([string]$Nook = 'build\Nook', [string]$Out = 'build\flick')
$ErrorActionPreference = 'Stop'
if (-not $env:CI) { throw 'This installs and removes Flick, so it only runs on a machine made for it.' }
Set-Location (Join-Path $PSScriptRoot '..\..')
& scripts\windows\desktop.ps1
New-Item $Out -ItemType Directory -Force | Out-Null
$Out = (Resolve-Path $Out).Path; $Nook = (Resolve-Path $Nook).Path
$home_ = Join-Path ([IO.Path]::GetTempPath()) "nook-flick-$PID"; $data = "$home_\Nook"; $his = "$home_\Flick"
New-Item $data, $his, "$home_\Local" -ItemType Directory -Force | Out-Null
$env:NOOK_DATA = $data; $env:NOOK_LOG = '1'; $env:FLICK_DATA = $his; $env:FLICK_LOCAL = "$home_\Local"; $env:FLICK_FAKE_AGENT = '1'; $env:FLICK_NOOK = "$Nook\Nook.exe"
$flick = "$env:LOCALAPPDATA\Programs\Flick\Flick.exe"; $log = "$home_\Local\flick.log"
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, UIAutomationClient, UIAutomationTypes
Add-Type @'
using System; using System.Runtime.InteropServices; using System.Text;
public static class Look {
  delegate bool Each(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(Each f, IntPtr l);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowTextW(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowW(string c, string t);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowExW(IntPtr p, IntPtr a, string c, string t);
  [DllImport("user32.dll")] static extern bool PostMessageW(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr v);
  public static void Ready() { SetProcessDpiAwarenessContext((IntPtr)(-4)); }
  public static bool Shown(string t) { bool f = false; EnumWindows((h, l) => { var s = new StringBuilder(200); GetWindowTextW(h, s, 200); if (IsWindowVisible(h) && s.ToString() == t) f = true; return !f; }, IntPtr.Zero); return f; }
  public static uint Front() { uint p; GetWindowThreadProcessId(GetForegroundWindow(), out p); return p; }
  static void Close(string c) { var h = IntPtr.Zero; while ((h = FindWindowExW(IntPtr.Zero, h, c, null)) != IntPtr.Zero) PostMessageW(h, 16, IntPtr.Zero, IntPtr.Zero); }
  public static void CloseNook() { Close("NookDesk"); }
  public static void CloseFlick() { Close("Flick.Host"); }
}
'@
[Look]::Ready()
$script:n = 0; $script:kept = @()
function Wait($s) { Start-Sleep -Milliseconds ([int]($s * 1000)) }
function See($name) {
    $script:n++; $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $i = [System.Drawing.Bitmap]::new($b.Width, $b.Height); $g = [System.Drawing.Graphics]::FromImage($i)
    $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size); $i.Save(('{0}\{1:d2}-{2}.png' -f $Out, $script:n, $name)); $g.Dispose(); $i.Dispose()
}
function Check($what, $ok, $said = '') { Write-Host ("{0}  {1}{2}" -f $(if ($ok) { 'ok  ' } else { 'FAIL' }), $what, $(if ($said -and -not $ok) { ": $said" })); $script:kept += [bool]$ok; if (-not $ok) { See ('failed-' + ($what -replace '[^\w]+', '-')) } }
function Until($what, $seconds, [scriptblock]$ok, [scriptblock]$said = { '' }) { $end = (Get-Date).AddSeconds($seconds); while ((Get-Date) -lt $end) { if (& $ok) { return (Check $what $true) }; Wait 0.25 }; Check $what $false (& $said) }
function Ask { $o = & "$Nook\nook.com" @args 2>&1 | Out-String; $o.Trim() }
function Status { try { Ask flick --json | ConvertFrom-Json } catch { $null } }
function Said { Get-Content $log -Raw -ErrorAction Ignore }
function Times($what) { ([regex]::Matches([string](Said), [regex]::Escape($what))).Count }
function Procs($name) { @(Get-Process $name -ErrorAction Ignore | Where-Object { $name -ne 'Nook' -or $_.Path -eq "$Nook\Nook.exe" }) }
function Change($file, [hashtable]$with) {
    $v = if (Test-Path $file) { Get-Content $file -Raw | ConvertFrom-Json -AsHashtable } else { @{} }
    foreach ($k in $with.Keys) { $v[$k] = $with[$k] }; $v | ConvertTo-Json -Depth 9 | Set-Content $file -Encoding utf8NoBOM
}
function Button($name) {
    $all = [Windows.Automation.AutomationElement]::RootElement.FindAll('Descendants', [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty, $name))
    foreach ($b in $all) { try { $b.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke(); return $true } catch {} }
    $false
}
# Does what brings the pill out, on a desktop somebody has touched. If one of the machine's own windows has the keyboard instead, that
# goes and it is done again; anything else is a finding.
function Front([scriptblock]$how) {
    foreach ($k in 1..4) {
        if ([Machine]::Clear()) { Write-Host 'Closed a window of the machine''s own'; Wait 1 }
        [Machine]::Touch(500, 900); & $how; Write-Host "In front: $([Machine]::InFront())"
        if ((Procs Nook).Id -contains [Look]::Front() -or -not [Machine]::Clear()) { return }
        Write-Host 'That was in the way'; Wait 1
    }
}
function Quit($what) { if ($what -eq 'Nook') { [Look]::CloseNook() } else { [Look]::CloseFlick() }; foreach ($k in 1..40) { if (-not (Procs $what)) { return }; Wait 0.2 }; Check "$what quits when asked" $false }

try {
    Change "$data\settings.json" @{ 'general.onboarded' = $true; 'general.carried' = $true; 'notch.open' = 'hover' }
    Start-Process "$Nook\Nook.exe"; Wait 4
    $s = Status
    Check 'Flick comes with Nook, and is left alone until you connect it' ($s.comesWithNook -and -not $s.running -and -not $s.inNotch -and -not (Test-Path $flick)) ($s | ConvertTo-Json -Compress)

    # Connecting it, which is what the button does.
    [void](Ask flick on)
    Until 'Connecting puts Flick in place' 40 { Test-Path $flick }
    Until 'and opens it on its first steps' 25 { [Look]::Shown('Flick settings') } { Said }
    Wait 3; See 'connected-first-steps'
    Check 'It doesn''t put an icon on the desktop' (-not (Test-Path (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Flick.lnk')))
    Check 'Nook doesn''t ask about itself meanwhile' (-not (Button 'Allow'))
    Quit Flick

    # Set up, and opened by somebody with Nook closed.
    Quit Nook
    Change "$his\settings.json" @{ welcomed = $true; pill_open = $true; approved = @('app|notepad') }
    Start-Process $flick
    Until 'Opening Flick starts Nook' 15 { (Procs Nook).Count -eq 1 }
    Until 'and Flick asks before Nook may show it' 20 { [bool]([Windows.Automation.AutomationElement]::RootElement.FindFirst('Descendants', [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty, 'Don''t allow'))) } { Said }
    See 'may-nook-show-flick'
    Check 'with no second pill behind the question' (-not [Look]::Shown('Flick pill'))
    Check 'Allow can be pressed' (Button 'Allow')
    Until 'Nook shows Flick' 15 { (Times 'nook attached') -ge 1 } { Said }
    Wait 1.5; See 'flick-in-nook'
    Check 'and there is one pill' (-not [Look]::Shown('Flick pill'))

    # A task, typed into Nook's pill and done by Flick.
    Front { [void](Ask flick open); Wait 1.5 }
    Check 'The pill in Nook takes the keyboard' ((Procs Nook).Id -contains [Look]::Front()) ([Look]::Front())
    [System.Windows.Forms.SendKeys]::SendWait('open notepad and type hello'); Wait 0.6; See 'typed-in-nook'; [System.Windows.Forms.SendKeys]::SendWait('{ENTER}')
    Until 'What is typed in Nook is done by Flick' 40 { (Said) -match 'task finished: verified' } { Said }
    Wait 1; See 'done'
    Get-Process notepad -ErrorAction Ignore | Stop-Process -Force -ErrorAction Ignore

    # Nook goes, and Flick is still there. Nook comes back, and so does the one pill.
    Quit Nook
    Until 'Without Nook, Flick has its own pill' 10 { [Look]::Shown('Flick pill') }; See 'nook-closed'
    $was = Times 'nook attached'
    Start-Process "$Nook\Nook.exe"
    Until 'Nook coming back takes it again without asking' 15 { (Times 'nook attached') -gt $was } { Said }
    Wait 1; Check 'and there is one pill again' (-not [Look]::Shown('Flick pill'))

    # Opened again while both are here.
    Front { Start-Process $flick; Wait 2 }; See 'opened-again'
    # The stand-in for Codex is Flick.exe too, started by Flick with --fake-codex.
    $open = @(Get-CimInstance Win32_Process -Filter "Name = 'Flick.exe'" | Where-Object { $_.CommandLine -notmatch '--fake-codex' })
    Check 'Opening Flick again brings out the same one' ($open.Count -eq 1 -and -not [Look]::Shown('Flick pill')) "$($open.CommandLine -join '; ')"
    Check 'and it takes the keyboard' ((Procs Nook).Id -contains [Look]::Front()) ([Look]::Front())

    # Windows starting both.
    Quit Flick; Quit Nook; $was = Times 'nook attached'
    Start-Process $flick -ArgumentList '--login'; Wait 2
    Check 'Signing in to Windows opens nothing by itself' ((Procs Nook).Count -eq 0 -and -not [Look]::Shown('Flick pill'))
    Start-Process "$Nook\Nook.exe"
    Until 'and they find each other' 15 { (Times 'nook attached') -gt $was } { Said }

    # Disconnected.
    [void](Ask flick off)
    Until 'Disconnecting gives Flick its own pill' 10 { [Look]::Shown('Flick pill') }; See 'disconnected'
    Quit Flick; Quit Nook; Start-Process $flick; Wait 3
    Check 'and then opening Flick leaves Nook out of it' ((Procs Nook).Count -eq 0 -and [Look]::Shown('Flick pill')); See 'on-its-own'

    # Nook gone from the PC.
    Change "$data\settings.json" @{ 'flick.show' = $true }; Quit Flick; $env:FLICK_NOOK = "$home_\gone\Nook.exe"
    Start-Process $flick; Wait 3
    Check 'Without Nook on the PC, Flick opens as always' ([Look]::Shown('Flick pill'))
    Quit Flick
} finally {
    [Look]::CloseFlick(); [Look]::CloseNook(); Wait 1
    Copy-Item $log $Out -ErrorAction Ignore; Copy-Item "$data\host.log" $Out -ErrorAction Ignore
    if (Test-Path $flick) { Start-Process $flick -ArgumentList '--uninstall', '--quiet' -Wait }
    Get-Content $log -Tail 60 -ErrorAction Ignore
}
Write-Host "$(@($kept | Where-Object { $_ }).Count) of $($kept.Count) checks passed"
if ($kept -contains $false) { exit 1 }
