# Everything in Nook that is taken hold of and moved, moved as a hand would, with a picture while each is still held: a timer
# pulled out of the top of the screen, taken off its dial, tiles and tools put in another order, what shows beside the island,
# and files dropped on Nook and taken out again.
param([string]$Nook = 'build\Nook', [string]$Out = 'build\drags')
. (Join-Path $PSScriptRoot 'hand.ps1')

# Along the line in small steps, as a hand moves.
function Pull($x0, $y0, $x1, $y1, $steps = 14) { foreach ($k in 1..$steps) { [Hand]::Move([int]($x0 + ($x1 - $x0) * $k / $steps), [int]($y0 + ($y1 - $y0) * $k / $steps)); Wait 0.012 } }
function Take($x, $y) { Go $x $y; Wait 0.1; [Hand]::Down(); Wait 0.08 }
function Leave { [Hand]::Up(); Wait 0.5 }
function Kept($key) { $v = Settings; if ($v) { ($v | ConvertFrom-Json -AsHashtable)[$key] } }
function Shut { [void](Ask notch close); Go $mid 900; Wait 1 }

try { Start-Transcript "$Out\said.txt" | Out-Null } catch {}
try {
    # As it is once the welcome has been closed: a first start writes down what a new Nook has, and then it is over.
    Go $mid 700; $it = Begin; [Hand]::Leave($it.Id); if (-not $it.WaitForExit(6000)) { $it.Kill(); Wait 1 }
    $v = Settings; $v = if ($v) { $v | ConvertFrom-Json -AsHashtable } else { @{} }
    $v['general.onboarded'] = $true; $v['notch.open'] = 'click'; $v['live.timers'] = 'all'; $v | ConvertTo-Json -Depth 9 | Set-Content "$data\settings.json" -Encoding utf8NoBOM
    $it = Begin; See 'closed'
    # A timer out of the closed island: it hangs from it, stretches, comes away, joins again, and starts where it is let go.
    Take $mid 3; Pull $mid 3 $mid 60; See 'pull-short'; Pull $mid 60 $mid 170; Wait 0.1; See 'pull-long'
    Pull $mid 170 ($mid + 150) 200; Wait 0.1; See 'pull-aside'; Pull ($mid + 150) 200 $mid 330; Wait 0.06; See 'pull-breaking'; Wait 0.5; See 'pull-apart'
    Pull $mid 330 $mid 130; Wait 0.6; See 'pull-joined'; Leave; See 'pull-let-go'
    Until 'Pulling the closed island starts a timer' { (Timers).Count -eq 1 } { Ask timer list --json }; [void](Ask timer stop all); Wait 0.6
    # Back up to where it came from, and nothing starts.
    Take $mid 3; Pull $mid 3 $mid 90; Pull $mid 90 $mid 5; Wait 0.2; See 'pull-taken-back'; Leave
    Check 'Taken back up, no timer starts and Nook stays shut' ((Timers).Count -eq 0) (Ask timer list --json)
    # Only pressed, it still opens.
    Go $mid 3; Click; Wait 1.2; See 'pressed'; Go ($mid - 150) 60; $f = [Hand]::Front(); Check 'Pressed, it opens' ($f -match 'NookWindow') $f; Shut

    # Out of the open notch, which goes back up out of the way.
    [void](Ask notch home); Wait 1.4; Take $mid 12; Pull $mid 12 $mid 150; Wait 0.5; See 'pull-from-open'; Leave
    Until 'Pulling the open notch starts a timer' { (Timers).Count -eq 1 } { Ask timer list --json }; [void](Ask timer stop all); Shut
    # Off the dial.
    [void](Ask notch timer); Wait 1.4; Take ($mid - 165) 154; Pull ($mid - 165) 154 ($mid - 165) 300; Wait 0.2; See 'off-the-dial'; Leave
    Until 'Pulling the dial starts a timer' { (Timers).Count -eq 1 } { Ask timer list --json }
    # Turned.
    [void](Ask timer stop all); [void](Ask notch timer); Wait 1; Take ($mid - 165) 154; Pull ($mid - 165) 154 ($mid - 260) 156; See 'dial-held'; Leave; Wait 0.5; See 'dial-let-go'

    # The strip and Home's tiles, in another order.
    [void](Ask notch home); Wait 1.4; $was = Kept 'notch.stripPicks'; Take ($mid - 50) 285; Pull ($mid - 50) 285 ($mid - 160) 285; Wait 0.2; See 'strip-held'; Leave; Wait 0.6; See 'strip-let-go'
    Check 'A tool is moved along the strip' ((Kept 'notch.stripPicks') -ne $was) "still $was"
    Shut

    # Beside the island: two more timers, one carried away.
    foreach ($t in 'tea', 'eggs', 'bread') { [void](Ask timer "$(20 + $t.Length)m" $t); Wait 0.25; See "budding-$t" }; Wait 1.5; See 'beside'
    $x = $mid + 74; Go $x 12; Wait 0.8; See 'beside-pointed'; Take $x 12; Pull $x 12 ($x + 66) 60; Wait 0.25; See 'beside-held'; Pull ($x + 66) 60 ($x + 166) 260; Wait 0.3; See 'beside-far'; Leave; See 'beside-let-go'
    [void](Ask timer stop all); Shut

    # Files from another program, onto Nook and out of it.
    $file = Join-Path $data 'Notes.txt'; 'Kept in the tray' | Set-Content $file; $got = Join-Path $data 'got.txt'
    $program = Join-Path $data 'other.ps1'; @'
param($file, $got)
Add-Type -AssemblyName System.Windows.Forms
$f = [Windows.Forms.Form]@{ Text = 'Another program'; StartPosition = 'Manual'; Left = 300; Top = 600; Width = 400; Height = 200; TopMost = $true; AllowDrop = $true }
$f.Add_MouseDown({ 'yes' | Set-Content "$got.pressed"; $l = [Collections.Specialized.StringCollection]::new(); [void]$l.Add($file); $d = [Windows.Forms.DataObject]::new(); $d.SetFileDropList($l); [void]$f.DoDragDrop($d, 'Copy') })
$f.Add_QueryContinueDrag({ 'yes' | Set-Content "$got.carried" })
$f.Add_DragEnter({ $_.Effect = 'Copy' }); $f.Add_DragDrop({ $_.Data.GetFileDropList() -join ';' | Set-Content $got }); [Windows.Forms.Application]::Run($f)
'@ | Set-Content $program
    $other = Start-Process pwsh -PassThru -NoNewWindow -ArgumentList '-NoProfile', '-STA', '-File', $program, $file, $got -RedirectStandardError "$Out\other.txt"
    Wait 3; Take 500 720; Pull 500 720 900 300
    # The first drag of a slow PC takes a while to begin, and until then there is no file to notice.
    foreach ($k in 1..40) { if (Test-Path "$got.carried") { break }; Go 900 300; Wait 0.25 }; Check 'Another program carries a file' (Test-Path "$got.carried"); Write-Host "It began after $k looks"
    Pull 900 300 $mid 4; Wait 1.2; See 'file-over-nook'; Pull $mid 4 ($mid - 60) 110; Wait 0.6; See 'file-over-a-place'; Leave; Wait 1; See 'file-dropped'
    Until 'A file dropped on Nook is kept' { (Ask tray list) -match 'Notes' } { Ask tray list }
    if ((Ask tray list) -notmatch 'Notes') { [void](Ask tray add $file) }
    [void](Ask notch tray); Wait 1.6; See 'tray'
    # The window Nook opens in is larger than the notch, and what is behind the rest of it still gets its clicks.
    Remove-Item "$got.pressed" -ErrorAction Ignore; Take 500 720; Leave; Wait 0.6; See 'pressed-behind'
    Check 'A click beside the open notch reaches what is behind it' (Test-Path "$got.pressed")
    Remove-Item $got -ErrorAction Ignore; [void](Ask notch tray); Wait 1.6
    $x = $mid - 241; Go $x 100; Wait 0.3; Take $x 100; Pull $x 100 700 400; Wait 0.3; See 'file-taken'; Pull 700 400 500 720; Wait 0.4; Leave; Wait 0.6; See 'file-put-down'
    Check 'A file is taken out of the tray into another program' ((Get-Content $got -ErrorAction Ignore) -match 'Notes') (Get-Content $got -ErrorAction Ignore)
    Check 'Nook is still running' (-not $it.HasExited)
} finally {
    if ($other -and -not $other.HasExited) { $other.Kill() }
    if ($it -and -not $it.HasExited) { $it.Kill() }
    Copy-Item "$data\host.log" $Out -ErrorAction Ignore
    Get-ChildItem "$Out\*.txt", "$Out\host.log" -ErrorAction Ignore | Where-Object Length -gt 0 | ForEach-Object { Write-Host "--- $($_.Name)"; Get-Content $_ -Tail 30 }
}
Write-Host "$(@($script:kept | Where-Object ok).Count) of $($script:kept.Count) checks passed"
if ($script:bad.Count) { exit 1 }
