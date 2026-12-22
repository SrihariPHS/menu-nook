# Installs the Swift toolchain from swift.org and puts it on the path of the steps that follow.
param([string]$Version, [string]$Path, [string]$File)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$url = "https://download.swift.org/swift-$Version-release/$Path/swift-$Version-RELEASE/swift-$Version-RELEASE-$File.exe"
$installer = Join-Path $env:RUNNER_TEMP 'swift.exe'
Write-Host "Downloading $url"
Invoke-WebRequest $url -OutFile $installer
$signature = Get-AuthenticodeSignature $installer
if ($signature.Status -ne 'Valid') { throw "The Swift installer's signature is $($signature.Status)" }
$there = { Get-ChildItem "$env:LOCALAPPDATA\Programs\Swift\Toolchains\*\usr\bin\swift.exe", 'C:\Program Files\Swift\Toolchains\*\usr\bin\swift.exe' -ErrorAction Ignore }
$log = Join-Path $env:RUNNER_TEMP 'swift-install.log'
# Now and then it says it's done and has left the compiler out.
foreach ($how in '/install', '/repair', '/repair') {
    $run = Start-Process $installer -ArgumentList $how, '/quiet', '/norestart', '/log', $log -Wait -PassThru
    if ($run.ExitCode -in 0, 3010 -and (& $there)) { break }
    Write-Host "$how ended with $($run.ExitCode), without a compiler"; Start-Sleep 5
}
if (-not (& $there)) { Get-Content $log -Tail 60; throw 'Installing Swift failed' }
# The installer changes the environment for new sessions; carry that into the job.
foreach ($scope in 'Machine', 'User') {
    $values = [Environment]::GetEnvironmentVariables($scope)
    foreach ($name in $values.Keys) {
        if ($name -eq 'Path') { $values[$name] -split ';' | Where-Object { $_ -match 'Swift' } | ForEach-Object { Add-Content $env:GITHUB_PATH $_; Write-Host "Path: $_" } }
        elseif ($name -match 'SDKROOT|SWIFT') { Add-Content $env:GITHUB_ENV "$name=$($values[$name])"; Write-Host "$name=$($values[$name])" }
    }
}
