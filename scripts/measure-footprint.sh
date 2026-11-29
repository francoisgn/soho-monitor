#!/usr/bin/env bash
# Measures the CPU footprint of a SohoMonitor.app build, the same way before and after a change (#103, #104).
#
# Usage: scripts/measure-footprint.sh --app <SohoMonitor.app> --panel shown|hidden [options]
#   --app <bundle>      the bundle to measure, e.g. build/SohoMonitor.app (never the installed one)
#   --panel shown|hidden  desktop panel visible or not at launch
#   --seconds <n>       measuring time after the warm-up (default 120)
#   --warmup <n>        seconds waited after the launch before measuring (default 20)
#   --label <name>      run name, also the output folder (default: the --panel value)
#   --out <dir>         where runs go (default: build/footprint)
#   --nas-demo <dir>    recorded DSM answers played back for the NAS card
#                       (default: Tests/SohoMonitorCoreTests/Fixtures/Synology)
#   --config <file>     configuration file (default: config/footprint-measure.yaml)
#   --tile-opacity <p>  Tile Opacity preference, percent (default 0, "Glass")
#   --panel-opacity <p> Panel Opacity preference, percent (default 100)
#   --min-visible <pct> a `shown` run below this average CPU % is reported as covered (default 0.2, see below)
#
# What it does: copies the bundle and gives the copy its own bundle identifier (so the installed app's preferences
# are neither read nor written), launches it with its own cache folder (CFFIXED_USER_HOME), the fixed configuration
# and the NAS demo fixtures, waits, then for --seconds records CPU time (`ps`), one `top` sample per second and, at
# the end, a 10 s `sample` of the stacks. It then quits the app it launched (also on error or Ctrl-C) and checks that
# no process of it is left. Output: <out>/<label>/{summary.txt,top.txt,ps.txt,sample.txt,app.log}; the summary also
# goes to stdout.
#
# Visible run: a `shown` run measures the visible state only if the screen is unlocked, the display awake and the
# panel uncovered. A locked screen or a sleeping display is read from the system; a covered panel is inferred (an
# occluded window is not drawn, so the CPU stays near zero): average CPU under --min-visible. The 0.2 % default is
# between the audit's locked figures (0.03-0.05 %) and its visible-like ones (0.5 % and more); calibrate it on the
# first visible baseline. A `shown` run that is not visible ends with `warn` and "locked or covered" in the summary.
#
# macOS only (top, ps, sample, ioreg, system_profiler, plutil, codesign). bash 3.2 compatible, BSD tools.
# Exit codes: 0 done (possibly with warnings); 1 error (usage, bundle, app exited early).
set -euo pipefail
export LC_ALL=C

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then G=$'\e[32m' Y=$'\e[33m' R=$'\e[31m' N=$'\e[0m'; else G='' Y='' R='' N=''; fi
ok() { printf '%sok%s    %s\n' "$G" "$N" "$*"; }
warn() { printf '%swarn%s  %s\n' "$Y" "$N" "$*"; }
ko() { printf '%sko%s    %s\n' "$R" "$N" "$*" >&2; exit 1; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
usage() { sed -n '2,/^# macOS only/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; }
die_usage() { printf '%sko%s    %s\n\n' "$R" "$N" "$*" >&2; usage; exit 1; }

app="" panel="" seconds=120 warmup=20 label="" out="$ROOT/build/footprint"
nas_demo="$ROOT/Tests/SohoMonitorCoreTests/Fixtures/Synology" config="$ROOT/config/footprint-measure.yaml"
tile_opacity=0 panel_opacity=100 min_visible=0.2
while [ $# -gt 0 ]; do
  case "$1" in
    -h | --help) usage; exit 0 ;;
    --app | --panel | --seconds | --warmup | --label | --out | --nas-demo | --config | --tile-opacity | \
      --panel-opacity | --min-visible)
      [ $# -ge 2 ] || die_usage "missing value for $1"
      case "$1" in
        --app) app="$2" ;;
        --panel) panel="$2" ;;
        --seconds) seconds="$2" ;;
        --warmup) warmup="$2" ;;
        --label) label="$2" ;;
        --out) out="$2" ;;
        --nas-demo) nas_demo="$2" ;;
        --config) config="$2" ;;
        --tile-opacity) tile_opacity="$2" ;;
        --panel-opacity) panel_opacity="$2" ;;
        --min-visible) min_visible="$2" ;;
      esac
      shift 2
      ;;
    *) die_usage "unknown argument: $1" ;;
  esac
done
[ "$(uname -s)" = Darwin ] || ko "macOS only"
[ -n "$app" ] || die_usage "--app <SohoMonitor.app> is required"
[ -x "$app/Contents/MacOS/SohoMonitor" ] || die_usage "not an executable bundle: $app"
case "$panel" in shown | hidden) ;; *) die_usage "--panel shown|hidden is required" ;; esac
for n in "$seconds" "$warmup" "$tile_opacity" "$panel_opacity"; do
  case "$n" in '' | *[!0-9]*) die_usage "not a whole number: '$n'" ;; esac
