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
# Build a disposable two-page PDF with valid byte offsets.
$null = New-Item -ItemType Directory -Path $env:NOOK_DATA
$book = Join-Path $env:NOOK_DATA 'Example book.pdf'
$pdf = "%PDF-1.4`n"
$offsets = @()
$objects = @(
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 360 500] /Resources << >> >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 500 360] /Resources << >> >>'
)
foreach ($obj in $objects) {
    $offsets += $pdf.Length
    $pdf += "$($offsets.Count) 0 obj`n$obj`nendobj`n"
}
$start = $pdf.Length
$pdf += "xref`n0 5`n0000000000 65535 f `n"
foreach ($n in $offsets) { $pdf += $n.ToString('D10') + " 00000 n `n" }
$pdf += "trailer`n<< /Size 5 /Root 1 0 R >>`nstartxref`n$start`n%%EOF`n"
[IO.File]::WriteAllText($book,$pdf,[Text.Encoding]::ASCII)
@{files=@($book); items=@(); timers=@()} | ConvertTo-Json | Set-Content (Join-Path $env:NOOK_DATA native.json)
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
    foreach ($tool in 'plan','timers','stats','clipboard','tray','websites','book') {
        foreach ($letter in $tool.ToCharArray()) { Send-IslandMessage 0x102 ([int]$letter) }
        Send-IslandMessage 0x100 13
        if ($tool -eq 'plan') {
            Send-IslandMessage 0x100 40
            Send-IslandMessage 0x100 113
            Send-IslandMessage 0x102 65
            Send-IslandMessage 0x100 13
        }
        if ($tool -ne 'book') { Send-IslandMessage 0x100 27 }
    }
    function Wait-Page($number) {
        $file = Join-Path $env:NOOK_DATA bookmarks.json
        for ($i=0; $i -lt 100; $i++) {
            Start-Sleep -Milliseconds 100
            if ((Test-Path $file) -and (Get-Content $file -Raw | ConvertFrom-Json -AsHashtable)[$book] -eq $number) { return }
        }
        throw "PDF page $number failed"
    }
    Send-IslandMessage 0x100 13
    Wait-Page 1
    Send-IslandMessage 0x100 39
    Wait-Page 2
    Send-IslandMessage 0x100 27
    Send-IslandMessage 0x100 13
    for ($i=0; $i -lt 100; $i++) {
        Start-Sleep -Milliseconds 100
        if (@(Select-String -Path (Join-Path $env:NOOK_DATA shutdown.log) -Pattern 'PDF page ready').Count -ge 3) { break }
    }
    if ($i -eq 100) { throw 'Book did not reopen' }
    Wait-Page 2
    Send-IslandMessage 0x100 27
    $data = Get-Content (Join-Path $env:NOOK_DATA native.json) -Raw | ConvertFrom-Json
    if ($data.items.Count -ne 2 -or $data.items[1].title -ne 'gate 12A') { throw 'Note edit created a duplicate or lost text' }
    foreach ($name in 'Plan','Timers','Stats','Clipboard','Tray','Websites','Book') {
        if (!(Select-String -Path (Join-Path $env:NOOK_DATA shutdown.log) -Pattern "^$name$")) { throw "Missing page $name" }
    }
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
