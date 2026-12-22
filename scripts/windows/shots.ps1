# Runs Nook in a folder of its own and takes pictures of every page as Windows shows it, for putting beside the Mac's.
param([string]$Nook = 'build\Nook', [string]$Out = 'build\shots', [string]$Pages = '', [int]$Wait = 240)
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..\..')
& scripts\windows\desktop.ps1
New-Item $Out -ItemType Directory -Force | Out-Null
$Out = (Resolve-Path $Out).Path
$home_ = Join-Path ([IO.Path]::GetTempPath()) "nook-shots-$PID"
New-Item $home_ -ItemType Directory -Force | Out-Null
$env:NOOK_DATA = $home_; $env:NOOK_SHOTS = $Out; $env:NOOK_LOG = '1'
if ($Pages) { $env:PAGES = $Pages }
$p = Start-Process (Resolve-Path "$Nook\Nook.exe") -PassThru -RedirectStandardOutput "$Out\out.txt" -RedirectStandardError "$Out\err.txt"
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
function Screen($name) {
    $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $i = [System.Drawing.Bitmap]::new($b.Width, $b.Height); $g = [System.Drawing.Graphics]::FromImage($i)
    $g.CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size); $i.Save("$Out\$name.png"); $g.Dispose(); $i.Dispose()
}
Start-Sleep 5; Screen 'screen-early'
if (-not $p.WaitForExit($Wait * 1000)) { Screen 'screen-late'; Write-Host 'Still running: stopped here'; $p.Kill(); $p.WaitForExit() }
Write-Host "Nook ended with $($p.ExitCode)"
Copy-Item "$home_\*" $Out -Recurse -Force -Exclude Web -ErrorAction Ignore
foreach ($f in 'out.txt', 'err.txt', 'host.log') { if (Test-Path "$Out\$f") { Write-Host "--- $f"; Get-Content "$Out\$f" -Tail 80 } }
Get-WinEvent -FilterHashtable @{LogName = 'Application'; ProviderName = 'Application Error', 'Windows Error Reporting' } -MaxEvents 4 -ErrorAction Ignore | ForEach-Object { Write-Host $_.Message }
Write-Host "$((Get-ChildItem "$Out\*.png").Count) pictures"
if ($p.ExitCode -ne 0) { exit 1 }
