# Takes Nook off this account. Settings > Apps > Installed apps runs it. Your timers, to-dos and settings stay in %LOCALAPPDATA%\Nook.
# Flick stays too, if you use it: it is an app of its own, with its own entry there.
param([switch]$CloseOnly)
$ErrorActionPreference = 'SilentlyContinue'
$here = $PSScriptRoot
if (-not (Test-Path (Join-Path $here 'nookhost.dll'))) { return }
Add-Type -Namespace NookLeave -Name Win -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowExW(IntPtr p, IntPtr a, string c, string t);
[DllImport("user32.dll")] public static extern bool PostMessageW(IntPtr h, uint m, IntPtr w, IntPtr l);
[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
'@
$mine = { Get-Process Nook, nook, clipsync | Where-Object { $_.Path -like "$here\*" } }
# Asked first, so it saves what it holds.
$ids = @(& $mine | ForEach-Object Id); $h = [IntPtr]::Zero
while (($h = [NookLeave.Win]::FindWindowExW([IntPtr]::Zero, $h, 'NookDesk', $null)) -ne [IntPtr]::Zero) {
    $p = 0; [void][NookLeave.Win]::GetWindowThreadProcessId($h, [ref]$p)
    if ($ids -contains [int]$p) { [void][NookLeave.Win]::PostMessageW($h, 16, [IntPtr]::Zero, [IntPtr]::Zero) }
}
for ($i = 0; $i -lt 40 -and (& $mine); $i++) { Start-Sleep -Milliseconds 150 }
& $mine | Stop-Process -Force
if ($CloseOnly) { return }

$classes = 'HKCU:\Software\Classes'
if ((Get-ItemProperty "$classes\nook\shell\open\command").'(default)' -like "*$here*") { Remove-Item "$classes\nook" -Recurse -Force }
Remove-Item "$classes\AppUserModelId\Nook.App" -Recurse -Force
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
if ((Get-ItemProperty $run).Nook -like "*$here*") { Remove-ItemProperty $run -Name Nook -Force }
$path = (Get-Item 'HKCU:\Environment').GetValue('Path', '', 'DoNotExpandEnvironmentNames')
$left = @($path -split ';' | Where-Object { $_.TrimEnd('\') -ne $here }) -join ';'
if ($path -and $left -ne $path) { Set-ItemProperty 'HKCU:\Environment' Path $left -Type ExpandString }
Remove-Item (Join-Path ([Environment]::GetFolderPath('Programs')) 'Nook.lnk') -Force
Remove-Item 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Nook' -Recurse -Force
Set-Location ([IO.Path]::GetTempPath())
for ($i = 0; $i -lt 20 -and (Test-Path $here); $i++) { Remove-Item $here -Recurse -Force; Start-Sleep -Milliseconds 250 }
