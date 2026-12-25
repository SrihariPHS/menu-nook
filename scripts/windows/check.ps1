# Uses Nook as somebody would, with a home of its own: points at it, types, clicks, copies, opens a book and a website, quits and
# comes back. Each step is checked through Nook's own commands and kept as a picture.
param([string]$Nook = 'build\Nook', [string]$Out = 'build\check')
. (Join-Path $PSScriptRoot 'hand.ps1')

# A small PDF of three pages, made here.
$pdf = Join-Path $data 'Sample.pdf'; $parts = @('<</Type/Catalog/Pages 2 0 R>>', '<</Type/Pages/Count 3/Kids[3 0 R 5 0 R 7 0 R]>>')
foreach ($k in 1..3) { $t = "BT /F1 48 Tf 72 640 Td (Page $k of a book) Tj 0 -60 Td /F1 18 Tf (Words to read on page $k.) Tj ET"; $parts += "<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]/Contents $(2 + 2 * $k) 0 R/Resources<</Font<</F1<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>>>>>>>", "<</Length $($t.Length)>>stream`n$t`nendstream" }
$body = "%PDF-1.4`n"; $at = @(); foreach ($i in 0..($parts.Count - 1)) { $at += $body.Length; $body += "$($i + 1) 0 obj`n$($parts[$i])`nendobj`n" }
$x = $body.Length; $body += "xref`n0 $($parts.Count + 1)`n0000000000 65535 f `n" + (($at | ForEach-Object { '{0:d10} 00000 n ' -f $_ }) -join "`n") + "`ntrailer<</Size $($parts.Count + 1)/Root 1 0 R>>`nstartxref`n$x`n%%EOF"
[IO.File]::WriteAllText($pdf, $body, [Text.Encoding]::ASCII)

