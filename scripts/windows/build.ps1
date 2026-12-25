# Builds Nook for Windows into build\Nook: the Mac's own source with Swift, its hands with Rust, and what both need beside them.
param([string]$Arch = $(if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' }), [string]$Out = 'build\Nook')
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..\..')
$version = (Get-Content VERSION).Trim()
$triple = if ($Arch -eq 'arm64') { 'aarch64-pc-windows-msvc' } else { 'x86_64-pc-windows-msvc' }
function Check($what) { if ($LASTEXITCODE -ne 0) { throw "$what failed: $LASTEXITCODE" } }

Write-Host "Nook $version for $Arch"
$env:NOOK_VERSION = $version
# The host, ClipSync and Flick need nothing from each other or from Swift, so they are built beside it.
$ready = {
    $ErrorActionPreference = 'Stop'
    function Check($what) { if ($LASTEXITCODE -ne 0) { throw "$what failed: $LASTEXITCODE" } }
    # One of the apps that come inside: the version in parts.txt.
    function Fetch($name) {
        $null, $url, $commit = (Select-String "^$name " scripts\parts.txt).Line.Split(' ')
        $part = "build\parts\$name"
        New-Item $part -ItemType Directory -Force | Out-Null
        git -C $part init -q; git -C $part fetch -q --depth 1 $url $commit; Check "Fetching $name"
        git -C $part checkout -q --force --detach FETCH_HEAD; Check "Fetching $name"
        Set-Location $part
    }
}
$root = (Get-Location).Path
$beside = @(Start-Job -Name 'The host' -WorkingDirectory "$root\WindowsHost" -InitializationScript $ready -ArgumentList $triple {
    cargo build --release --locked --target $args[0] 2>&1 | ForEach-Object { "$_" }; Check 'The host'
})
# Nook puts Flick in place when you connect it, and again when Nook has brought a newer one.
$beside += Start-Job -Name 'Flick' -WorkingDirectory $root -InitializationScript $ready -ArgumentList $triple {
    Fetch flick; Set-Location Windows
    cargo build --release --locked --target $args[0] 2>&1 | ForEach-Object { "$_" }; Check 'Flick'
}
# ClipSync is updated with Nook too. Without a window of its own, or one would flash up.
$go = Get-Command go -ErrorAction Ignore
if ($go) {
    $beside += Start-Job -Name 'ClipSync' -WorkingDirectory $root -InitializationScript $ready -ArgumentList $Arch {
        Fetch clipsync; Set-Location daemon
        $env:GOOS = 'windows'; $env:GOARCH = if ($args[0] -eq 'arm64') { 'arm64' } else { 'amd64' }; $env:CGO_ENABLED = '0'
        go build -trimpath -ldflags '-s -w -H=windowsgui' -o clipsync.exe . 2>&1 | ForEach-Object { "$_" }; Check 'ClipSync'
    }
} else { Write-Host 'Go isn''t here, so this Nook comes without ClipSync.' }

Push-Location WindowsHost
# The icon, the version and what Nook asks of Windows, for Nook.exe.
$n = $version.Split('.') + '0', '0', '0', '0'
"#define NOOK_FILE $($n[0]),$($n[1]),$($n[2]),0`n#define NOOK_TEXT `"$version`"" | Set-Content version.h -Encoding ascii
$rc = Get-ChildItem 'C:\Program Files (x86)\Windows Kits\10\bin\10.*\*\rc.exe' | Where-Object { $_.Directory.Name -eq $Arch } | Sort-Object FullName | Select-Object -Last 1
$kit = Get-ChildItem 'C:\Program Files (x86)\Windows Kits\10\Include\10.*' | Sort-Object Name | Select-Object -Last 1
& $rc.FullName /nologo /i "$($kit.FullName)\um" /i "$($kit.FullName)\shared" /fo nook.res nook.rc; Check 'The icon'
$res = (Resolve-Path nook.res).Path
Pop-Location

swift build -c release --product Nook -Xlinker $res -Xlinker /SUBSYSTEM:WINDOWS -Xlinker /ENTRY:mainCRTStartup 2>&1 | ForEach-Object { "$_" } | Tee-Object build.log | Where-Object { $_ -match 'error|Compiling|Linking|Build complete|\[\d+/\d+\]' }
Check 'Nook'
foreach ($job in $beside) { Write-Host "--- $($job.Name)"; Receive-Job $job -Wait -ErrorAction Stop | Out-Host; if ($job.State -ne 'Completed') { throw "$($job.Name) failed" } }
$bin = (swift build -c release --show-bin-path).Trim()

Remove-Item $Out -Recurse -Force -ErrorAction Ignore
New-Item $Out -ItemType Directory | Out-Null
$made = "WindowsHost\target\$triple\release"
Copy-Item "$bin\Nook.exe" $Out
Copy-Item "$made\nookhost.dll" $Out
Copy-Item "$made\nook-cli.exe" "$Out\nook.com"
Copy-Item VERSION $Out
Copy-Item scripts\windows\uninstall.ps1 "$Out\Uninstall.ps1"
if ($go) { Copy-Item 'build\parts\clipsync\daemon\clipsync.exe' $Out }
New-Item "$Out\Parts" -ItemType Directory -Force | Out-Null
Copy-Item "build\parts\flick\Windows\target\$triple\release\Flick.exe" "$Out\Parts"
Set-Content "$Out\Parts\flick.txt" (git -C build\parts\flick rev-parse HEAD) -Encoding ascii
Get-ChildItem "$bin\*.resources" -ErrorAction Ignore | Copy-Item -Destination $Out -Recurse

# Swift's own libraries, and Microsoft's: only the ones something here asks for.
$from = @(Get-ChildItem "$env:LOCALAPPDATA\Programs\Swift\Runtimes\*\usr\bin", "C:\Program Files\Swift\Runtimes\*\usr\bin" -ErrorAction Ignore | Select-Object -ExpandProperty FullName)
$from += $env:Path.Split(';') | Where-Object { $_ -match 'Swift' -and (Test-Path $_) }
$vs = & "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products * -property installationPath
$from += @(Get-ChildItem "$vs\VC\Redist\MSVC\*\$Arch\Microsoft.VC*.CRT" | Select-Object -ExpandProperty FullName)
$dumpbin = Get-ChildItem "$vs\VC\Tools\MSVC\*\bin\Host*\$Arch\dumpbin.exe" | Select-Object -Last 1
$left = [System.Collections.Generic.Queue[string]]::new(); $seen = @{}
Get-ChildItem $Out -Include *.exe, *.dll, *.com -Recurse | ForEach-Object { $left.Enqueue($_.FullName) }
while ($left.Count) {
    foreach ($line in (& $dumpbin.FullName /nologo /dependents $left.Dequeue())) {
        if ($line -match '^\s+(\S+\.dll)\s*$' -and -not $seen[$Matches[1].ToLower()]) {
            $name = $Matches[1]; $seen[$name.ToLower()] = $true
            $file = $from | ForEach-Object { Join-Path $_ $name } | Where-Object { Test-Path $_ } | Select-Object -First 1
            if ($file -and -not (Test-Path "$Out\$name")) { Copy-Item $file $Out; $left.Enqueue((Resolve-Path "$Out\$name").Path) }
        }
    }
}
New-Item "$Out\Licences" -ItemType Directory | Out-Null
Copy-Item WindowsHost\fonts\*.txt "$Out\Licences"
Copy-Item 'build\parts\flick\LICENSE' "$Out\Licences\Flick.txt"
if (Test-Path LICENSE) { Copy-Item LICENSE "$Out\Licences\Nook.txt" }
Get-ChildItem $Out -Recurse -File | Sort-Object Length -Descending | Select-Object -First 30 @{n='MB';e={[math]::Round($_.Length/1MB,1)}}, Name | Format-Table | Out-String | Write-Host
"{0:N1} MB in all" -f ((Get-ChildItem $Out -Recurse -File | Measure-Object Length -Sum).Sum / 1MB)
