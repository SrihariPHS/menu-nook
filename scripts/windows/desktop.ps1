# Gets a GitHub machine's desktop ready to be looked at: a usual size of screen, and nothing of Windows' own first run in the way.
# Never on anyone's own computer.
if (-not $env:CI) { return }
New-Item 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OOBE' -Force -ErrorAction Ignore | Out-Null
Set-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OOBE' DisablePrivacyExperience 1 -Type DWord -ErrorAction Ignore
Get-Process WWAHost, CloudExperienceHost*, ServerManager, UserOOBEBroker, StartMenuExperienceHost -ErrorAction Ignore | Stop-Process -Force -ErrorAction Ignore
if (-not (Get-Process explorer -ErrorAction Ignore)) { Start-Process explorer; Start-Sleep 5 }
Add-Type @'
using System; using System.Runtime.InteropServices;
public static class Screens {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] public struct Mode {
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string device; public ushort spec, driver, size, extra; public uint fields; public int x, y; public uint turn, fixedOut;
    public short color, duplex, yres, tt, collate; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string form; public ushort log; public uint bits, width, height, flags, hertz, a, b, c, d, e, f, g, h; }
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplaySettingsW(string d, int n, ref Mode m);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int ChangeDisplaySettingsW(ref Mode m, uint f);
  public static string Widen() { var best = new Mode(); bool any = false; for (int i = 0; ; i++) { var m = new Mode { size = (ushort)Marshal.SizeOf(typeof(Mode)) }; if (!EnumDisplaySettingsW(null, i, ref m)) break; if (m.bits == 32 && m.width <= 1920 && m.height <= 1200 && (!any || m.width * m.height > best.width * best.height)) { best = m; any = true; } }
    return any ? best.width + "x" + best.height + ": " + ChangeDisplaySettingsW(ref best, 0) : "no sizes"; }
}
/// What GitHub's ARM machines open by themselves, now and then, over whatever is there: System Properties, Performance Options and
/// a terminal for WSL. Any other terminal in front is only put out of the way, because the runner can be living in it.
public static class Machine {
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowExW(IntPtr p, IntPtr a, string c, string t);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowTextW(IntPtr h, System.Text.StringBuilder s, int n);
  [DllImport("user32.dll")] static extern bool PostMessageW(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int how);
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassNameW(IntPtr h, System.Text.StringBuilder s, int n);
  [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] static extern void keybd_event(byte k, byte scan, uint f, IntPtr e);
  [DllImport("user32.dll")] static extern void mouse_event(uint f, int x, int y, uint d, IntPtr e);
  public static string InFront() { var h = GetForegroundWindow(); var c = new System.Text.StringBuilder(200); var t = new System.Text.StringBuilder(200); GetClassNameW(h, c, 200); GetWindowTextW(h, t, 200); return c + " '" + t + "'"; }
  /// A click on an empty part of the desktop, as whoever sits at it would have done something by now. Until then Windows can keep
  /// the keyboard with a window nobody sees.
  public static void Touch(int x, int y) { SetCursorPos(x, y); System.Threading.Thread.Sleep(60); mouse_event(2, 0, 0, 0, IntPtr.Zero); System.Threading.Thread.Sleep(60); mouse_event(4, 0, 0, 0, IntPtr.Zero); System.Threading.Thread.Sleep(300); }
  static bool Shut(IntPtr h) { PostMessageW(h, 16, IntPtr.Zero, IntPtr.Zero); return true; }
  public static int Clear() {
    int n = 0; var front = GetForegroundWindow();
    foreach (var k in new[] { "CASCADIA_HOSTING_WINDOW_CLASS", "#32770" }) { var h = IntPtr.Zero;
      while ((h = FindWindowExW(IntPtr.Zero, h, k, null)) != IntPtr.Zero) { var s = new System.Text.StringBuilder(200); GetWindowTextW(h, s, 200); var t = s.ToString();
        if (k == "#32770" ? t == "System Properties" || t == "Performance Options" : t.EndsWith("wsl.exe")) { Shut(h); n++; }
        else if (k != "#32770" && h == front) { ShowWindow(h, 7); n++; } } }
    // The Start menu, left open by the machine: Escape is how anybody would put it away.
    var kind = new System.Text.StringBuilder(200); var name = new System.Text.StringBuilder(200); GetClassNameW(front, kind, 200); GetWindowTextW(front, name, 200);
    if (kind.ToString() == "Windows.UI.Core.CoreWindow" && (name.ToString() == "Search" || name.ToString() == "Start")) { keybd_event(27, 0, 0, IntPtr.Zero); keybd_event(27, 0, 2, IntPtr.Zero); n++; }
    return n; }
}
'@
Write-Host "Screen $([Screens]::Widen())"
# GitHub's ARM machines keep opening a "WSL must be updated" window over everything, even minutes later, and it takes the keys being
# typed. A program that ends at once starts in its place.
$wsl = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\wsl.exe'
New-Item $wsl -Force -ErrorAction Ignore | Out-Null
Set-ItemProperty $wsl Debugger "$env:SystemRoot\System32\systray.exe" -ErrorAction Ignore
# Not its terminal: GitHub's own runner can be living in one.
Get-Process wsl -ErrorAction Ignore | Stop-Process -Force -ErrorAction Ignore
(New-Object -ComObject Shell.Application).MinimizeAll()
Start-Sleep 2
