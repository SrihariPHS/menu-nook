# Installs Nook for Windows, or updates it, for this account. No administrator needed. The website gives this one line:
#   irm https://nook.inkwork.studio/windows.txt | iex
& {
    $ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    if ([Environment]::OSVersion.Version.Build -lt 19041) { throw 'Nook needs Windows 11, or a recent Windows 10.' }
    # Always the newest: the same place Nook updates itself from.
    $from = if ($env:NOOK_FROM) { $env:NOOK_FROM } else { 'https://raw.githubusercontent.com/SrihariPHS/menu-nook/dist' }
    # What the computer is, even when this PowerShell is running as something else.
    $kind = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment').PROCESSOR_ARCHITECTURE
    $name = switch ($kind) { 'ARM64' { 'Nook-windows-arm64.zip' } 'AMD64' { 'Nook-windows.zip' } default { throw 'Nook needs 64-bit Windows.' } }
    $home_ = Join-Path $env:LOCALAPPDATA 'Programs\Nook'
    $work = Join-Path ([IO.Path]::GetTempPath()) ('nook-' + [Guid]::NewGuid().ToString('N'))
    New-Item $work -ItemType Directory | Out-Null
    try {
        Write-Host 'Downloading Nook...'
        $zip = Join-Path $work $name; $sums = Join-Path $work 'SHA256SUMS.txt'
        Invoke-WebRequest "$from/$name" -OutFile $zip -UseBasicParsing
        Invoke-WebRequest "$from/SHA256SUMS.txt" -OutFile $sums -UseBasicParsing
        $line = Get-Content $sums | Where-Object { ($_ -split '\s+')[1] -eq $name } | Select-Object -First 1
        if (-not $line -or ($line -split '\s+')[0] -ne (Get-FileHash $zip -Algorithm SHA256).Hash) { throw 'What came down is not what was published. Nothing was installed.' }
        Expand-Archive $zip (Join-Path $work 'new') -Force
        $new = Join-Path $work 'new\Nook'
        if (-not (Test-Path "$new\Nook.exe")) { throw 'What came down is not Nook. Nothing was installed.' }

        # The Nook already here, and only that one. Its timers, to-dos and settings are kept somewhere else.
        if (Test-Path "$home_\Uninstall.ps1") { & "$home_\Uninstall.ps1" -CloseOnly }
        $mine = { Get-Process Nook, nook, clipsync, pythonw -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$home_\*" } }
        & $mine | ForEach-Object { [void]$_.CloseMainWindow() }; if (& $mine) { Start-Sleep 1 }
        & $mine | Stop-Process -Force -ErrorAction SilentlyContinue; Start-Sleep -Milliseconds 500
        $old = "$home_.old"
        if (Test-Path $old) { Remove-Item $old -Recurse -Force }
        if (Test-Path $home_) { Move-Item $home_ $old }
        New-Item (Split-Path $home_) -ItemType Directory -Force | Out-Null
        try { Copy-Item $new $home_ -Recurse } catch {
            if (Test-Path $home_) { Remove-Item $home_ -Recurse -Force }
            if (Test-Path $old) { Move-Item $old $home_ }
            throw
        }
        if (Test-Path $old) { Remove-Item $old -Recurse -Force -ErrorAction SilentlyContinue }

        $link = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Programs')) 'Nook.lnk'))
        $link.TargetPath = "$home_\Nook.exe"; $link.WorkingDirectory = $home_; $link.Save()
        Start-Process "$home_\Nook.exe"
        Write-Host "Nook $((Get-Content "$home_\VERSION" -TotalCount 1).Trim()) is ready. Point at the top of your screen to open it, or press Ctrl+Alt+N."
    } finally { Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue }
}
