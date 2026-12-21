$ErrorActionPreference = 'Stop'
$env:NOOK_DATA = Join-Path $env:TEMP ([guid]::NewGuid().ToString())
$env:NOOK_SMOKE_DIR = $env:NOOK_DATA
Add-Type @'
using System;
using System.Runtime.InteropServices;
public class Island {
    [StructLayout(LayoutKind.Sequential)] public struct Bounds { public int left,top,right,bottom; }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out Bounds bounds);
    public static double Ratio(IntPtr h) {
        Bounds r;
        if (!GetWindowRect(h,out r)) return 0;
        return (r.right-r.left)/(double)(r.bottom-r.top);
    }
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint msg, int w, int l);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string cls, string title);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
}
'@
$proc = Start-Process ./target/release/Nook.exe -PassThru
try {
    for ($i=0; $i -lt 100; $i++) {
        $h = [Island]::FindWindow('NookNativeIsland','Nook')
        if ($h -ne 0) { break }
        if ($proc.HasExited) { throw "Nook exited during launch" }
        Start-Sleep -Milliseconds 100
    }
    [uint32]$owner = 0
    $null = [Island]::GetWindowThreadProcessId($h,[ref]$owner)
    if ($owner -ne $proc.Id) { throw "Missing isolated Nook window" }
    function Send-IslandMessage($msg,$key) {
        if (![Island]::PostMessage($h,$msg,$key,0)) { throw "Input failed" }
    }
    # Pick the dot on first launch, then reopen from the global shortcut.
    1..3 | ForEach-Object { Send-IslandMessage 0x100 40 }
    Send-IslandMessage 0x100 13
    Send-IslandMessage 0x312 1
    foreach ($line in '25m tea','note gate 12','todo call mum') {
        foreach ($letter in $line.ToCharArray()) { Send-IslandMessage 0x102 ([int]$letter) }
        Send-IslandMessage 0x100 13
    }
    $file = Join-Path $env:NOOK_DATA native.json
    for ($i=0; $i -lt 150; $i++) {
        Start-Sleep -Milliseconds 100
        if (Test-Path $file) {
            $data = Get-Content $file -Raw | ConvertFrom-Json
            if ($data.items.Count -eq 2) { break }
        }
    }
    if ($data.timers[0].name -ne 'tea' -or $data.items[0].title -ne 'call mum' -or $data.items[1].title -ne 'gate 12') {
        throw "Timer, to-do or note failed"
    }
    $settings = Get-Content (Join-Path $env:NOOK_DATA island.json) -Raw | ConvertFrom-Json
    if ($settings.shape -ne 'dot') { throw "Shape selection failed" }
    # Reopen Settings with a right click and verify every shape reaches the window.
    $names = 'notch','indent','pill','dot','dynamic'
    $ratios = 5.25,10.8,3.27,1,5.19
    for ($shape=0; $shape -lt $names.Count; $shape++) {
        Send-IslandMessage 0x205 0
        for ($row=0; $row -lt $shape; $row++) { Send-IslandMessage 0x100 40 }
        Send-IslandMessage 0x100 13
        for ($i=0; $i -lt 60; $i++) {
            Start-Sleep -Milliseconds 100
            $settings = Get-Content (Join-Path $env:NOOK_DATA island.json) -Raw | ConvertFrom-Json
            $ratio = [Island]::Ratio($h)
            if ($settings.shape -eq $names[$shape] -and [math]::Abs($ratio - $ratios[$shape]) -lt 0.7) { break }
        }
        if ($settings.shape -ne $names[$shape] -or [math]::Abs($ratio - $ratios[$shape]) -ge 0.7) { throw "Could not select $($names[$shape])" }
    }
    Send-IslandMessage 0x10 0
    if (!$proc.WaitForExit(5000)) { throw "Shutdown timed out with window $($proc.MainWindowTitle)" }
    if ($proc.ExitCode -ne 0) { throw "Shutdown returned $($proc.ExitCode)" }
} finally {
    Get-Content (Join-Path $env:NOOK_DATA shutdown.log) -ErrorAction SilentlyContinue
    if (!$proc.HasExited) { $proc.Kill() }
}