try { Start-Transcript "$Out\said.txt" | Out-Null } catch {}
try {
    # The first time: the welcome, and its Next button.
    Go $mid 700; $it = Begin
    Check 'It starts and stays running' (-not $it.HasExited) "ended with $($it.ExitCode)"
    See 'welcome'; Go ($mid + 287) 417; Click; Wait 1.5; See 'welcome-next'
    Check 'nook help' ((Ask help) -match 'nook timer') $script:code
    [void](Ask nonsense); Check 'A wrong command says so' ($script:code -eq 2) $script:code
    [Hand]::Leave($it.Id); $left = $it.WaitForExit(6000); Check 'It leaves when asked' $left; if (-not $left) { $it.Kill(); Wait 1 }
    Check 'It leaves cleanly' ($it.ExitCode -eq 0) $it.ExitCode
    $v = Settings; $v = if ($v) { $v | ConvertFrom-Json -AsHashtable } else { @{} }
    $v['general.onboarded'] = $true; $v['notch.open'] = 'hover'; $v | ConvertTo-Json -Depth 9 | Set-Content "$data\settings.json" -Encoding utf8NoBOM
    $it = Begin; See 'closed'; [void](Rest 'Just started')

    # By pointer.
    Go $mid 2; Wait 1.6; See 'pointed-at'
    Go $mid 900; Wait 2.2; See 'left'
    # By keys, then straight into typing.
    Open { Keys 0x11, 0x12, 0x4E; Wait 1.4 }; See 'opened-by-keys'
    [Hand]::Keys('25m tea'); Wait 0.8; See 'typed'; Keys 0x0D
    Until 'Typing 25m tea starts a timer' { (Ask timer list --json) -match 'tea' } { Ask timer list --json }; See 'timer-started'
    Keys 0x1B; Wait 0.9; Keys 0x1B; Wait 0.9; See 'beside-the-camera'; Write-Host ('Closed: ' + [Hand]::Front())

    # Written without keys, straight after opening.
    Open { [void](Ask notch home); Wait 1.6 }; [Hand]::Type('10m egg'); Wait 0.8; See 'written'; Keys 0x0D
    Until 'Words from no keyboard are taken too' { (Ask timer list --json) -match 'egg' } { Ask timer list --json }; [void](Ask timer stop egg); $lost = [int]($script:code -ne 0)

    # Each one asks Windows for a notification and takes it back. Nook once stopped for good here, now and then.
    foreach ($i in 1..15) {
        [void](Ask timer '5m' "quick$i"); $lost += [int]($script:code -ne 0)
        # A command is answered before the timer is saved, so the next one can be too early to find it.
        foreach ($k in 1..20) { [void](Ask timer stop "quick$i"); if ($script:code -ne 2) { break }; Wait 0.05 }; $lost += [int]($script:code -ne 0)
    }
    Until 'Timers started and stopped quickly' { $lost -eq 0 -and (Ask timer list --json) -notmatch 'quick|egg' } { "$lost commands got no answer: $(Ask timer list --json)" }

    # Home's own buttons, and the strip under it.
    [void](Ask notch home); Wait 1.6; See 'home'; Go ($mid - 27) 88; Click
    Until 'Home''s pause button pauses' { (Timers | Select-Object -First 1).state -eq 'paused' } { Ask timer list --json }; See 'paused'
    Go ($mid - 114) 286; Wait 0.4; See 'over-the-strip'; Click; Wait 1.6; See 'plan'
    Go ($mid - 150) 60; Click; Wait 0.4; Write-Host ([Hand]::Front()); [Hand]::Keys('buy milk tomorrow 4pm'); Wait 0.4; Keys 0x0D
    Until 'A to-do typed on Plan' { (Ask plan list --json) -match 'buy milk' } { Ask plan list --json }; See 'to-do-added'
    [void](Ask timer '45m' stretch); Until 'Two timers' { (Timers).Count -ge 2 } { Ask timer list --json }

    Set-Clipboard 'Copied on Windows'; Wait 1.2; Set-Clipboard 'And another'
    Until 'What is copied is kept' { $c = Ask clipboard list --json; $c -match 'Copied on Windows' -and $c -match 'And another' } { Ask clipboard list --json }
    # Another program, a clipboard manager say, can have the clipboard open just when Nook looks.
    [Hand]::CopyWatched('Copied while watched', 2500)
    Until 'A copy another program was looking at is kept' { (Ask clipboard list --json) -match 'Copied while watched' } { Ask clipboard list --json }
    foreach ($page in 'clipboard', 'feeds', 'media', 'all') { [void](Ask notch $page); Wait 1.4; See "page-$page" }
    [void](Ask stats on); [void](Ask notch stats); Wait 5; See 'page-stats'
    [void](Ask notch inbox); Wait 1.2; See 'page-inbox'

    [void](Ask notch timer); Wait 1.4; Go ($mid - 165) 153; Wait 0.3; [Hand]::Wheel(-360); Wait 0.8; See 'dial-turned'
    [void](Ask notch home); Wait 1.4; Go ($mid - 176) 286; [Hand]::RightClick(); Wait 0.9; See 'right-click'; Keys 0x1B; Wait 0.5
    [void](Ask notch close); Wait 0.8

    [void](Ask book open $pdf); Wait 3; See 'book'; Check 'A book opens' ((Ask book status --json) -match 'Sample') (Ask book status --json)
    [void](Ask book page 2); Until 'Turning to a page' { (Ask book status --json) -match '"page"\s*:\s*2' } { Ask book status --json }; Wait 1; See 'book-page-2'
    Keys 0x27; Until 'The right arrow turns the page' { (Ask book status --json) -match '"page"\s*:\s*3' } { Ask book status --json }
    [void](Ask book close); Wait 1
    [void](Ask float open https://example.com --page); Wait 8; See 'website'; Check 'A website opens' ((Ask float list --json) -match 'example') (Ask float list --json)
    [void](Ask float close all); Wait 1

    # Settings: a switch, and searching.
    [void](Ask settings timer); Wait 2.5; See 'settings'; $was = Settings; Go ($mid + 387) 270; Click; Wait 1.2
    Check 'A switch in Settings is kept' ((Settings) -ne $was); See 'switched'; Click; Wait 0.8
    Go ($mid - 340) 166; Click; Wait 0.4; [Hand]::Type('clipboard'); Wait 1; See 'settings-search'
    Go ($mid - 435) 120; Click; Wait 1; See 'settings-closed'

    # A timer that ends.
    [void](Ask timer '3s' ready); Wait 5; See 'timer-ended'; Until 'A timer ends' { -not ((Ask timer list --json) -match 'ready') } { Ask timer list --json }; Wait 6

    [void](Ask notch close); Go $mid 900; Wait 8
    $c = Rest 'At rest with a timer'; Check 'Quiet with a timer running' ($c -lt 3) "$c%"
    Check 'Only one Nook runs' ((Start-Process "$Nook\Nook.exe" -PassThru).WaitForExit(8000))

    # Again after quitting: everything is still there.
    [Hand]::Leave($it.Id); if (-not $it.WaitForExit(6000)) { Check 'It leaves again' $false; $it.Kill(); Wait 1 }
    $it = Begin; Check 'It starts again' (-not $it.HasExited)
    Check 'Timers survive' ((Ask timer list --json) -match 'stretch') (Ask timer list --json)
    Check 'To-dos survive' ((Ask plan list --json) -match 'milk')
    Check 'Clips survive' ((Ask clipboard list --json) -match 'Copied on Windows')
    [void](Ask notch home); Wait 1.6; See 'after-restart'
    [void](Ask timer stop all); [void](Ask notch close); Go $mid 900; Wait 6; $c = Rest 'At rest'; Check 'Nothing at rest' ($c -lt 0.5) "$c%"
} finally {
    if ($it -and -not $it.HasExited) { $it.Kill() }
    Get-Process msedgewebview2 -ErrorAction Ignore | Stop-Process -Force -ErrorAction Ignore
    Copy-Item "$data\host.log" $Out -ErrorAction Ignore
    Get-ChildItem "$Out\*.txt", "$Out\host.log" -ErrorAction Ignore | Where-Object Length -gt 0 | ForEach-Object { Write-Host "--- $($_.Name)"; Get-Content $_ -Tail 40 }
    Get-WinEvent -FilterHashtable @{LogName = 'Application'; ProviderName = 'Application Error' } -MaxEvents 3 -ErrorAction Ignore | ForEach-Object { Write-Host $_.Message }
}
Write-Host "$(@($script:kept | Where-Object ok).Count) of $($script:kept.Count) checks passed"
if ($script:bad.Count) { exit 1 }
