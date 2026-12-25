# What the checks share: a hand that points, presses, drags and types as a person's would, a camera, and a Nook with a home of its
# own. Read in by check.ps1 and drags.ps1, which say where Nook is ($Nook) and where pictures go ($Out).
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
  [DllImport("user32.dll")] static extern short VkKeyScanW(char c);
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowTextW(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassNameW(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowExW(IntPtr p, IntPtr a, string c, string t);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] static extern bool PostMessageW(IntPtr h, uint m, IntPtr w, IntPtr l);
  [StructLayout(LayoutKind.Sequential)] struct G { public int size, flags; public IntPtr active, focus, capture, menu, move, caret; public int a, b, c, d; }
  [DllImport("user32.dll")] static extern bool GetGUIThreadInfo(uint t, ref G g);
  static string Name(IntPtr h) { var c = new StringBuilder(200); var t = new StringBuilder(200); GetClassNameW(h, c, 200); GetWindowTextW(h, t, 200); return h + " " + c + " '" + t + "'"; }
  public static string Front() { var h = GetForegroundWindow(); uint p; var g = new G(); g.size = Marshal.SizeOf(typeof(G)); GetGUIThreadInfo(GetWindowThreadProcessId(h, out p), ref g); return "in front " + Name(h) + " of " + p + ", keys go to " + Name(g.focus); }
  public static void Leave(int pid) { var h = IntPtr.Zero; while ((h = FindWindowExW(IntPtr.Zero, h, "NookDesk", null)) != IntPtr.Zero) { uint p; GetWindowThreadProcessId(h, out p); if (p == pid) PostMessageW(h, 16, IntPtr.Zero, IntPtr.Zero); } }
  /// What GitHub's ARM machines open by themselves, now and then, over whatever is there: a WSL terminal and System Properties.
  /// Only those windows: the runner can be living in another terminal.
  public static int Unwanted() {
    int n = 0; foreach (var k in new[] { new[] { "CASCADIA_HOSTING_WINDOW_CLASS", "wsl.exe" }, new[] { "#32770", "System Properties" } }) { var h = IntPtr.Zero;
      while ((h = FindWindowExW(IntPtr.Zero, h, k[0], null)) != IntPtr.Zero) { var t = new StringBuilder(200); GetWindowTextW(h, t, 200); if (t.ToString().EndsWith(k[1])) { PostMessageW(h, 16, IntPtr.Zero, IntPtr.Zero); n++; } } }
    return n; }
  public static void Keys(string s) { foreach (var c in s) { var v = VkKeyScanW(c); if ((v & 256) != 0) Key(16, true); Key((ushort)(v & 255), true); System.Threading.Thread.Sleep(15); Key((ushort)(v & 255), false); if ((v & 256) != 0) Key(16, false); System.Threading.Thread.Sleep(25); } }
  [DllImport("user32.dll")] static extern bool OpenClipboard(IntPtr h); [DllImport("user32.dll")] static extern bool CloseClipboard(); [DllImport("user32.dll")] static extern bool EmptyClipboard();
  [DllImport("user32.dll")] static extern IntPtr SetClipboardData(uint f, IntPtr h);
  static void Hold() { for (int i = 0; !OpenClipboard(IntPtr.Zero); i++) { if (i > 100) throw new Exception("The clipboard is busy"); System.Threading.Thread.Sleep(5); } }
  /// Copies, and straight after that another program looks at the clipboard and takes this long about it.
  public static void CopyWatched(string s, int ms) {
    Hold(); try { EmptyClipboard(); if (SetClipboardData(13, Marshal.StringToHGlobalUni(s)) == IntPtr.Zero) throw new Exception("Windows didn't take the copy"); } finally { CloseClipboard(); }
    Hold(); try { System.Threading.Thread.Sleep(ms); } finally { CloseClipboard(); } }
  /// As the emoji panel, a pen or dictation writes.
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
# Opens the notch. If one of the machine's own windows is in the way, that is closed and it is opened again; anything else is a finding.
function Open([scriptblock]$how) {
    foreach ($k in 1..4) {
        if ($env:CI) { Get-Process wsl -ErrorAction Ignore | Stop-Process -Force -ErrorAction Ignore; if ([Hand]::Unwanted()) { Write-Host 'Closed a window of the machine''s own'; Wait 1 } }
        & $how; $f = [Hand]::Front(); Write-Host $f
        if (-not $env:CI -or $f -match 'NookWindow' -or -not [Hand]::Unwanted()) { return }
        Write-Host 'That was in the way'; Wait 1; [void](Ask notch close); Wait 0.9
    }
}
function Click { [Hand]::Down(); Wait 0.06; [Hand]::Up() }
function Ask {
    # Never waits for ever: an answer that doesn't come is a finding too.
    $i = [Diagnostics.ProcessStartInfo]::new("$Nook\nook.com"); $args | ForEach-Object { $i.ArgumentList.Add("$_") }
    $i.RedirectStandardOutput = $i.RedirectStandardError = $true; $i.UseShellExecute = $false
    $p = [Diagnostics.Process]::Start($i); $o = $p.StandardOutput.ReadToEndAsync(); $e = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit(15000)) { $p.Kill($true); $script:code = -99; Check "nook $args answers" $false; return '' }
    $script:code = $p.ExitCode; if ($o.Wait(3000)) { "$($o.Result)$(if ($e.Wait(500)) { $e.Result })".Trim() } else { Check "nook $args lets go" $false; '' }
}
function Check($what, $ok, $said = '') { Write-Host ("{0}  {1}{2}" -f $(if ($ok) { 'ok  ' } else { 'FAIL' }), $what, $(if ($said -and -not $ok) { ": $said" })); if (-not $ok) { $script:bad += $what }; $script:kept += [pscustomobject]@{ what = $what; ok = [bool]$ok } }
function Begin { $p = Start-Process "$Nook\Nook.exe" -PassThru -RedirectStandardOutput "$Out\out-$($script:n).txt" -RedirectStandardError "$Out\err-$($script:n).txt"; Wait 4; $p }
function Until($what, [scriptblock]$ok, [scriptblock]$said = { '' }) { foreach ($k in 1..20) { if (& $ok) { return (Check $what $true) }; Wait 0.3 }; Check $what $false (& $said) }
function Timers { @((Ask timer list --json) | ConvertFrom-Json) }
function Settings { Get-Content "$data\settings.json" -Raw -ErrorAction Ignore }
function Rest($name) { $it.Refresh(); $c = $it.TotalProcessorTime.TotalMilliseconds; Wait 15; $it.Refresh(); $c = ($it.TotalProcessorTime.TotalMilliseconds - $c) / 150
    Write-Host ('{0}: {1:N2}% of a core, {2:N0} MB private, {3:N0} MB in use' -f $name, $c, ($it.PrivateMemorySize64 / 1MB), ($it.WorkingSet64 / 1MB)); $c }
