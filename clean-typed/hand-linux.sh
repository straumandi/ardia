#!/usr/bin/env bash
set -euo pipefail
what=${1:?}
case $what in allowed) echo "post events true"; exit 0 ;; screen) xdotool getdisplaygeometry | tr ' ' x; exit 0 ;; esac
family() { echo "$1"; local c; for c in $(pgrep -P "$1" || true); do family "$c"; done; }
best= area=0
for p in $(family "${2:?}"); do for w in $(xdotool search --onlyvisible --pid "$p" 2>/dev/null || true); do
  eval "$(xdotool getwindowgeometry --shell "$w" | grep -E '^(X|Y|WIDTH|HEIGHT)=')"
  if ((WIDTH * HEIGHT > area)); then area=$((WIDTH * HEIGHT)) best=$w x=$X y=$Y wide=$WIDTH high=$HEIGHT; fi
done; done
[ -n "$best" ] || { echo "no window on screen"; exit 4; }
xdotool windowactivate --sync "$best"; sleep 0.2
[ "$(xdotool getactivewindow)" = "$best" ] || { echo "the window isn't in front"; exit 5; }
case $what in
  click) at=$(awk -v x="$x" -v y="$y" -v w="$wide" -v h="$high" -v a="$3" -v b="$4" 'BEGIN { printf "%d %d", x + w * a, y + h * b }'); xdotool mousemove $at; sleep 0.15; xdotool click 1; sleep 0.2; echo "clicked $at in the window $x,$y ${wide}x$high" ;;
  type) xdotool type --delay 50 "$3"; echo "typed ${#3} keys" ;;
  first) xdotool key ctrl+1; echo "pressed Ctrl 1" ;;
  next) xdotool key ctrl+Next; echo "pressed Ctrl Page Down" ;;
  prev) xdotool key ctrl+Prior; echo "pressed Ctrl Page Up" ;;
  right) xdotool mousemove "$3" "$4"; sleep 0.25; xdotool click 3; sleep 0.2; echo "right-clicked $3,$4" ;;
  keys) xdotool key "$3"; echo "pressed $3" ;;
  at) xdotool mousemove "$3" "$4"; sleep 0.25; xdotool click 1; sleep 0.2; echo "clicked $3,$4" ;;
  over) xdotool mousemove "$3" "$4"; sleep 0.1; xdotool mousemove_relative 3 1; sleep 0.5; echo "moved to $3,$4" ;;
  frame) echo "$x $y $wide $high" ;;
  exact) xwininfo -id "$best" | awk '/Absolute upper-left X/{x=$NF} /Absolute upper-left Y/{y=$NF} /^  Width/{w=$NF} /^  Height/{h=$NF} END{print x, y, w, h}' ;;
  *) exit 2 ;;
esac
