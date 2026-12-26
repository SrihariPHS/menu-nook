#!/bin/zsh
# Measures the Rust Nook and the Swift one the same way, side by side: size, launch, memory, and what they use at idle.
#   rust/scripts/measure.sh <Swift Nook.app> [seconds at idle, 20 usually]
# Both run as copies with names, settings and files of their own, so neither is the Nook you use. Neither copy answers
# nook:// links, watches the clipboard, or looks for updates. Takes about a minute.
set -euo pipefail
cd ${0:A:h}/..
swift=${1:?the Swift app to measure}; secs=${2:-20}
w=target/measure; rm -rf $w; mkdir -p $w; w=${w:A}
[[ -d target/app/Nook.app ]] || scripts/build-app.sh
swiftc -O scripts/measure/first-window.swift -o $w/first-window
typeset -A size pid ms
typeset -A from=(Swift $swift Rust target/app/Nook.app)
for k in Swift Rust; do
  a=$w/$k.app; cp -R $from[$k] $a
  size[$k]="$(stat -f %z $a/Contents/MacOS/Nook) $(du -sk $a | cut -f1)"
  id=app.nook.measure.$k
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $id" -c "Delete :CFBundleURLTypes" $a/Contents/Info.plist
  codesign --force --sign - $a 2>/dev/null
  mkdir -p $w/home.$k/Library/{Preferences,"Application Support"}
  defaults write $id general.onboarded -bool YES
  defaults write $id clipboard.show -bool NO
  defaults write $id tips.on -bool NO
  defaults write $id general.updates off
done
stop() { kill $pid[Swift] $pid[Rust] 2>/dev/null || true; sleep 0.5; for k in Swift Rust; do defaults delete app.nook.measure.$k 2>/dev/null || true; done }
trap stop EXIT
start() { # name: keeps the best of three, the first of which reads the program from disk
  local k=$1 i best=99999
  for i in 1 2 3; do
    [[ -n ${pid[$k]:-} ]] && { kill $pid[$k]; sleep 0.6 }
    out=($(CFFIXED_USER_HOME=$w/home.$k NOOK_DATA=$w/home.$k/data NOOK_PREFS=app.nook.measure.$k MallocSpaceEfficient=1 $w/first-window $w/$k.app/Contents/MacOS/Nook))
    pid[$k]=$out[1]; (( out[2] < best )) && best=$out[2]
  done
  ms[$k]=$best
}
start Swift; start Rust
memory() { footprint -p $1 2>/dev/null | awk '/phys_footprint:/ { print $2, $3; exit }' }
ask() { for k in Swift Rust; do open -g -a $w/$k.app "nook://notch/$1"; done }
sleep 6
print "$(date '+%d %b %Y'), $(sysctl -n machdep.cpu.brand_string), macOS $(sw_vers -productVersion), ${secs}s at idle\n"
used() { ps -o time= -p $1 | awk -F: '{ print ($1 * 60 + $2) * 1000 }' }
typeset -A fresh cpu wake open shut
for k in Swift Rust; do fresh[$k]=$(memory $pid[$k]); cpu[$k]=$(used $pid[$k]); done
top -l 2 -s $secs -pid $pid[Swift] -pid $pid[Rust] -stats pid,idlew | tr -d '+-' > $w/top
for k in Swift Rust; do
  cpu[$k]=$(( $(used $pid[$k]) - cpu[$k] ))
  wake[$k]=$(awk -v p=$pid[$k] -v s=$secs '$1 == p { if (n++) printf "%.2f", ($2 - w) / s; w = $2 }' $w/top)
done
# Measured only while it can be seen to be open: a click anywhere else closes it.
for k in Swift Rust; do
  open[$k]="didn’t stay open"
  for i in 1 2 3 4 5; do
    open -g -a $w/$k.app nook://notch/home; sleep 1.6
    m=$(memory $pid[$k]); (( $($w/first-window $pid[$k]) > 400 )) && { open[$k]=$m; break }
  done
done
ask close; sleep 16
for k in Swift Rust; do shut[$k]=$(memory $pid[$k]); done
mb() { printf '%.1f MB' $(( $1 / 1000000.0 )) }
row() { print "| $1 | $2 | $3 |" }
row "" Swift Rust; row "---" "---" "---"
s=(${=size[Swift]}); r=(${=size[Rust]})
row "The program itself" "$(mb $s[1])" "$(mb $r[1])"
row "The whole app" "$(mb $((s[2] * 1024)))" "$(mb $((r[2] * 1024)))"
row "Launch, to its first window" "$ms[Swift] ms" "$ms[Rust] ms"
row "Memory, never opened" "$fresh[Swift]" "$fresh[Rust]"
row "Memory, Home open" "$open[Swift]" "$open[Rust]"
row "Memory, closed again" "$shut[Swift]" "$shut[Rust]"
row "Processor time at idle, in ${secs}s" "$cpu[Swift] ms" "$cpu[Rust] ms"
row "Idle wakeups a second" "$wake[Swift]" "$wake[Rust]"
