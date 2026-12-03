#!/bin/zsh
# Samples Nook's CPU, idle wakeups and energy impact while it sits in the menu bar.
# Usage: scripts/energy-check.sh [seconds]   (default 30; leave the folder and reader closed)
# Target: ~0% CPU and < 1 wakeup/s at idle, even with a timer running.
set -euo pipefail
secs=${1:-30}
pid=$(pgrep -x Nook) || { echo "Nook isn't running"; exit 1; }
echo "Sampling Nook (pid $pid) for ${secs}s…"
# top's IDLEW column is a running total, so wakeups are the difference between two samples.
top -l 2 -s $secs -pid $pid -stats pid,command,cpu,idlew,power,mem | awk -v pid=$pid '$1 == pid' | tr -d '+-' |
  awk -v s=$secs 'NR == 1 { w = $4 } NR == 2 {
    printf "CPU %s%%  idle wakeups %d in %ss (%.2f/s)  energy impact %s  memory %s\n", $3, $4 - w, s, ($4 - w) / s, $5, $6 }'
