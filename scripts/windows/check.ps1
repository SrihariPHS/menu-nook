# Uses Nook as somebody would, with a home of its own: points at it, types, clicks, copies, opens a book and a website, quits and
# comes back. Each step is checked through Nook's own commands and kept as a picture.
param([string]$Nook = 'build\Nook', [string]$Out = 'build\check')
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..\..')
& scripts\windows\desktop.ps1
New-Item $Out -ItemType Directory -Force | Out-Null
$Out = (Resolve-Path $Out).Path; $Nook = (Resolve-Path $Nook).Path
$data = Join-Path ([IO.Path]::GetTempPath()) "nook-check-$PID"
New-Item $data -ItemType Directory -Force | Out-Null
$env:NOOK_DATA = $data; $env:NOOK_LOG = '1'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @'
using System; using System.Runtime.InteropServices; using System.Text;
public static class Hand {
  [StructLayout(LayoutKind.Sequential)] struct M { public int dx, dy; public uint data, flags, time; public IntPtr extra; }
  [StructLayout(LayoutKind.Sequential)] struct K { public ushort vk, scan; public uint flags, time; public IntPtr extra; }
  [StructLayout(LayoutKind.Explicit)] struct U { [FieldOffset(0)] public M m; [FieldOffset(0)] public K k; }
  [StructLayout(LayoutKind.Sequential)] struct I { public uint type; public U u; }
  [DllImport("user32.dll", SetLastError = true)] static extern uint SendInput(uint n, I[] i, int size);
  [DllImport("user32.dll")] static extern int GetSystemMetrics(int i);
  [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr v);
  static void Go(I i) { SendInput(1, new[] { i }, Marshal.SizeOf(typeof(I))); }
  static void Mouse(int x, int y, uint data, uint flags) { var i = new I { type = 0 }; i.u.m = new M { dx = x, dy = y, data = data, flags = flags }; Go(i); }
  public static void Move(int x, int y) { Mouse(x * 65536 / GetSystemMetrics(0) + 1, y * 65536 / GetSystemMetrics(1) + 1, 0, 0x8001); }
  public static void Down() { Mouse(0, 0, 0, 2); } public static void Up() { Mouse(0, 0, 0, 4); }
  public static void RightClick() { Mouse(0, 0, 0, 8); System.Threading.Thread.Sleep(40); Mouse(0, 0, 0, 16); }
  public static void Wheel(int by) { Mouse(0, 0, unchecked((uint)by), 0x800); }
  public static void Key(ushort vk, bool down) { var i = new I { type = 1 }; i.u.k = new K { vk = vk, flags = down ? 0u : 2u }; Go(i); }
  public static void Type(string s) { foreach (var c in s) { foreach (var up in new[] { 0u, 2u }) { var i = new I { type = 1 }; i.u.k = new K { scan = c, flags = 4 | up }; Go(i); } System.Threading.Thread.Sleep(25); } }
}
'@
[void][Hand]::SetProcessDpiAwarenessContext([IntPtr](-4))
$script:n = 0; $script:bad = @(); $script:kept = @()
$wide = [System.Windows.Forms.SystemInformation]::PrimaryMonitorSize.Width; $mid = [int]($wide / 2)
function Wait($s) { Start-Sleep -Milliseconds ([int]($s * 1000)) }
function See($name) {
    $script:n++; $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $i = [System.Drawing.Bitmap]::new($b.Width, $b.Height); $g = [System.Drawing.Graphics]::FromImage($i)
    $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size); $i.Save(('{0}\{1:d2}-{2}.png' -f $Out, $script:n, $name)); $g.Dispose(); $i.Dispose()
}
function Keys([uint16[]]$k) { foreach ($v in $k) { [Hand]::Key($v, $true); Wait 0.03 }; [array]::Reverse($k); foreach ($v in $k) { [Hand]::Key($v, $false); Wait 0.02 } }
function Go($x, $y) { [Hand]::Move($x, $y); Wait 0.06; [Hand]::Move($x + 1, $y); Wait 0.06 }
function Click { [Hand]::Down(); Wait 0.06; [Hand]::Up() }
function Ask { $o = & "$Nook\nook.com" @args 2>&1 | Out-String; $script:code = $LASTEXITCODE; $o.Trim() }
function Check($what, $ok, $said = '') { Write-Host ("{0}  {1}{2}" -f $(if ($ok) { 'ok  ' } else { 'FAIL' }), $what, $(if ($said -and -not $ok) { ": $said" })); if (-not $ok) { $script:bad += $what }; $script:kept += [pscustomobject]@{ what = $what; ok = [bool]$ok } }
function Begin { $p = Start-Process "$Nook\Nook.exe" -PassThru -RedirectStandardOutput "$Out\out-$($script:n).txt" -RedirectStandardError "$Out\err-$($script:n).txt"; Wait 4; $p }

# A small PDF of three pages, made here.
$pdf = Join-Path $data 'Sample.pdf'; $parts = @('<</Type/Catalog/Pages 2 0 R>>', '<</Type/Pages/Count 3/Kids[3 0 R 5 0 R 7 0 R]>>')
foreach ($k in 1..3) { $t = "BT /F1 48 Tf 72 640 Td (Page $k of a book) Tj 0 -60 Td /F1 18 Tf (Words to read on page $k.) Tj ET"; $parts += "<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Contents $(2 + 2 * $k) 0 R/Resources<</Font<</F1<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>>>>>>>", "<</Length $($t.Length)>>stream`n$t`nendstream" }
$body = "%PDF-1.4`n"; $at = @(); foreach ($i in 0..($parts.Count - 1)) { $at += $body.Length; $body += "$($i + 1) 0 obj`n$($parts[$i])`nendobj`n" }
$x = $body.Length; $body += "xref`n0 $($parts.Count + 1)`n0000000000 65535 f `n" + (($at | ForEach-Object { '{0:d10} 00000 n ' -f $_ }) -join "`n") + "`ntrailer<</Size $($parts.Count + 1)/Root 1 0 R>>`nstartxref`n$x`n%%EOF"
[IO.File]::WriteAllText($pdf, $body, [Text.Encoding]::ASCII)

