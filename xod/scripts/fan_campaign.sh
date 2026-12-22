#!/bin/bash
# SPDX-License-Identifier: MIT
#
# Fan campaign: controlled temperature steps DURING the holdover.
# Runs unattended until DEADLINE; start it inside tmux:
#
#   sudo scripts/fan_campaign.sh [OUTDIR]
#
# The fan controller (ESP32, "fan -p <0..100>" commands over USB serial)
# cools the NIC.  On the test server 100 % PWM cools the oscillator by about
# 17 degC (63 % of it in about 70 s); warming back takes 30+ minutes.
#
# Profiles (fan PWM, times are seconds after the switch to holdover):
#   cool<P>   fan 0 % while LOCKED, P % from +60 s to the end      (cooling step)
#   pulse<P>  fan 0 % while LOCKED, P % from +60 s to +360 s, then 0 (cool + rewarm)
#   warm<P>   fan P % while LOCKED, 0 % from +60 s to the end      (warming step)
# with P = PWM_MID (30) and, for the cooling step, P = PWM_BIG (80, BIG=1).
# Every profile runs with both strategies: compensate (model holdover) and
# identify (frozen holdover).  Every round runs all cases in a new random order.
#
# One run: set the fan to its LOCKED level -> start xod -> LOCKED -> wait until
# the oscillator temperature is steady (at least SETTLE_MIN s, at most
# SETTLE_MAX s; steady = changed less than SETTLE_DT degC in SETTLE_WIN s)
# -> SIGUSR1 (forced holdover) -> fan profile during HOLD_S s -> stop xod.
#
# Version for the rewritten XOD (2026-11): no xodctl and no config file.
# xod is started as  xod -o <csv> -m <1|0>  (compensate: model on,
# identify: model off = frozen holdover); its state and temperature are read
# from the last line of its CSV; the holdover is switched with kill -USR1.
# Everything else (interface, ptp4l socket, sensor, model file, PI settings)
# comes from src/config.h, which is copied into the output.  Run it from the
# repository (it cds to the directory above scripts/), because xod opens the
# model file with a relative path.
# ptp4l keeps measuring, so the offset column of the run's CSV is the
# holdover time error.  Every fan command is logged in fan_log.csv.
#
# ptp4l, retries, deadline, resume, STOP file, runs.csv / ops.csv /
# summary.txt: exactly as in scripts/thesis_campaign.sh.  The block is "F".
#
# Settings (environment variables, defaults in brackets):
#   DEADLINE ["2026-11-10 14:00"]  ROUNDS [6]  HOLD_S [1200]
#   PWM_MID [30]  PWM_BIG [80]  BIG [1] (0: no PWM_BIG runs)  FAN_IDLE [0]
#   STEP_AT [60] s after the switch the fan changes  PULSE_S [300] pulse length
#   FAN_DEV [/dev/serial/by-id/usb-Silicon_Labs_CP2102_USB_to_UART_Bridge_Controller_0001-if00-port0]
#   SETTLE_MIN [600]  SETTLE_MAX [2700]  SETTLE_WIN [300]  SETTLE_DT [0.3]
#   IFACE [enp1s0f0np0] (only for the environment snapshot; xod uses config.h)
#   XOD [build/xod]  XOD_ARGS []  UDS [/var/run/ptp4l]
#   SENSOR_DEV [/dev/ttyUSB0] (XOD_SENSOR_DEV of config.h; checked against FAN_DEV)
#   ONLY_MODE [] identify: only the frozen runs (validation data for offline
#   model tests), compensate: only the model runs, empty: both
#   PTP4L_RESTART [1]  GM_WAIT [30]  LOCK_TIMEOUT [600]  MAX_TRY [3]  RETRY_PAUSE [300]
set -u

cd "$(dirname "$0")/.." || exit 1

DEADLINE=${DEADLINE:-2026-11-10 14:00}
ROUNDS=${ROUNDS:-6}
HOLD_S=${HOLD_S:-1200}
PWM_MID=${PWM_MID:-30}
PWM_BIG=${PWM_BIG:-80}
BIG=${BIG:-1}
FAN_IDLE=${FAN_IDLE:-0}
STEP_AT=${STEP_AT:-60}
PULSE_S=${PULSE_S:-300}
FAN_DEV=${FAN_DEV:-/dev/serial/by-id/usb-Silicon_Labs_CP2102_USB_to_UART_Bridge_Controller_0001-if00-port0}
SETTLE_MIN=${SETTLE_MIN:-600}
SETTLE_MAX=${SETTLE_MAX:-2700}
SETTLE_WIN=${SETTLE_WIN:-300}
SETTLE_DT=${SETTLE_DT:-0.3}
IFACE=${IFACE:-enp1s0f0np0}
XOD=${XOD:-build/xod}
SENSOR_DEV=${SENSOR_DEV:-/dev/ttyUSB0}
ONLY_MODE=${ONLY_MODE:-}
read -r -a XOD_EXTRA <<< "${XOD_ARGS:-}"
UDS=${UDS:-/var/run/ptp4l}
PTP4L_RESTART=${PTP4L_RESTART:-1}
GM_WAIT=${GM_WAIT:-30}
LOCK_TIMEOUT=${LOCK_TIMEOUT:-600}
MAX_TRY=${MAX_TRY:-3}
RETRY_PAUSE=${RETRY_PAUSE:-300}
SETTLE_S=${SETTLE_S:-10}
LOCK_EST=120             # s, lock time assumed when checking the deadline
CHECK_S=${CHECK_S:-500}  # s, holdover error also reported at this time
OUT=${1:-results/fan_$(date +%Y%m%d_%H%M)}

