# The one line, as somebody would paste it: installs this build, opens a link, installs over it, turns down a bad download, and
# takes it off again. In Windows' own PowerShell. It uses the account's real places, so it only runs on GitHub's machines.
param([string]$Nook = 'build\Nook')
$ErrorActionPreference = 'Stop'
if (-not $env:CI) { throw 'This installs and removes Nook, so it only runs on a machine made for it.' }
Set-Location (Join-Path $PSScriptRoot '..\..')
$bad = 0
function Check($what, $ok, $said = '') { "{0}  {1}{2}" -f $(if ($ok) { 'ok  ' } else { 'FAIL' }), $what, $(if ($said -and -not $ok) { ": $said" }); if (-not $ok) { $script:bad++ } }
function Until([scriptblock]$ok, $seconds = 10) { $end = (Get-Date).AddSeconds($seconds); while ((Get-Date) -lt $end) { if (& $ok) { return $true }; Start-Sleep -Milliseconds 300 }; $false }
$home_ = "$env:LOCALAPPDATA\Programs\Nook"; $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Nook'
$menu = Join-Path ([Environment]::GetFolderPath('Programs')) 'Nook.lnk'
function Running { @(Get-Process Nook -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq "$home_\Nook.exe" }) }
function Timers { & "$home_\nook.com" timer list --json | Out-String }

# What a release puts out, on a little server of this machine's own.
$site = Join-Path $env:TEMP 'nook-site'; New-Item $site -ItemType Directory -Force | Out-Null
$zip = if ((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment').PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'Nook-windows-arm64.zip' } else { 'Nook-windows.zip' }
Compress-Archive $Nook "$site\$zip" -Force
"$((Get-FileHash "$site\$zip").Hash)  $zip" | Set-Content "$site\SHA256SUMS.txt" -Encoding ascii
$server = Start-Process python -ArgumentList '-m', 'http.server', '8947', '--bind', '127.0.0.1', '--directory', "`"$site`"" -PassThru -WindowStyle Hidden
$env:NOOK_FROM = 'http://127.0.0.1:8947'; Start-Sleep 2
$line = Get-Content scripts\windows\install.ps1 -Raw
try {
    Invoke-Expression $line
    Check 'It is installed and open' (Until { (Running).Count -eq 1 })
    Check 'in the Start menu' (Test-Path $menu)
    Check 'and in Installed apps, with its version' (Until { (Get-ItemProperty $key -ErrorAction SilentlyContinue).DisplayVersion -eq (Get-Content "$home_\VERSION" -TotalCount 1).Trim() }) (Get-ItemProperty $key -ErrorAction SilentlyContinue | Out-String)
    Start-Process 'nook://timer/45m?arg=kept'
    Check 'A link opens in it' (Until { (Timers) -match 'kept' }) (Timers)

    Invoke-Expression $line
    Check 'Installing over it leaves one Nook open' (Until { (Running).Count -eq 1 })
    Check 'with everything still there' (Until { (Timers) -match 'kept' }) (Timers)
    Check 'and nothing left behind' (-not (Test-Path "$home_.old"))

    'spoiled' | Add-Content "$site\$zip"
    $was = (Running).Id; $said = ''; try { Invoke-Expression $line } catch { $said = "$_" }
    Check 'A download that isn''t what was published is turned down' ($said -match 'Nothing was installed') $said
    Check 'and the Nook here isn''t touched' ((Running).Id -eq $was)

    $how = (Get-ItemProperty $key).UninstallString
    Start-Process cmd -ArgumentList "/c $how" -WindowStyle Hidden -Wait
    Check 'Taking it off closes it' ((Running).Count -eq 0)
    Check 'and removes it' (-not (Test-Path $home_)) (Get-ChildItem $home_ -Recurse -ErrorAction SilentlyContinue | Select-Object -First 5 | Out-String)
    Check 'with every way to open it' (-not (Test-Path $menu) -and -not (Test-Path $key) -and -not (Test-Path 'HKCU:\Software\Classes\nook'))
    Check 'Your things are kept' (Test-Path "$env:LOCALAPPDATA\Nook\settings.json")
} finally { Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue }
if ($bad) { "$bad checks failed"; exit 1 }