try {
    Go $mid 700; $it = Begin
    Check 'It starts and stays running' (-not $it.HasExited) "ended with $($it.ExitCode)"
    See 'first-run'
    Check 'nook help' ((Ask help) -match 'nook timer') $script:code
    [void](Ask nonsense); Check 'A wrong command says so' ($script:code -eq 2) $script:code
    [void](Ask notch close); Wait 1.2; See 'closed'

    # By pointer.
    Go $mid 2; Wait 1.4; See 'pointed-at'
    Go $mid 700; Wait 1.6; See 'left'
    # By keys, then straight into typing.
    Keys 0x11, 0x12, 0x4E; Wait 1.4; See 'opened-by-keys'
    [Hand]::Type('25m tea'); Wait 0.8; See 'typed'
    Keys 0x0D; Wait 1.2
    Check 'Typing 25m tea starts a timer' ((Ask timer list --json) -match 'tea') (Ask timer list --json); See 'timer-started'
    Keys 0x1B; Wait 0.9; Keys 0x1B; Wait 0.9; See 'beside-the-camera'

    [void](Ask timer 45m stretch); Check 'nook timer' ($script:code -eq 0) $script:code; Wait 0.6
    Check 'Two timers' (@((Ask timer list --json) | ConvertFrom-Json).Count -ge 2) (Ask timer list --json)
    [void](Ask plan add call mum tomorrow 4pm); Wait 0.6
    Check 'A to-do with a time' ((Ask plan list --json) -match 'mum') (Ask plan list --json)
    Set-Clipboard 'Copied on Windows'; Wait 1.5; Set-Clipboard 'And another'; Wait 1.5
    $clips = Ask clipboard list --json; Check 'What is copied is kept' ($clips -match 'Copied on Windows' -and $clips -match 'And another') $clips
    foreach ($page in 'home', 'timer', 'plan', 'clipboard', 'stats', 'settings') { [void](Ask notch $page); Wait 1.6; See "page-$page" }

    # The pointer on the page itself: the timer page's play button, then a right-click.
    [void](Ask notch timer); Wait 1.2; $before = @((Ask timer list --json) | ConvertFrom-Json).Count
    Go ($mid - 40) 110; Wait 0.3; See 'over-the-dial'; [Hand]::Wheel(-120); Wait 0.8; See 'dial-turned'
    [Hand]::RightClick(); Wait 0.8; See 'right-click'; Keys 0x1B; Wait 0.5
    [void](Ask notch close); Wait 0.8

    [void](Ask book open $pdf); Wait 3; See 'book'; Check 'A book opens' ((Ask book status --json) -match 'Sample') (Ask book status --json)
    [void](Ask book next); Wait 1.2; Check 'Turning the page' ((Ask book status --json) -match '"page"\s*:\s*2') (Ask book status --json); See 'book-page-2'
    [void](Ask book toggle); Wait 1
    [void](Ask feeds example.com); Wait 7; See 'website'
    [void](Ask settings timer); Wait 2.5; See 'settings'

    [void](Ask notch close); Go $mid 700; Wait 8
    # At rest it should cost nothing.
    $it.Refresh(); $c = $it.TotalProcessorTime.TotalMilliseconds; Wait 20; $it.Refresh(); $c = ($it.TotalProcessorTime.TotalMilliseconds - $c) / 200
    Write-Host ('At rest: {0:N2}% of a core, {1:N0} MB private, {2:N0} MB in use' -f $c, ($it.PrivateMemorySize64 / 1MB), ($it.WorkingSet64 / 1MB))
    Check 'Quiet at rest' ($c -lt 3) "$c%"

    # Again after quitting: everything is still there.
    Check 'Only one Nook runs' ((Start-Process "$Nook\Nook.exe" -PassThru).WaitForExit(8000))
    $it.CloseMainWindow() | Out-Null; & taskkill /pid $it.Id 2>&1 | Out-Null; if (-not $it.WaitForExit(6000)) { $it.Kill() }
    $it = Begin; Check 'It starts again' (-not $it.HasExited)
    Check 'Timers survive' ((Ask timer list --json) -match 'stretch') (Ask timer list --json)
    Check 'To-dos survive' ((Ask plan list --json) -match 'mum')
    Check 'Clips survive' ((Ask clipboard list --json) -match 'Copied on Windows')
    [void](Ask notch home); Wait 1.6; See 'after-restart'
} finally {
    if ($it -and -not $it.HasExited) { $it.Kill() }
    Get-Process msedgewebview2 -ErrorAction Ignore | Stop-Process -Force -ErrorAction Ignore
    Copy-Item "$data\host.log" $Out -ErrorAction Ignore
    Get-ChildItem "$Out\*.txt", "$Out\host.log" -ErrorAction Ignore | Where-Object Length -gt 0 | ForEach-Object { Write-Host "--- $($_.Name)"; Get-Content $_ -Tail 40 }
    Get-WinEvent -FilterHashtable @{LogName = 'Application'; ProviderName = 'Application Error' } -MaxEvents 3 -ErrorAction Ignore | ForEach-Object { Write-Host $_.Message }
}
Write-Host "$(@($script:kept | Where-Object ok).Count) of $($script:kept.Count) checks passed"
if ($script:bad.Count) { exit 1 }
