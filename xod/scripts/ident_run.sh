#!/bin/bash
# SPDX-License-Identifier: MIT
#
# Identification measurement with the rewritten XOD.
#
#   sudo scripts/ident_run.sh [OUTDIR]        (inside tmux; about 11.5 h)
#
# Fan excitation, built for a Hammerstein-Wiener / Wiener identification:
#   1. slow ramp 0 -> 100 -> 0 % (1 %/min, 201 min): quasi-static points for the
#      output polynomial; the up and down ramps together show the thermal lag
#   2. step responses, 25 min each so the temperature settles:
#      0->30, 30->0, 0->80, 80->0, 0->30, 30->80, 80->30, 30->0 (200 min):
#      up and down steps of three sizes for the linear dynamics and hysteresis
#   3. 2 h random steps (0..100 %, 5..15 min; seeded, so it can be repeated):
#      rich excitation for the dynamics
#   4. validation (kept out of the estimation): ramps 0 -> 70 -> 10 -> 90 -> 0
#      (1 %/20 s), then one step 0 -> 30 -> 0 (25 min each)
#
# XOD runs the whole time with the model OFF (xod -o <csv> -m 0): the PHC is
# steered by the PI alone, so its frequency is the oscillator's frequency
# error, and the CSV has the temperatures (smoothed temp_osc_c and, once
# xod writes it, the raw temp_osc_raw_c) next to it.  The fan PWM and RPM are
# logged every second in fan_log.csv (unix time, to align with the CSV).
#
# Output (OUTDIR, default results/ident_<date>):
#   xod_ident.csv   XOD log (1 row / s)
#   fan_log.csv     Timestamp,PWM_Set,RPM_Read,time_unix_s
#   phases.csv      start time of every phase (for splitting the data)
#   xod.log, run.log, env.txt, config/ (config.h, model file, this script)
#
# Settings (environment variables, defaults in brackets):
#   FAN_DEV [/dev/serial/by-id/usb-Silicon_Labs_CP2102_USB_to_UART_Bridge_Controller_0001-if00-port0]
#   SENSOR_DEV [/dev/ttyUSB0]  XOD [build/xod]  SEED [1]  SETTLE0 [600] s at 0 % first
#   LOCK_TIMEOUT [600]
set -u
cd "$(dirname "$0")/.." || exit 1

FAN_DEV=${FAN_DEV:-/dev/serial/by-id/usb-Silicon_Labs_CP2102_USB_to_UART_Bridge_Controller_0001-if00-port0}
SENSOR_DEV=${SENSOR_DEV:-/dev/ttyUSB0}
XOD=${XOD:-build/xod}
SEED=${SEED:-1}
SETTLE0=${SETTLE0:-600}
LOCK_TIMEOUT=${LOCK_TIMEOUT:-600}
OUT=${1:-results/ident_$(date +%Y%m%d_%H%M)}

XOD_PID=
FAN_OPEN=0
CUR_PWM=0
PHASE=start

die() { echo "error: $*" >&2; exit 1; }
log() { echo "[$(date '+%F %T')] $*" | tee -a "$OUT/run.log"; }

# ---------------------------------------------------------------------------
# checks
[ "$(id -u)" -eq 0 ] || die "run as root: sudo $0"
[ -x "$XOD" ] || die "$XOD missing: build it first"
timeout 5 "$XOD" -Z > /dev/null 2>&1
[ $? -eq 2 ] || die "$XOD does not take the -o/-m options: rebuild it from the current src/xod.c"
[ -r src/config.h ] || die "src/config.h not found: run the script from the xod repository"
MODEL=$(awk '$2 == "XOD_MODEL_PATH" { gsub(/"/, "", $3); print $3 }' src/config.h)
[ -r "$MODEL" ] || die "model file '$MODEL' (XOD_MODEL_PATH of src/config.h) not found"
[ -e "$FAN_DEV" ] || die "fan controller $FAN_DEV not found (FAN_DEV=...; ls -l /dev/serial/by-id/)"
[ "$(readlink -f "$FAN_DEV")" != "$(readlink -f "$SENSOR_DEV")" ] ||
	die "FAN_DEV and the thermometer ($SENSOR_DEV) are the same port: fix XOD_SENSOR_DEV"
for p in $(pgrep -x xod); do die "an xod process is already running (pid $p)"; done
pgrep -a ptp4l | grep -q nullf ||
	die "no ptp4l with the nullf servo found (pgrep -a ptp4l): it must run, and must not steer the clock"

mkdir -p "$OUT/config" || die "cannot create $OUT"
OUT=$(cd "$OUT" && pwd)
CSV="$OUT/xod_ident.csv"

# ---------------------------------------------------------------------------
# fan
fan_open() {
	stty -F "$FAN_DEV" 115200 raw -echo -echoe -echok -echoctl -echoke -hupcl || die "cannot configure $FAN_DEV"
	exec 5<> "$FAN_DEV" || die "cannot open $FAN_DEV"
	FAN_OPEN=1
	sleep 2                                  # opening the port may reset the board
	printf 'on\r\n' >&5
	sleep 2
	flush_fan
}
flush_fan() { local x; while read -t 0.1 -r x <&5; do :; done; }
set_pwm() {
	[ "$FAN_OPEN" = 1 ] || return 0
	printf 'fan -p %d\r\n' "$1" >&5
	CUR_PWM=$1
	sleep 0.1
	flush_fan
}