# Cases.  The fields: name, block, mode, max LOCKED seconds, holdover seconds,
# big (1 = only when BIG=1), then xod -O overrides and the fan settings
# fan_start=<PWM while LOCKED> and fan=<t>:<PWM>;<t>:<PWM>... (t = s after the switch).
CASES=(
	"compensate_cool$PWM_MID  F compensate $SETTLE_MAX $HOLD_S 0 fan_start=0 fan=$STEP_AT:$PWM_MID"
	"identify_cool$PWM_MID    F identify   $SETTLE_MAX $HOLD_S 0 fan_start=0 fan=$STEP_AT:$PWM_MID"
	"compensate_pulse$PWM_MID F compensate $SETTLE_MAX $HOLD_S 0 fan_start=0 fan=$STEP_AT:$PWM_MID;$((STEP_AT + PULSE_S)):0"
	"identify_pulse$PWM_MID   F identify   $SETTLE_MAX $HOLD_S 0 fan_start=0 fan=$STEP_AT:$PWM_MID;$((STEP_AT + PULSE_S)):0"
	"compensate_warm$PWM_MID  F compensate $SETTLE_MAX $HOLD_S 0 fan_start=$PWM_MID fan=$STEP_AT:0"
	"identify_warm$PWM_MID    F identify   $SETTLE_MAX $HOLD_S 0 fan_start=$PWM_MID fan=$STEP_AT:0"
	"compensate_cool$PWM_BIG  F compensate $SETTLE_MAX $HOLD_S 1 fan_start=0 fan=$STEP_AT:$PWM_BIG"
	"identify_cool$PWM_BIG    F identify   $SETTLE_MAX $HOLD_S 1 fan_start=0 fan=$STEP_AT:$PWM_BIG"
)

XOD_PID=
LOAD_PID=
CUR_ID=
FAN_OPEN=0
PTP4L_PID=
PT_CMD=()
PT_CWD=/

log() { echo "[$(date '+%F %T')] $*" | tee -a "$OUT/campaign.log"; }
die() { echo "error: $*" >&2; exit 1; }
now() { date +%s; }

# load_case NAME: sets K_NAME K_BLOCK K_MODE K_LOCKED K_HOLD K_BIG K_OVR (array of
# "-O x=y"), K_FAN_START and K_FAN_EVENTS
load_case() {
	local line rest o
	for line in "${CASES[@]}"; do
		read -r K_NAME K_BLOCK K_MODE K_LOCKED K_HOLD K_BIG rest <<< "$line"
		[ "$K_NAME" = "$1" ] || continue
		K_OVR=()
		K_FAN_START=$FAN_IDLE
		K_FAN_EVENTS=
		for o in $rest; do
			case "$o" in
			fan_start=*) K_FAN_START=${o#fan_start=} ;;
			fan=*) K_FAN_EVENTS=${o#fan=} ;;
			esac
		done
		return 0
	done
	return 1
}

cases_of() {   # cases_of BLOCK: names of the cases of a block, in table order
	local line n b m _l _h big _r
	for line in "${CASES[@]}"; do
		read -r n b m _l _h big _r <<< "$line"
		[ "$b" = "$1" ] || continue
		[ -n "$ONLY_MODE" ] && [ "$m" != "$ONLY_MODE" ] && continue
		[ "$big" = 1 ] && [ "$BIG" != 1 ] && continue
		echo "$n"
	done
}

est_of() {     # est_of CASE: expected duration of a run in seconds
	load_case "$1" || return 1
	echo $((LOCK_EST + K_LOCKED + K_HOLD + SETTLE_S + 20))
}