done
seconds=$((10#$seconds)) warmup=$((10#$warmup)) tile_opacity=$((10#$tile_opacity)) panel_opacity=$((10#$panel_opacity))
[ "$seconds" -ge 2 ] || die_usage "--seconds must be at least 2"
case "$min_visible" in '' | *[!0-9.]*) die_usage "--min-visible is not a number: '$min_visible'" ;; esac
[ -f "$config" ] || ko "configuration not found: $config"
[ -d "$nas_demo" ] || ko "NAS demo folder not found: $nas_demo"
[ -n "$label" ] || label="$panel"
case "$label" in '' | *[!A-Za-z0-9.-]* | .*) die_usage "--label may only use letters, digits, '.' and '-', and not start with '.'" ;; esac

run="$out/$label"
# Only a folder this script made (marker file) or a missing one is replaced: never an arbitrary --out/--label pair.
if [ -e "$run" ] && [ ! -f "$run/.footprint-run" ]; then
  ko "$run exists and is not a previous run: remove it or pick another --label/--out"
fi
rm -rf "$run"
mkdir -p "$run/home/Library/Caches"
touch "$run/.footprint-run"
run="$(cd "$run" && pwd)"
bundle_id="com.francoisgn.soho-monitor.footprint.$label"

# Own bundle identifier: a re-signed copy, so its preferences domain is its own (the audit saw a build share the
# installed app's Tile Opacity, Panel Opacity and position through the shared identifier).
copy="$run/SohoMonitor.app"
cp -R "$app" "$copy"
plutil -replace CFBundleIdentifier -string "$bundle_id" "$copy/Contents/Info.plist" || ko "cannot edit Info.plist"
codesign --force --sign - --identifier "$bundle_id" "$copy" >/dev/null 2>&1 || ko "codesign of the copy failed"
version="$(plutil -extract CFBundleShortVersionString raw -o - "$copy/Contents/Info.plist" 2>/dev/null || echo "?")"

# UserDefaults argument domain: overrides the saved value for this launch only and writes nothing. A plist value
# must be typed (`<true/>`, `<integer>0</integer>`): `NO` or `0` arrive as strings and are ignored (checked 2026-11-29).
if [ "$panel" = shown ]; then toggle='<true/>'; else toggle='<false/>'; fi

