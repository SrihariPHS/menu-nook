$ErrorActionPreference = 'Stop'
$env:NOOK_DATA = Join-Path $env:TEMP ([guid]::NewGuid().ToString())
$env:NOOK_SMOKE_DIR = $env:NOOK_DATA
Add-Type @'
using System;
using System.Runtime.InteropServices;
public class Island {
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
    Send-IslandMessage 0x10 0
    if (!$proc.WaitForExit(5000)) { throw "Shutdown timed out with window $($proc.MainWindowTitle)" }
    if ($proc.ExitCode -ne 0) { throw "Shutdown returned $($proc.ExitCode)" }
} finally {
    Get-Content (Join-Path $env:NOOK_DATA shutdown.log) -ErrorAction SilentlyContinue
    if (!$proc.HasExited) { $proc.Kill() }
}