# ---------------------------------------------------------------------------
# ptp4l
ptp4l_pid() {  # PID of the ptp4l that owns $UDS, "" if none
	local p
	p=$(ss -xap 2>/dev/null | grep -F " $UDS " | grep -o 'pid=[0-9]*' | head -n 1)
	p=${p#pid=}
	if [ -n "$p" ] && [ "$(cat "/proc/$p/comm" 2>/dev/null)" = ptp4l ]; then
		echo "$p"
	fi
}

# Remember the command line of the running ptp4l (for a restart) and check
# that its servo is nullf, i.e. it never touches the clock.
inspect_ptp4l() {
	local pid=$1 i conf="" servo=""
	if [ ! -s "$OUT/ptp4l_cmdline.txt" ]; then
		tr '\0' '\n' < "/proc/$pid/cmdline" > "$OUT/ptp4l_cmdline.txt"
		readlink "/proc/$pid/cwd" > "$OUT/ptp4l_cwd.txt"
	fi
	mapfile -t PT_CMD < "$OUT/ptp4l_cmdline.txt"
	PT_CWD=$(cat "$OUT/ptp4l_cwd.txt" 2>/dev/null)
	[ -d "$PT_CWD" ] || PT_CWD=/
	for ((i = 1; i < ${#PT_CMD[@]}; i++)); do
		case "${PT_CMD[i]}" in
		-f) conf=${PT_CMD[i + 1]:-} ;;
		-f*) conf=${PT_CMD[i]#-f} ;;
		--clock_servo) servo=${PT_CMD[i + 1]:-} ;;
		--clock_servo=*) servo=${PT_CMD[i]#*=} ;;
		esac
	done
	if [ -n "$conf" ]; then
		[[ $conf = /* ]] || conf="$PT_CWD/$conf"
		[ -r "$conf" ] && cp "$conf" "$OUT/config/ptp4l.conf"
		[ -z "$servo" ] && servo=$(awk '$1 == "clock_servo" { s = $2 } END { print s }' "$conf" 2>/dev/null)
	fi
	PTP4L_SERVO=${servo:-pi}   # ptp4l's default servo is pi
}

restart_ptp4l() {
	local i p
	[ "$PTP4L_RESTART" = 1 ] && [ ${#PT_CMD[@]} -gt 0 ] || return 1
	log "restarting ptp4l: ${PT_CMD[*]}  (in $PT_CWD)"
	(cd "$PT_CWD" && exec setsid "${PT_CMD[@]}") >> "$OUT/ptp4l_restarted.log" 2>&1 < /dev/null &
	for ((i = 0; i < 20; i++)); do
		sleep 1
		p=$(ptp4l_pid)
		if [ -n "$p" ]; then
			PTP4L_PID=$p
			log "ptp4l runs again (pid $p), waiting ${GM_WAIT} s for the grandmaster"
			sleep "$GM_WAIT"
			return 0
		fi
	done
	log "ptp4l restart failed, see $OUT/ptp4l_restarted.log"
	return 1
}

ensure_ptp4l() {   # 0 when a ptp4l owns $UDS (restarting it if needed)
	local p
	p=$(ptp4l_pid)
	if [ -n "$p" ]; then
		[ "$p" != "$PTP4L_PID" ] && [ -n "$PTP4L_PID" ] && log "ptp4l pid changed: $PTP4L_PID -> $p"
		PTP4L_PID=$p
		return 0
	fi
	log "WARNING: no ptp4l owns $UDS"
	while :; do
		restart_ptp4l && return 0
		p=$(ptp4l_pid)
		[ -n "$p" ] && { PTP4L_PID=$p; return 0; }
		stop_requested && return 1
		(($(now) + RETRY_PAUSE > DEADLINE_S)) && return 1
		log "waiting ${RETRY_PAUSE} s for ptp4l"
		sleep "$RETRY_PAUSE"
	done
}

# ---------------------------------------------------------------------------
# processes
stop_pid() {   # stop_pid PID: SIGTERM, wait up to 10 s, then SIGKILL
	local pid=$1 i
	[ -n "$pid" ] && kill -0 "$pid" 2>/dev/null || return 0
	kill -TERM "$pid" 2>/dev/null
	for ((i = 0; i < 20; i++)); do
		kill -0 "$pid" 2>/dev/null || { wait "$pid" 2>/dev/null; return 0; }
		sleep 0.5
	done
	kill -KILL "$pid" 2>/dev/null
	wait "$pid" 2>/dev/null
}

# CPU load on every core in its own process group (stress-ng if installed,
# otherwise busy shell loops), killed with the group.
start_load() {   # start_load SECONDS (safety timeout)
	local n
	n=$(nproc)
	if command -v stress-ng >/dev/null; then
		setsid stress-ng --cpu "$n" --timeout "${1}s" --quiet > /dev/null 2>&1 < /dev/null &
	else
		setsid timeout "$1" bash -c 'for ((i = 0; i < $1; i++)); do while :; do :; done & done; wait' \
			_ "$n" > /dev/null 2>&1 < /dev/null &
	fi
	LOAD_PID=$!
	log "CPU load on $n cores (pid $LOAD_PID)"
}

stop_load() {
	[ -n "$LOAD_PID" ] || return 0
	kill -TERM -- "-$LOAD_PID" 2>/dev/null
	wait "$LOAD_PID" 2>/dev/null
	LOAD_PID=
}

cleanup() {
	trap - EXIT INT TERM
	stop_pid "$XOD_PID"
	stop_load
	CUR_ID=
	set_fan "$FAN_IDLE" "cleanup"
	# the results belong to the user who ran sudo (MATLAB writes next to them)
	[ -n "${SUDO_USER:-}" ] && [ -d "$OUT" ] && chown -R "$SUDO_USER": "$OUT"
}

stop_requested() { [ -e "$OUT/STOP" ]; }

# xod has no status socket: its state and temperature are the last CSV line
CUR_CSV=
csv_last() { [ -s "$CUR_CSV" ] && tail -n 1 "$CUR_CSV"; }
xod_state() { csv_last | awk -F, 'NR == 1 && $1 != "time_unix_s" { print $2 }'; }
xod_forced() { csv_last | awk -F, 'NR == 1 && $1 != "time_unix_s" { print $3 }'; }
xod_temp() { csv_last | awk -F, 'NR == 1 && $1 != "time_unix_s" { print $9 }'; }

# watch_xod SECONDS: wait, but return 1 at once if xod dies
watch_xod() {
	local end=$(($(now) + $1)) left
	while :; do
		kill -0 "$XOD_PID" 2>/dev/null || return 1
		left=$((end - $(now)))
		((left <= 0)) && return 0
		sleep $((left < 5 ? left : 5))
	done
}

# ---------------------------------------------------------------------------
# fan controller
fan_open() {
	[ -e "$FAN_DEV" ] || die "fan controller $FAN_DEV not found (FAN_DEV=...; ls -l /dev/serial/by-id/)"
	stty -F "$FAN_DEV" 115200 raw -echo -hupcl || die "cannot configure $FAN_DEV"
	exec 5<> "$FAN_DEV" || die "cannot open $FAN_DEV"
	FAN_OPEN=1
	sleep 2                       # opening the port may reset the board
	printf 'on\n' >&5
	sleep 1
	timeout 1 cat <&5 > "$OUT/fan_hello.txt" 2>/dev/null   # whatever it answered
}

set_fan() {   # set_fan PWM [NOTE]: set the fan and log it
	[ "$FAN_OPEN" = 1 ] || return 0
	if printf 'fan -p %d\n' "$1" >&5; then
		echo "$(date +%s.%3N),${CUR_ID},$1,${2:-}" >> "$OUT/fan_log.csv"
	else
		log "WARNING: fan command 'fan -p $1' failed"
	fi
}

# run_profile SWITCH_UNIX: the fan events of the case during the holdover;
# returns 1 if xod dies
run_profile() {
	local sw0=$1 ev t p evs=()
	IFS=';' read -r -a evs <<< "$K_FAN_EVENTS"
	for ev in "${evs[@]}"; do
		t=${ev%%:*}
		p=${ev#*:}
		((t < K_HOLD)) || continue        # after the end of the holdover
		watch_xod $((sw0 + t - $(now))) || return 1
		set_fan "$p" "holdover +${t} s"
	done
	watch_xod $((sw0 + K_HOLD + 2 - $(now)))
}

# settle MIN MAX: stay at least MIN s, then until the oscillator temperature
# changed less than SETTLE_DT in SETTLE_WIN s, at most MAX s.  Sets SETTLED_S
# and SETTLED_OK (1 = steady, 0 = MAX reached); returns 1 if xod dies.
settle() {
	local t0 el t k temps=()
	t0=$(now)
	SETTLED_OK=0
	while :; do
		watch_xod 10 || return 1
		t=$(xod_temp)
		temps+=("${t:-nan}")
		el=$(($(now) - t0))
		((el >= $2)) && break
		((el < $1)) && continue
		k=$((${#temps[@]} - 1 - SETTLE_WIN / 10))
		((k < 0)) && continue
		if awk -v a="${temps[k]}" -v b="${t:-nan}" -v d="$SETTLE_DT" \
			'BEGIN { exit !(a != "nan" && b != "nan" && a - b < d && b - a < d) }'; then
			SETTLED_OK=1
			break
		fi
	done
	SETTLED_S=$(($(now) - t0))
	return 0
}

# ---------------------------------------------------------------------------
# analysis of one run's CSV (columns found by their header names)
#
# holdover_stats CSV SWITCH_UNIX -> end,max_abs,rows,err_check,last_dt,temp_sw,slope,dtemp,dtmin,dtmax
#   end/max_abs/err_check: holdover time error (offset - offset at the switch)
#   at the end, its max |.|, at CHECK_S s; rows: forced HOLDOVER rows;
#   last_dt: time of the last offset after the switch; temp_sw: osc temp at
#   the switch; slope: osc temp slope over the last 300 s before the switch
#   [degC/h]; dtemp: osc temp change during the holdover; dtmin/dtmax: the
#   lowest / highest osc temp during the holdover minus temp_sw
holdover_stats() {
	awk -F, -v sw="$2" -v cp="$CHECK_S" '
	NR == 1 { for (i = 1; i <= NF; i++) h[$i] = i; next }
	{
		t = $h["time_unix_s"]; off = $h["offset_ns"]; temp = $h["temp_osc_c"]
		inho = ($h["state"] == "HOLDOVER" && $h["forced"] == 1)
		if (!ho && !inho) {
			if ($h["state"] == "LOCKED" && off != "") e0 = off
			if (temp != "") {
				tsw = temp
				if (t >= sw - 300) { x = t - sw; n++; sx += x; sy += temp; sxx += x * x; sxy += x * temp }
			}
		}
		if (inho) {
			ho = 1; rows++
			if (temp != "") {
				tend = temp
				if (tmin == "" || temp < tmin) tmin = temp
				if (tmax == "" || temp > tmax) tmax = temp
			}
			if (off != "" && e0 != "") {
				e = off - e0; a = e < 0 ? -e : e
				if (a > mx) mx = a
				last = e; got = 1; ldt = t - sw
				if (!gotc && t - sw >= cp - 0.5) { ec = e; gotc = 1 }
			}
		}
	}
	END {
		slope = ""
		if (n > 10 && n * sxx - sx * sx > 0) slope = sprintf("%.3f", 3600 * (n * sxy - sx * sy) / (n * sxx - sx * sx))
		printf "%s,%s,%d,%s,%s,%s,%s,%s,%s,%s\n", got ? sprintf("%.0f", last) : "", got ? sprintf("%.0f", mx) : "", rows,
			gotc ? sprintf("%.0f", ec) : "", got ? sprintf("%.1f", ldt) : "",
			tsw, slope, (tend != "" && tsw != "") ? sprintf("%.3f", tend - tsw) : "",
			(tmin != "" && tsw != "") ? sprintf("%.3f", tmin - tsw) : "",
			(tmax != "" && tsw != "") ? sprintf("%.3f", tmax - tsw) : ""
	}' "$1"
}

col_stats() {   # col_stats CSV COLUMN -> mean,p99,max of the non-empty values
	awk -F, -v c="$2" 'NR == 1 { for (i = 1; i <= NF; i++) if ($i == c) k = i; next }
		k && $k != "" { print $k }' "$1" | sort -g |
	awk '{ a[NR] = $1; s += $1 } END {
		if (NR == 0) { print ",,"; exit }
		i = int(0.99 * NR + 0.999999); if (i < 1) i = 1
		printf "%.1f,%.1f,%.1f\n", s / NR, a[i], a[NR] }'
}

# col_stats_s CSV COLUMN -> mean,p99,max over the rows that got a PTP sample
#   (latency_us belongs to the last sample, so rows without one repeat it)
col_stats_s() {
	awk -F, -v c="$2" 'NR == 1 { for (i = 1; i <= NF; i++) { if ($i == c) k = i; if ($i == "n_samples") ns = i }; next }
		k && ns && $k != "" && $ns > 0 { print $k }' "$1" | sort -g |
	awk '{ a[NR] = $1; s += $1 } END {
		if (NR == 0) { print ",,"; exit }
		i = int(0.99 * NR + 0.999999); if (i < 1) i = 1
		printf "%.1f,%.1f,%.1f\n", s / NR, a[i], a[NR] }'
}

# missed_ticks CSV -> number of 1 s rows missing (gaps in time_unix_s)
missed_ticks() {
	awk -F, 'NR == 1 { next } { if (p != "") { d = $1 - p; if (d > 1.5) m += int(d + 0.5) - 1 } p = $1 }
		END { print m + 0 }' "$1"
}

# proc_stats PID -> cpu_user_s,cpu_sys_s,uptime_s,cpu_percent,max_rss_kb of a running process
proc_stats() {
	local st hz up
	[ -r "/proc/$1/stat" ] || { echo ",,,,"; return; }
	st=$(sed 's/^.*) //' "/proc/$1/stat")      # fields after the command name
	hz=$(getconf CLK_TCK)
	up=$(awk '{ print $1 }' /proc/uptime)
	awk -v st="$st" -v hz="$hz" -v up="$up" -v rss="$(awk '/^VmHWM:/ { print $2 }' "/proc/$1/status")" 'BEGIN {
		n = split(st, f, " ")       # f[12] utime, f[13] stime, f[20] starttime (stat fields 14, 15, 22)
		u = f[12] / hz; s = f[13] / hz; el = up - f[20] / hz
		printf "%.2f,%.2f,%.0f,%.4f,%s\n", u, s, el, (el > 0 ? 100 * (u + s) / el : 0), rss }'
}

# csv_ops CSV -> samples,locked_rms_ns,locked_max_abs_ns,locked_n
#   (PTP samples received; offset RMS and max |.| over the LOCKED rows)
csv_ops() {
	awk -F, 'NR == 1 { for (i = 1; i <= NF; i++) h[$i] = i; next }
	{ sm += $h["n_samples"] }
	$h["state"] == "LOCKED" && $h["n_samples"] > 0 {
		o = $h["offset_ns"]; n++; ss += o * o; a = o < 0 ? -o : o; if (a > mx) mx = a }
	END { if (n) printf "%d,%.1f,%d,%d\n", sm, sqrt(ss / n), mx, n; else printf "%d,,,0\n", sm }' "$1" 2>/dev/null
}

# ---------------------------------------------------------------------------
# one attempt of one planned run; sets RUN_STATUS
run_item() {
	local id=$1 round=$2 name=$3 attempt=$4
	local tag start t0 lock_s="" sw="" status=ok csv="" ho pre end stf cpu lat late sw0 m pst mt
	load_case "$name"
	tag="${id}_a${attempt}"
	CUR_ID=$tag
	SETTLED_S=
	SETTLED_OK=
	pre="$OUT/status/$tag.pre.txt"
	end="$OUT/status/$tag.end.txt"
	start=$(now)

	if ! ensure_ptp4l; then
		status=no_ptp4l
	else
		set_fan "$K_FAN_START" "LOCKED level"
		m=0
		[ "$K_MODE" = compensate ] && m=1
		CUR_CSV="$OUT/csv/${tag}_$(date +%Y%m%d_%H%M%S).csv"
		log "$tag: fan $K_FAN_START %, start xod ($K_MODE, -m $m), holdover fan profile $K_FAN_EVENTS"
		"$XOD" -o "$CUR_CSV" -m "$m" "${XOD_EXTRA[@]}" > "$OUT/logs/$tag.log" 2>&1 &
		XOD_PID=$!

		t0=$SECONDS
		while [ "$(xod_state)" != LOCKED ]; do
			if ! kill -0 "$XOD_PID" 2>/dev/null; then status=xod_died; break; fi
			if ((SECONDS - t0 > 30)) && [ ! -s "$CUR_CSV" ]; then
				status=no_csv_from_xod   # xod ignored -o: old binary?
				break
			fi
			if ((SECONDS - t0 > LOCK_TIMEOUT)); then status=no_lock; break; fi
			sleep 1
		done
	fi

	if [ "$status" = ok ]; then
		lock_s=$((SECONDS - t0))
		log "$tag: LOCKED after ${lock_s} s, waiting for a steady temperature (${SETTLE_MIN}..${K_LOCKED} s)"
		if settle "$SETTLE_MIN" "$K_LOCKED"; then
			log "$tag: $([ "$SETTLED_OK" = 1 ] && echo steady || echo 'NOT steady') after ${SETTLED_S} s, holdover $K_HOLD s"
		else
			status=xod_died
		fi
	fi
	if [ "$status" = ok ]; then
		csv_last > "$pre"
		if [ "$K_HOLD" -gt 0 ]; then
			if [ "$(xod_state)" != LOCKED ]; then
				status=not_locked_at_switch
			elif [ -z "$(xod_temp)" ]; then
				status=no_temperature
			else
				sw=$(date +%s.%3N)
				sw0=$(now)
				kill -USR1 "$XOD_PID" 2>/dev/null
				sleep 2.5          # two CSV rows later the switch must show
				if [ "$(xod_state)" = HOLDOVER ] && [ "$(xod_forced)" = 1 ]; then
					run_profile "$sw0" || status=xod_died
				else
					status=switch_failed   # refused: see the xod log
				fi
			fi
		fi
	fi
	[ -n "$XOD_PID" ] && kill -0 "$XOD_PID" 2>/dev/null && csv_last > "$end"
	pst=",,,,"
	[ -n "$XOD_PID" ] && pst=$(proc_stats "$XOD_PID")   # CPU and memory, just before the stop
	stop_pid "$XOD_PID"
	XOD_PID=
	stop_load

	csv=
	[ -s "$CUR_CSV" ] && csv=$CUR_CSV
	ho=",,0,,,,,,,"
	if [ -n "$csv" ] && [ -n "$sw" ]; then
		ho=$(holdover_stats "$csv" "$sw")
		if [ "$status" = ok ]; then
			IFS=, read -r e_end _mx rows _ec last_dt _rest <<< "$ho"
			if [ -z "$e_end" ]; then
				status=no_offset_in_holdover
			elif ((rows < K_HOLD * 9 / 10)) || [ "${last_dt%.*}" -lt $((K_HOLD - 15)) ]; then
				status=holdover_incomplete
			fi
		fi
	fi
	[ -z "$csv" ] && [ "$status" = ok ] && status=no_csv

	IFS=, read -r e_end mx rows ec last_dt tsw slope dtemp dtmin dtmax <<< "$ho"
	echo "$round,$name,$start,$lock_s,$sw,$(now),$status,$e_end,$mx,$rows,${csv:+csv/$(basename "$csv")},$id,$K_BLOCK,$attempt,${SETTLED_S:-},$K_HOLD,$ec,$tsw,$slope,$dtemp,$K_FAN_START,$K_FAN_EVENTS,${SETTLED_OK:-},$dtmin,$dtmax" >> "$OUT/runs.csv"

	# operating figures: from the CSV (samples, latency, timer, LOCKED offset)
	# and from /proc just before the stop (CPU time, peak memory)
	stf=",,,0"
	lat=",,"
	late=",,"
	mt=""
	if [ -n "$csv" ]; then
		stf=$(csv_ops "$csv")
		lat=$(col_stats_s "$csv" latency_us)
		late=$(col_stats "$csv" tick_late_us)
		mt=$(missed_ticks "$csv")
	fi
	IFS=, read -r f_sm f_lrms f_lmax f_ln <<< "$stf"
	echo "$id,$attempt,$name,$K_BLOCK,$status,$lock_s,$f_sm,$lat,$late,$mt,$pst,$f_lrms,$f_lmax,$f_ln,,,," >> "$OUT/ops.csv"

	if [ -n "$sw" ]; then
		log "$tag: $status, holdover error at the end ${e_end:-?} ns, max |e| ${mx:-?} ns, osc temp ${dtmin:-?}..${dtmax:-?} degC"
	else
		log "$tag: $status"
	fi
	RUN_STATUS=$status
	CUR_CSV=
	sleep "$SETTLE_S"   # let the serial port and sockets settle
}

# ---------------------------------------------------------------------------
# statistics
# stdin: one value per line -> "n mean sd rms median|v| p90|v| max|v|"
stats_abs() {
	awk '{ v = $1 + 0; print (v < 0 ? -v : v), v }' | sort -g |
	awk '{ n++; a[n] = $1; s += $2; ss += $2 * $2 } END {
		if (!n) { print 0; exit }
		m = s / n; var = n > 1 ? (ss - n * m * m) / (n - 1) : 0; if (var < 0) var = 0
		printf "%d %.2f %.2f %.2f %.2f %.2f %.2f\n", n, m, sqrt(var), sqrt(ss / n),
			a[int((n + 1) / 2)], a[int(0.9 * n + 0.999999)], a[n] }'
}

# stdin: values -> "n median mean max"
stats_plain() {
	sort -g | awk '{ n++; a[n] = $1; s += $1 } END {
		if (!n) { print 0; exit }
		printf "%d %.1f %.1f %.1f\n", n, a[int((n + 1) / 2)], s / n, a[n] }'
}

col_of() {   # col_of FILE CASE COLUMN: values of the ok rows of a case
	awk -F, -v c="$2" -v f="$3" 'NR == 1 { for (i = 1; i <= NF; i++) h[$i] = i; next }
		$h["case"] == c && $h["status"] == "ok" && $h[f] != "" { print $h[f] }' "$1"
}

summary() {
	local b c f st
	{
		echo "Fan campaign (rewritten xod) $(date '+%F %T'), output $OUT"
		for b in F; do
			load_case "$(cases_of $b | head -n 1)" || continue
			echo
			echo "Block $b: steady LOCKED + $K_HOLD s holdover with a fan profile.  Holdover time error [us]:"
			printf '  %-20s %-10s %4s %8s %8s %8s %8s %8s %8s\n' case at n mean sigma RMS 'med|e|' 'p90|e|' 'max|e|'
			for c in $(cases_of $b); do
				for f in end_error_ns err_500s_ns; do
					[ $f = err_500s_ns ] && ((CHECK_S >= K_HOLD)) && continue
					st=$(col_of "$OUT/runs.csv" "$c" "$f" | awk '{ print $1 / 1000 }' | stats_abs)
					[ "${st%% *}" = 0 ] && continue
					# shellcheck disable=SC2086
					printf '  %-20s %-10s %4d %8.2f %8.2f %8.2f %8.2f %8.2f %8.2f\n' "$c" \
						"$([ $f = end_error_ns ] && echo "${K_HOLD} s" || echo "${CHECK_S} s")" $st
				done
			done
		done
		echo
		echo "Operating parameters per case (ok runs; latency = wake-up on a PTP sample -> PHC adjusted,"
		echo "tick late = 1 Hz timer wake-up delay; p99 is per run, the median of the runs is shown):"
		printf '  %-20s %4s %8s %8s %9s %9s %9s %9s %9s %7s %8s %9s %10s\n' case n 'lock med' 'lock max' \
			'lat mean' 'lat p99' 'lat max' 'late p99' 'late max' 'missed' 'cpu %' 'rss kB' 'lockRMS ns'
		for b in F; do
			for c in $(cases_of $b); do
				local n lm lx am ap ax tp tx mi cp rs lr
				read -r n lm _ lx <<< "$(col_of "$OUT/ops.csv" "$c" lock_time_s | stats_plain)"
				[ "${n:-0}" = 0 ] && continue
				read -r _ _ am _ <<< "$(col_of "$OUT/ops.csv" "$c" latency_mean_us | stats_plain)"
				read -r _ ap _ _ <<< "$(col_of "$OUT/ops.csv" "$c" latency_p99_us | stats_plain)"
				read -r _ _ _ ax <<< "$(col_of "$OUT/ops.csv" "$c" latency_max_us | stats_plain)"
				read -r _ tp _ _ <<< "$(col_of "$OUT/ops.csv" "$c" tick_late_p99_us | stats_plain)"
				read -r _ _ _ tx <<< "$(col_of "$OUT/ops.csv" "$c" tick_late_max_us | stats_plain)"
				mi=$(col_of "$OUT/ops.csv" "$c" missed_ticks | awk '{ s += $1 } END { print s + 0 }')
				read -r _ _ cp _ <<< "$(col_of "$OUT/ops.csv" "$c" cpu_percent | awk '{ print $1 * 1000 }' | stats_plain)"
				read -r _ _ _ rs <<< "$(col_of "$OUT/ops.csv" "$c" max_rss_kb | stats_plain)"
				read -r _ lr _ _ <<< "$(col_of "$OUT/ops.csv" "$c" locked_rms_ns | stats_plain)"
				printf '  %-20s %4s %8s %8s %9s %9s %9s %9s %9s %7s %8s %9s %10s\n' "$c" "$n" "$lm" "$lx" \
					"${am:--}" "${ap:--}" "${ax:--}" "${tp:--}" "${tx:--}" "$mi" \
					"$(awk -v v="${cp:-}" 'BEGIN { if (v != "") printf "%.3f", v / 1000; else print "-" }')" \
					"${rs:--}" "${lr:--}"
			done
		done
		echo
		echo "Attempts by status:"
		awk -F, 'NR > 1 { n[$7]++ } END { for (s in n) printf "  %-24s %d\n", s, n[s] }' "$OUT/runs.csv"
	} > "$OUT/summary.txt"
}

progress() {   # progress INDEX: write progress.txt
	local i=$1 rest=0 k n_ok
	for ((k = i; k < ${#PLAN[@]}; k++)); do
		read -r _ _ n <<< "${PLAN[k]}"
		rest=$((rest + $(est_of "$n")))
	done
	n_ok=$(awk -F, 'NR > 1 && $7 == "ok"' "$OUT/runs.csv" | wc -l)
	{
		echo "updated:       $(date '+%F %T')"
		echo "plan:          ${#PLAN[@]} runs, finished ok: $n_ok, attempts: $(($(wc -l < "$OUT/runs.csv") - 1)), skipped (deadline): $SKIPPED"
		echo "next:          ${PLAN[i]:-none}"
		echo "rest of plan:  about $((rest / 3600)) h $((rest % 3600 / 60)) min (would end $(date -d "@$(($(now) + rest))" '+%a %F %H:%M'))"
		echo "deadline:      $(date -d "@$DEADLINE_S" '+%a %F %H:%M %Z')  (no run is started that would end later)"
		echo "stop cleanly:  touch $OUT/STOP"
	} > "$OUT/progress.txt"
}

# ---------------------------------------------------------------------------
# checks
[ "$(id -u)" -eq 0 ] || die "run as root: sudo $0"
[ -x "$XOD" ] || die "$XOD missing: build it first (gcc ... -o build/xod)"
# an xod that knows -o/-m rejects an unknown option at once with exit code 2
timeout 5 "$XOD" -Z > /dev/null 2>&1
[ $? -eq 2 ] || die "$XOD does not take the -o/-m options: rebuild it from the current src/xod.c"
[ -r src/config.h ] || die "src/config.h not found: run the script from the xod repository"
MODEL=$(awk '$2 == "XOD_MODEL_PATH" { gsub(/"/, "", $3); print $3 }' src/config.h)
[ -r "$MODEL" ] || die "model file '$MODEL' (XOD_MODEL_PATH of src/config.h) not found"
[ "$(readlink -f "$FAN_DEV")" != "$(readlink -f "$SENSOR_DEV")" ] ||
	die "FAN_DEV and the thermometer ($SENSOR_DEV) are the same port: the ttyUSB numbers swapped, fix XOD_SENSOR_DEV"
DEADLINE_S=$(date -d "$DEADLINE" +%s 2>/dev/null) || die "bad DEADLINE '$DEADLINE'"
(($(now) < DEADLINE_S)) || die "DEADLINE $DEADLINE is in the past"
if systemctl is-active --quiet xod 2>/dev/null; then
	die "the xod service is running: sudo systemctl stop xod"
fi
for p in $(pgrep -x xod); do
	die "an xod process is already running (pid $p): $(tr '\0' ' ' < "/proc/$p/cmdline")"
done
mkdir -p "$OUT"/{csv,logs,status,config} || die "cannot create $OUT"
OUT=$(cd "$OUT" && pwd)
rm -f "$OUT/STOP"
[ "$(df -Pk "$OUT" | awk 'NR == 2 { print $4 }')" -gt 500000 ] || die "less than 500 MB free in $OUT"

pid=$(ptp4l_pid)
[ -n "$pid" ] || die "no ptp4l owns $UDS: start your ptp4l (clock_servo nullf) first"
PTP4L_PID=$pid
inspect_ptp4l "$pid"
[ "$PTP4L_SERVO" = nullf ] ||
	die "ptp4l (pid $pid) uses the '$PTP4L_SERVO' servo; it must be nullf or it fights XOD for the clock"

trap cleanup EXIT
trap 'log "interrupted - run the same command again to resume"; exit 130' INT TERM

[ -s "$OUT/fan_log.csv" ] || echo "time_unix_s,run,pwm,note" > "$OUT/fan_log.csv"
fan_open
set_fan "$FAN_IDLE" "start"

# ---------------------------------------------------------------------------
# environment snapshot (appended on every start)
{
	echo "=== start $(date '+%F %T %Z') ==="
	echo "deadline: $DEADLINE -> $(date -d "@$DEADLINE_S" '+%F %T %Z')"
	echo "command: $0 $*"
	echo "settings: ROUNDS=$ROUNDS HOLD_S=$HOLD_S PWM_MID=$PWM_MID PWM_BIG=$PWM_BIG BIG=$BIG" \
		"FAN_IDLE=$FAN_IDLE SETTLE_MIN=$SETTLE_MIN SETTLE_MAX=$SETTLE_MAX SETTLE_WIN=$SETTLE_WIN" \
		"SETTLE_DT=$SETTLE_DT IFACE=$IFACE SENSOR_DEV=$SENSOR_DEV XOD_ARGS=${XOD_ARGS:-}"
	echo "fan: $FAN_DEV -> $(readlink -f "$FAN_DEV"); answer to 'on': $(tr -d '\r' < "$OUT/fan_hello.txt" | tr '\n' ' ')"
	echo "host: $(hostname)  $(uname -srvm)"
	echo "cpu: $(nproc) x $(awk -F': ' '/model name/ { print $2; exit }' /proc/cpuinfo)"
	echo "load: $(cat /proc/loadavg)"
	echo "git: $(git rev-parse --short HEAD 2>/dev/null) ($(git status --porcelain 2>/dev/null | wc -l) changed files)"
	echo "xod: $XOD, $(stat -c '%y' "$XOD"), sha256 $(sha256sum "$XOD" | cut -c1-16)"
	echo "ptp4l: pid $PTP4L_PID, servo $PTP4L_SERVO, cwd $PT_CWD"
	echo "ptp4l cmdline: ${PT_CMD[*]}"
	echo "ptp4l version: $(cd "$PT_CWD" && "${PT_CMD[0]}" -v 2>&1 | head -n 1)"
	echo "other clock tools: $(pgrep -a 'phc2sys|ts2phc|timemaster|chronyd|ntpd' | tr '\n' ';')"
	echo "serial: $(ls -l /dev/serial/by-id/ 2>/dev/null | awk 'NR > 1 { print $9, $11 }' | tr '\n' ';')"
	echo "hwmon: $(for h in /sys/class/hwmon/hwmon*; do printf '%s=%s ' "${h##*/}" "$(cat "$h/name")"; done)"
	command -v ethtool > /dev/null && ethtool -T "$IFACE" 2>&1 | head -n 4
	echo
} >> "$OUT/env.txt" 2>&1
cp src/config.h "$OUT/config/"
cp "$MODEL" "$OUT/config/"

[ -s "$OUT/runs.csv" ] ||
	echo "run,case,start_unix,lock_s,switch_unix,end_unix,status,end_error_ns,max_abs_error_ns,holdover_rows,csv,id,block,attempt,locked_s,hold_s,err_500s_ns,temp_osc_switch_c,temp_slope_pre_c_per_h,temp_delta_hold_c,fan_start_pwm,fan_profile,settled,temp_min_hold_c,temp_max_hold_c" > "$OUT/runs.csv"
[ -s "$OUT/ops.csv" ] ||
	echo "id,attempt,case,block,status,lock_time_s,samples,latency_mean_us,latency_p99_us,latency_max_us,tick_late_mean_us,tick_late_p99_us,tick_late_max_us,missed_ticks,cpu_user_s,cpu_sys_s,uptime_s,cpu_percent,max_rss_kb,locked_rms_ns,locked_max_abs_ns,locked_n,phc_errors,sensor_bad,ptp_bad,ptp_err" > "$OUT/ops.csv"

# ---------------------------------------------------------------------------
# plan: id round case, one line per run, kept across restarts
if [ ! -s "$OUT/plan.txt" ]; then
	{
		for ((r = 1; r <= ROUNDS; r++)); do
			for c in $(cases_of F | shuf); do printf 'F_r%02d_%s %d %s\n' "$r" "$c" "$r" "$c"; done
		done
	} > "$OUT/plan.txt"
else
	log "resuming: plan.txt kept (ROUNDS and BIG of this start are ignored)"
fi
mapfile -t PLAN < "$OUT/plan.txt"
for item in "${PLAN[@]}"; do
	read -r _ _ n <<< "$item"
	load_case "$n" || die "plan.txt: unknown case '$n'"
done

SKIPPED=0
total=0
for item in "${PLAN[@]}"; do read -r _ _ n <<< "$item"; total=$((total + $(est_of "$n"))); done
log "output: $OUT"
log "ptp4l pid $PTP4L_PID (servo $PTP4L_SERVO): ${PT_CMD[*]}"
log "plan: ${#PLAN[@]} runs, about $((total / 3600)) h $((total % 3600 / 60)) min in all;" \
	"deadline $(date -d "@$DEADLINE_S" '+%a %F %H:%M %Z')"

# ---------------------------------------------------------------------------
# main loop
fails_in_row=0
for ((i = 0; i < ${#PLAN[@]}; i++)); do
	read -r id round name <<< "${PLAN[i]}"
	progress "$i"
	if awk -F, -v id="$id" 'NR > 1 && $12 == id && $7 == "ok" { f = 1 } END { exit !f }' "$OUT/runs.csv"; then
		continue
	fi
	for ((try = 1; try <= MAX_TRY; try++)); do
		stop_requested && break 2
		if (($(now) + $(est_of "$name") > DEADLINE_S)); then
			log "$id: skipped, would not end before the deadline"
			SKIPPED=$((SKIPPED + 1))
			break
		fi
		attempt=$(($(awk -F, -v id="$id" 'NR > 1 && $12 == id' "$OUT/runs.csv" | wc -l) + 1))
		RUN_STATUS=
		run_item "$id" "$round" "$name" "$attempt"
		summary
		if [ "$RUN_STATUS" = ok ]; then
			fails_in_row=0
			break
		fi
		fails_in_row=$((fails_in_row + 1))
		((fails_in_row >= 6)) && log "ALERT: $fails_in_row failed attempts in a row - check ptp4l, the sensor, campaign.log"
		if ((try < MAX_TRY)) && ! stop_requested; then
			log "$id: retry in ${RETRY_PAUSE} s"
			sleep "$RETRY_PAUSE"
		fi
	done
done
progress "${#PLAN[@]}"
summary
if stop_requested; then log "stopped (STOP file)"; else log "campaign finished"; fi
cat "$OUT/summary.txt"