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
$run = Start-Process $installer -ArgumentList '/quiet', '/norestart', '/log', (Join-Path $env:RUNNER_TEMP 'swift-install.log') -Wait -PassThru
if ($run.ExitCode -notin 0, 3010) { Get-Content (Join-Path $env:RUNNER_TEMP 'swift-install.log') -Tail 60; throw "Installing Swift failed: $($run.ExitCode)" }
# The installer changes the environment for new sessions; carry that into the job.
foreach ($scope in 'Machine', 'User') {
    $values = [Environment]::GetEnvironmentVariables($scope)
    foreach ($name in $values.Keys) {
        if ($name -eq 'Path') { $values[$name] -split ';' | Where-Object { $_ -match 'Swift' } | ForEach-Object { Add-Content $env:GITHUB_PATH $_; Write-Host "Path: $_" } }
        elseif ($name -match 'SDKROOT|SWIFT') { Add-Content $env:GITHUB_ENV "$name=$($values[$name])"; Write-Host "$name=$($values[$name])" }
    }
}
