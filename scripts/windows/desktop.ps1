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