pid="" top_pid="" stopping=false
screen_locked() {
  ioreg -n Root -d1 -a 2>/dev/null |
    awk '/CGSSessionScreenIsLocked/ { getline; if ($0 ~ /true/) l = 1 } END { print (l ? "yes" : "no") }'
}
display_asleep() {
  system_profiler SPDisplaysDataType 2>/dev/null |
    awk -F': ' '/Display Asleep/ { if ($2 == "Yes") a = 1 } END { print (a ? "yes" : "no") }'
}
# 1 while the process this script launched is alive (by pid: no pattern matching on a path with regex characters).
leftover() { if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then echo 1; else echo 0; fi; }
alive() { kill -0 "$pid" 2>/dev/null || ko "the app exited during the run (see $run/app.log)"; }
cleanup() {
  $stopping && return 0
  stopping=true
  [ -z "$top_pid" ] || kill "$top_pid" 2>/dev/null || true
  [ -z "$pid" ] || kill "$pid" 2>/dev/null || true
  # Quit politely (SIGTERM above), then insist (SIGKILL) on the process this script launched.
  n=0
  while [ "$(leftover)" -gt 0 ] && [ "$n" -lt 10 ]; do sleep 0.5; n=$((n + 1)); done
  [ "$(leftover)" -eq 0 ] || { kill -9 "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; }
  defaults delete "$bundle_id" >/dev/null 2>&1 || true
  rm -rf "$copy"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP QUIT

spin() { # spin <seconds> <text>: waits, with a spinner on a terminal; stops with ko if the app dies
  local i=0 frames='|/-'"\\"
  while [ "$i" -lt "$1" ]; do
    if ! kill -0 "$pid" 2>/dev/null; then
      [ ! -t 1 ] || printf '\r\033[K'
      ko "the app exited during the run (see $run/app.log)"
    fi
    if [ -t 1 ]; then printf '\r%s %s (%s/%s s)' "${frames:$((i % 4)):1}" "$2" "$i" "$1"; fi
    sleep 1
    i=$((i + 1))
  done
  if [ -t 1 ]; then printf '\r\033[K'; fi
}
cpu_seconds() { # CPU time of the app in seconds, from ps "M:SS.cc" or "H:MM:SS"
  ps -o time= -p "$pid" | awk -F: '{ s = 0; for (i = 1; i <= NF; i++) s = s * 60 + $i; printf "%.2f", s }'
}

locked="$(screen_locked)" asleep="$(display_asleep)"
CFFIXED_USER_HOME="$run/home" SOHO_MONITOR_CONFIG="$config" SOHO_MONITOR_NAS_DEMO="$nas_demo" \
  "$copy/Contents/MacOS/SohoMonitor" -panel.visible "$toggle" \
  -panel.tileOpacity "<integer>$tile_opacity</integer>" -panel.opacity "<integer>$panel_opacity</integer>" \
  >"$run/app.log" 2>&1 &
pid=$!

spin "$warmup" "warming up"
t0="$(cpu_seconds)"
w0="$(date +%s)"
{ date; ps -o pid,%cpu,time,etime,rss -p "$pid"; } >"$run/ps.txt"
# The first `top` sample has no CPU delta (it is since launch): the summary drops it.
top -l "$((seconds + 1))" -s 1 -pid "$pid" -stats pid,cpu,time,idlew,power >"$run/top.txt" &
top_pid=$!
spin "$seconds" "measuring (panel $panel)"
wait "$top_pid" || true
top_pid=""
alive
t1="$(cpu_seconds)"
w1="$(date +%s)"
{ date; ps -o pid,%cpu,time,etime,rss -p "$pid"; } >>"$run/ps.txt"
# The state can change during a long run (screen saver, lock): the run counts as locked if it was at either end.
[ "$(screen_locked)" = no ] || locked=yes
[ "$(display_asleep)" = no ] || asleep=yes
children="$( (pgrep -P "$pid" || true) | wc -l | tr -d ' ')"
sample_ok=true
alive
[ ! -t 1 ] || printf 'sampling the stacks (10 s)\r'
sample "$pid" 10 -file "$run/sample.txt" >/dev/null 2>&1 || sample_ok=false
[ ! -t 1 ] || printf '\033[K'
cleanup
left="$(leftover)"

load="$(sysctl -n vm.loadavg | tr -d '{}' | awk '{ print $1, $2, $3 }')"
chip="$(sysctl -n machdep.cpu.brand_string 2>/dev/null || uname -m)"
visible=n/a
if [ "$panel" = shown ]; then
  visible=yes
  [ "$locked" = no ] && [ "$asleep" = no ] || visible=no
fi
awk -v pid="$pid" -v t0="$t0" -v t1="$t1" -v w0="$w0" -v w1="$w1" -v panel="$panel" -v locked="$locked" \
  -v asleep="$asleep" -v label="$label" -v app="$(basename "$app")" -v version="$version" -v chip="$chip" \
  -v load="$load" -v tile="$tile_opacity" -v popacity="$panel_opacity" -v minvis="$min_visible" \
  -v visible="$visible" -v children="$children" -v left="$left" '
  $1 == pid { n++; if (n > 1) { m++; v[m] = $2 + 0; sum += $2; if (m == 1) idle0 = $4 + 0; idle1 = $4 + 0 } }
  END {
    for (i = 1; i <= m; i++) for (j = i + 1; j <= m; j++) if (v[j] < v[i]) { x = v[i]; v[i] = v[j]; v[j] = x }
    wall = w1 - w0
    avg = (wall > 0 ? (t1 - t0) / wall * 100 : 0)
    if (visible == "yes" && avg < minvis) visible = "covered"
    printf "label            %s\n", label
    printf "bundle           %s (version %s)\n", app, version
    printf "machine          %s, load average %s\n", chip, load
    printf "panel toggle     %s   tile opacity %s %%, panel opacity %s %%\n", panel, tile, popacity
    printf "screen locked    %s   display asleep %s\n", locked, asleep
    printf "wall             %d s\n", wall
    printf "cpu time         %.2f s  => average %.2f %% of one core\n", t1 - t0, avg
    if (m > 0) {
      p = int(m * 0.95 + 0.999); if (p < 1) p = 1
      printf "top samples      %d: mean %.2f %%, median %.2f %%, p95 %.2f %%, max %.2f %%, idle wake-ups/s %.1f\n", \
        m, sum / m, v[int((m + 1) / 2)], v[p], v[m], (m > 1 ? (idle1 - idle0) / (m - 1) : 0)
    } else {
      printf "top samples      none\n"
    }
    printf "child processes  %s at the end of the run; left after quit: %s\n", children, left
    if (panel == "shown") {
      if (visible == "yes") printf "run              visible (unlocked, display awake, sampling seen)\n"
      else printf "run              locked or covered (not the visible state)\n"
    } else {
      printf "run              panel hidden\n"
    }
  }' "$run/top.txt" | tee "$run/summary.txt"

[ "$left" -eq 0 ] || ko "a SohoMonitor process of this run is still alive"
$sample_ok || warn "sample failed (permission?): no stack sample, the summary is still written"
if [ "$panel" = shown ] && grep -q "^run .*locked or covered" "$run/summary.txt"; then
  warn "locked or covered (screen locked=$locked, display asleep=$asleep, or the panel is covered): not the visible state"
fi
ok "$run/summary.txt"