# one row of fan_log.csv per second; returns 1 if xod died
NEXT_TICK=0
wait_and_log() {   # wait_and_log SECONDS
	local i rpm now st
	for ((i = 0; i < $1; i++)); do
		NEXT_TICK=$((NEXT_TICK + 1))
		kill -0 "$XOD_PID" 2>/dev/null || return 1
		printf 'rpm\r\n' >&5
		rpm=
		read -t 0.5 -r rpm <&5
		rpm=$(printf '%s' "$rpm" | tr -dc '0-9')
		echo "$(date '+%F %T'),$CUR_PWM,${rpm:-NaN},$(date +%s.%3N)" >> "$OUT/fan_log.csv"
		now=$(date +%s.%N)
		st=$(awk -v a="$NEXT_TICK" -v b="$now" 'BEGIN { print a - b }')
		awk -v s="$st" 'BEGIN { exit !(s > 0) }' && sleep "$st"
	done
	return 0
}
step() {   # step PWM SECONDS: set the fan, log, abort the run if xod died
	set_pwm "$1"
	wait_and_log "$2" || { log "xod died during phase $PHASE (pwm $1); see $OUT/xod.log"; exit 1; }
}
phase() { PHASE=$1; echo "$1,$(date +%s.%3N)" >> "$OUT/phases.csv"; log "--- phase $1"; }

cleanup() {
	trap - EXIT INT TERM
	set_pwm 0
	[ "$FAN_OPEN" = 1 ] && printf 'off\r\n' >&5
	if [ -n "$XOD_PID" ] && kill -0 "$XOD_PID" 2>/dev/null; then
		kill -TERM "$XOD_PID"
		wait "$XOD_PID" 2>/dev/null
	fi
	[ -n "${SUDO_USER:-}" ] && chown -R "$SUDO_USER": "$OUT"
	log "stopped (phase $PHASE)"
}

# ---------------------------------------------------------------------------
# start
cp src/config.h "$MODEL" "$0" "$OUT/config/"
{
	echo "start: $(date '+%F %T %Z')"
	echo "FAN_DEV=$FAN_DEV -> $(readlink -f "$FAN_DEV")  SENSOR_DEV=$SENSOR_DEV  SEED=$SEED  SETTLE0=$SETTLE0"
	echo "xod: $XOD, $(stat -c '%y' "$XOD"), sha256 $(sha256sum "$XOD" | cut -c1-16)"
	echo "ptp4l: $(pgrep -a ptp4l)"
	echo "host: $(hostname)  $(uname -srvm)"
	echo "git: $(git rev-parse --short HEAD 2>/dev/null) ($(git status --porcelain 2>/dev/null | wc -l) changed files)"
} > "$OUT/env.txt"
echo "Timestamp,PWM_Set,RPM_Read,time_unix_s" > "$OUT/fan_log.csv"
echo "phase,time_unix_s" > "$OUT/phases.csv"

trap cleanup EXIT
trap 'log "interrupted"; exit 130' INT TERM

fan_open
set_pwm 0
log "output: $OUT"
log "start xod (model off): $XOD -o $CSV -m 0"
"$XOD" -o "$CSV" -m 0 > "$OUT/xod.log" 2>&1 &
XOD_PID=$!

t0=$SECONDS
while :; do
	kill -0 "$XOD_PID" 2>/dev/null || die "xod died at start, see $OUT/xod.log"
	st=$( [ -s "$CSV" ] && tail -n 1 "$CSV" | awk -F, '$1 != "time_unix_s" { print $2 }')
	[ "$st" = LOCKED ] && break
	((SECONDS - t0 > 30)) && [ ! -s "$CSV" ] && die "xod wrote no CSV in 30 s, see $OUT/xod.log"
	((SECONDS - t0 > LOCK_TIMEOUT)) && die "xod not LOCKED in $LOCK_TIMEOUT s"
	sleep 1
done
log "xod LOCKED after $((SECONDS - t0)) s"

NEXT_TICK=$(date +%s)
total=$((SETTLE0 + 201 * 60 + 8 * 1500 + 7200 + 304 * 20 + 2 * 1500))
log "planned duration about $((total / 3600)) h $((total % 3600 / 60)) min (phase 3 may run up to 15 min longer)"

phase settle0
step 0 "$SETTLE0"

# Phase 1: slow ramp 0 -> 100 -> 0 %, 1 %/min (quasi-static characteristic)
phase ramp
for ((p = 0; p <= 100; p++)); do step "$p" 60; done
for ((p = 99; p >= 0; p--)); do step "$p" 60; done

# Phase 2: step responses, 25 min each (dynamics, delay, hysteresis); starts from 0 %
phase steps
for p in 30 0 80 0 30 80 30 0; do step "$p" 1500; done

# Phase 3: random steps, 0..100 %, 5..15 min, 2 h (seeded)
phase random
RANDOM=$SEED
el=0
while ((el < 7200)); do
	p=$((RANDOM % 101))
	w=$((RANDOM % 601 + 300))
	log "random step $p % for $w s"
	step "$p" "$w"
	el=$((el + w))
done

# Phase 4: validation ramps 0 -> 70 -> 10 -> 90 -> 0, 1 %/20 s
phase validation
cur=0
for tgt in 70 10 90 0; do
	if ((tgt > cur)); then
		for ((p = cur; p <= tgt; p++)); do step "$p" 20; done
	else
		for ((p = cur; p >= tgt; p--)); do step "$p" 20; done
	fi
	cur=$tgt
done
phase validation_step
step 30 1500
step 0 1500

phase end
log "measurement complete"
