# Installs or updates Nook for Windows for your account, from the newest release on GitHub. No admin rights.
#   irm https://raw.githubusercontent.com/SrihariPHS/menu-nook/beta-3/Windows/install.ps1 | iex
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

if (-not [Environment]::Is64BitOperatingSystem) { throw 'Nook needs 64-bit Windows.' }
$dir = Join-Path $env:LOCALAPPDATA 'Programs\Nook'
$work = Join-Path ([IO.Path]::GetTempPath()) ('nook-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null

try {
    Write-Host 'Finding the newest Nook for Windows...'
    $releases = Invoke-RestMethod 'https://api.github.com/repos/SrihariPHS/menu-nook/releases' -Headers @{ 'User-Agent' = 'nook-install' }
    $release = $releases | Where-Object { $_.assets.name -contains 'Nook-Windows.zip' } | Select-Object -First 1
    if (-not $release) { throw 'No Windows release was found.' }
    $zip = ($release.assets | Where-Object name -eq 'Nook-Windows.zip').browser_download_url
    $sums = ($release.assets | Where-Object name -eq 'SHA256SUMS.txt').browser_download_url

    Write-Host "Downloading $($release.name)..."
    $file = Join-Path $work 'Nook-Windows.zip'
    Invoke-WebRequest $zip -OutFile $file -UseBasicParsing
    if ($sums) {
        $want = ((Invoke-WebRequest $sums -UseBasicParsing).Content -split "`n" | Where-Object { $_ -match 'Nook-Windows\.zip' }) -split '\s+' | Select-Object -First 1
        $got = (Get-FileHash $file -Algorithm SHA256).Hash
        if ($want -and $got -ne $want.ToUpper()) { throw 'The download did not match its checksum. Nothing was installed.' }
    }

    # The copy that is running, if any, and only that one.
    Get-Process pythonw -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$dir\*" } | Stop-Process -Force
    Start-Sleep -Milliseconds 400
    Expand-Archive $file -DestinationPath $work -Force
    if (Test-Path $dir) { Remove-Item (Join-Path $dir 'runtime') -Recurse -Force -ErrorAction SilentlyContinue }
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    Copy-Item (Join-Path $work 'Nook-Windows\*') $dir -Recurse -Force

    $shell = New-Object -ComObject WScript.Shell
    $link = $shell.CreateShortcut((Join-Path ([Environment]::GetFolderPath('Programs')) 'Nook.lnk'))
    $link.TargetPath = Join-Path $dir 'Nook.exe'
    $link.WorkingDirectory = $dir
    $link.Save()

    Start-Process (Join-Path $dir 'Nook.exe') -ArgumentList '--open'
    Write-Host ''
    Write-Host "Nook is installed. It's the island at the top of your screen: click it, or press Ctrl+Alt+Space, and type."
    Write-Host 'Try 25m tea, 17*23, or the name of an app. Esc folds it. Find it in Start any time.'
}
finally {
    Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
}
