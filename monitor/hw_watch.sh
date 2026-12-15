#!/bin/bash
# Live view of this machine, refreshed every 5 seconds in place and fitted to the terminal:
# the available RAM, the CPU speed, the Intel and NVIDIA graphics, and all temperatures and
# fans (from lm-sensors). Below 3000 MB of available RAM it plays a second of 1,000 Hz
# (speaker-test). On a Raspberry Pi, and on other boards whose device tree names them (such
# as the ASUS Tinker Board), it shows the lines of a Pi instead: the CPU and GPU (VideoCore)
# speed, the temperatures (also of other chips the kernel reads, such as the NVMe drive and
# the RP1 chip of a Pi 5; on a board that is not a Pi, with the limits the kernel keeps), the
# power supply (under-voltage, throttling) and the fan, from vcgencmd when it is there
# (Raspberry Pi OS) and otherwise from /sys; there it beeps below 10% of the RAM.
#   hw_watch.sh     Ctrl+C to quit

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1
case "${1:-}" in -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;; esac

# a Raspberry Pi, or another board whose device tree names its model (Raspberry Pi 5 Model B
# Rev 1.0, ASUS Tinker Board (S)): it gets the lines of a Pi, from vcgencmd and /sys, as
# lm-sensors finds little or nothing there
model=$([ -r /proc/device-tree/model ] && tr -d '\0' < /proc/device-tree/model)
board=""
[ -n "$model" ] && board=1

# the temperature or fan lines of sensors in three aligned columns: name, reading, limits
# (a reading's second line of limits joins its first). Each reading is named by its chip
# (CPU, NVMe, Wi-Fi, ACPI, ...), numbered when there are several of a kind, instead of the
# names sensors gives, which repeat (temp1, Composite). The cores of a CPU, which share the
# limits of its package line, are packed a few to a line as core:degrees, as many as the
# terminal is wide, so that a CPU with many cores does not push the screen off the terminal
sensors_table() {
	awk -v unit="$1" -v width="$2" -v colours="$3" '
		# the kind of a chip from its name in sensors (nvme-pci-0300 is NVMe), "" when not known
		function kind_of(chip,   type) {
			type = chip; sub(/-.*/, "", type); sub(/_[0-9]+$/, "", type)
			if (type ~ /^(coretemp|k10temp|zenpower)$/) return "CPU"
			if (type == "nvme") return "NVMe"
			if (type == "drivetemp") return "Disk"
			if (type == "acpitz") return "ACPI"
			if (type ~ /^(iwlwifi|ath1[01]k|mt7921|rtw89)/) return "Wi-Fi"
			if (type == "amdgpu") return "AMD GPU"
			if (type == "nouveau") return "NVIDIA GPU"
			if (type ~ /^pch_/) return "Chipset"
			if (type ~ /^(spd5118|jc42)$/) return "RAM"
			return ""
		}
		# the name of a reading: its chip for the main reading of the chip, the chip and the
		# reading for the others; on a chip of no known kind, the name sensors gives (temp1 with
		# the chip)
		function name_of(label) {
			if (!chip_known) return label ~ /^temp[0-9]+$/ ? chip_name " " label : label
			if (label ~ /^(temp1|Composite|Tctl|edge)$/ || label ~ /^Package id [0-9]+$/) return chip_name
			return chip_name " " label
		}
		# a temperature in color by how far it is below the high limit of its chip: blue when
		# cool, none in the middle, orange then red as it nears and passes the limit
		function paint(text, degrees, limit,   gap, code) {
			if (colours < 8 || degrees == "") return text
			gap = limit - degrees
			if (gap <= 0) code = colours >= 256 ? "1;38;5;196" : "1;31"
			else if (gap <= 10) code = colours >= 256 ? "38;5;202" : "31"
			else if (gap <= 20) code = colours >= 256 ? "38;5;214" : "33"
			else if (gap <= 30) return text
			else if (gap <= 40) code = colours >= 256 ? "38;5;81" : "96"
			else code = colours >= 256 ? "38;5;33" : "94"
			return "\033[" code "m" text "\033[0m"
		}
		# the high limit in the limits of a reading (high = +80.0°C), 80 when it has none
		function limit_of(extra,   found) {
			if (!match(extra, /high = [+-]?[0-9.]+/)) return 80
			found = substr(extra, RSTART, RLENGTH); sub(/high = /, "", found)
			return found + 0
		}
		# the number in a reading such as +48.9°C, "" when there is none
		function number_of(text) {
			gsub(/[^0-9.-]/, "", text)
			return text == "" ? "" : text + 0
		}
		# a line of the table: the reading in color, and the limits cut to the width of the
		# terminal (the grid of the cores, in color, is already made to fit)
		function row(label, value, extra, degrees, limit) {
			if (index(extra, "\033") == 0) extra = substr(extra, 1, width - 29)
			printf "%-15s %s   %s\n", label, paint(sprintf("%10s", value), degrees, limit), extra
		}
		function flush_reading() {
			if (label_held != "") row(label_held, value_held, extra_held, degrees_held, limit_of(extra_held))
			label_held = ""
		}
		function flush_cores(   i, cell, per_line, rows, line) {
			if (cores == 0) return
			# as many to a line as fit, then spread evenly over the lines, in columns
			cell = 0; for (i = 1; i <= cores; i++) if (length(core[i]) + 1 > cell) cell = length(core[i]) + 1
			per_line = int((width - 30) / cell); if (per_line < 1) per_line = 1
			rows = int((cores + per_line - 1) / per_line); per_line = int((cores + rows - 1) / rows)
			line = ""
			for (i = 1; i <= cores; i++) {
				line = line paint(core[i], heat[i], limit[i]) sprintf("%" (cell - length(core[i])) "s", "")
				if (i % per_line == 0 || i == cores) {
					row(i <= per_line ? "Cores (" cores ")" : "", i <= per_line ? low "-" high "°C" : "", line)
					line = ""
				}
			}
			cores = 0
		}
		# one line of sensors: a chip, a reading, or the second line of the limits of a reading
		function take(line,   label, rest, value, extra, degrees) {
			if (line ~ /^[^ \t:]+$/) { chip++; chip_name = names[chip]; chip_known = known[chip]; return }
			if (line !~ unit) return
			if (line ~ /^[ \t]/) {
				extra = line; gsub(/^[ \t(]+|[)]$/, "", extra); gsub(/  +/, " ", extra)
				extra_held = extra_held ", " extra
				return
			}
			label = line; sub(/:.*/, "", label)
			rest = line; sub(/^[^:]*:[ \t]*/, "", rest)
			value = rest; sub(/[ \t]*\(.*/, "", value); sub(/[ \t]+$/, "", value)
			extra = ""; if (match(rest, /\(.*\)/)) extra = substr(rest, RSTART + 1, RLENGTH - 2)
			gsub(/  +/, " ", extra)
			if (label ~ /^Core [0-9]+$/) {
				flush_reading()
				degrees = value; gsub(/[^0-9.-]/, "", degrees); degrees = int(degrees + 0.5)
				cores++; core[cores] = substr(label, 6) ":" degrees; heat[cores] = degrees; limit[cores] = limit_of(extra)
				if (cores == 1 || degrees < low) low = degrees
				if (cores == 1 || degrees > high) high = degrees
				return
			}
			flush_cores(); flush_reading()
			label_held = name_of(label); value_held = value; extra_held = extra
			degrees_held = unit == "°C" ? number_of(value) : ""
		}
		{ input[NR] = $0 }
		END {
			# the chips, each named by its kind, with a number when there are several of that kind
			for (i = 1; i <= NR; i++) {
				if (input[i] !~ /^[^ \t:]+$/) continue
				chips++; kind[chips] = kind_of(input[i]); total[kind[chips]]++
				own[chips] = input[i]; sub(/-.*/, "", own[chips])
			}
			for (i = 1; i <= chips; i++) {
				known[i] = kind[i] != ""
				if (!known[i]) names[i] = own[i]
				else if (total[kind[i]] > 1) names[i] = kind[i] " " (++numbered[kind[i]])
				else names[i] = kind[i]
			}
			for (i = 1; i <= NR; i++) take(input[i])
			flush_cores(); flush_reading()
		}'
}

# the Intel graphics (i915 driver): its folder in /sys, if there is one
intel_gpu=""
for card in /sys/class/drm/card[0-9]; do
	if [ "$(basename "$(readlink "$card/device/driver")")" = "i915" ]; then
		intel_gpu=$card
		break
	fi
done
intel_name=$(lspci 2> /dev/null | grep -iE "vga|display" | grep -i intel | sed 's/.*Intel Corporation //; s/ (rev.*//' | head -1)

# how busy the Intel graphics were since the last refresh: rc6 counts the
# milliseconds the chip spent idle, so busy = 100 - idle share of the time.
# It sets $busy (not printed, so the values of the last refresh are kept)
intel_busy() {
	local idle_now time_now
	busy=""
	idle_now=$(cat "$intel_gpu/gt/gt0/rc6_residency_ms" 2> /dev/null) || return
	time_now=$(date +%s%3N)
	if [ -n "$idle_before" ] && [ "$time_now" -gt "$time_before" ]; then
		busy=$(( 100 - (idle_now - idle_before) * 100 / (time_now - time_before) ))
		[ "$busy" -lt 0 ] && busy=0
	fi
	idle_before=$idle_now; time_before=$time_now
}

# on a board: vcgencmd, only if it is installed and allowed (the user must be in the video
# group), as on Raspberry Pi OS
vc=""
if [ -n "$board" ] && command -v vcgencmd > /dev/null && vcgencmd version > /dev/null 2>&1; then
	vc=vcgencmd
fi
cores=$(nproc)
# the limits of the chip of a Raspberry Pi, which its firmware keeps (other boards show those
# of the kernel: zone_limits)
pi_limits=""
[[ "$model" == "Raspberry Pi"* ]] && pi_limits="slows down at 80°C, hard limit 85°C"
# the power chip of a Pi 4 or 5, which vcgencmd measures as pmic. The firmware of older Pis
# answers any name with the temperature of the chip, which that line would only repeat
pmic_known=""
if [ -n "$vc" ]; then
	case "$($vc measure_temp no_such_sensor 2> /dev/null)" in
		temp=*) ;;
		*) pmic_known=1 ;;
	esac
fi

# one line in three aligned columns: name, reading, details
row() { printf "%-15s %10s   %s\n" "$1" "$2" "$3"; }

# a clock of vcgencmd in MHz: clock arm, clock core
clock() { $vc measure_clock "$1" 2> /dev/null | awk -F= '{printf "%d", $2 / 1000000}'; }

# what vcgencmd get_throttled means, in words; the first 4 bits are "now",
# the same 4 bits 16 places higher are "has happened since the Pi started"
power_status() {
	local value now=() before=()
	value=$($vc get_throttled 2> /dev/null | cut -d= -f2)
	[ -z "$value" ] && return
	value=$((value))
	(( value & 0x1 ))     && now+=("UNDER-VOLTAGE")
	(( value & 0x2 ))     && now+=("speed capped")
	(( value & 0x4 ))     && now+=("throttled")
	(( value & 0x8 ))     && now+=("temperature limit")
	(( value & 0x10000 )) && before+=("under-voltage")
	(( value & 0x20000 )) && before+=("speed capped")
	(( value & 0x40000 )) && before+=("throttled")
	(( value & 0x80000 )) && before+=("temperature limit")
	if [ ${#now[@]} -eq 0 ]; then
		row "Power" "OK" ""
	else
		row "Power" "PROBLEM" "now: $(IFS=,; echo "${now[*]}" | sed 's/,/, /g')"
	fi
	[ ${#before[@]} -gt 0 ] && row "" "" "since start: $(IFS=,; echo "${before[*]}" | sed 's/,/, /g')"
}

# the limits of a thermal zone of a board that is not a Pi, from its trip points: where the
# kernel slows the chip down (passive) and where it shuts it down (critical), such as "slows
# down at 70°C and 80°C, shuts down at 115°C". The steps of a fan (active) are left out
zone_limits() {
	local trip slow="" off=""
	for trip in "$1"/trip_point_*_type; do
		[ -r "$trip" ] || continue
		case "$(cat "$trip")" in
			passive)  slow+="$(cat "${trip%_type}_temp") " ;;
			critical) off+="$(cat "${trip%_type}_temp") " ;;
		esac
	done
	awk -v slow="$slow" -v off="$off" '
		# millidegrees as degrees, lowest first: 70°C and 80°C
		function degrees(list,   n, t, i, j, x, out) {
			n = split(list, t, " ")
			for (i = 2; i <= n; i++)
				for (j = i; j > 1 && t[j - 1] + 0 > t[j] + 0; j--) { x = t[j]; t[j] = t[j - 1]; t[j - 1] = x }
			for (i = 1; i <= n; i++) out = out (i == 1 ? "" : i == n ? " and " : ", ") sprintf("%g°C", t[i] / 1000)
			return out
		}
		BEGIN {
			text = slow != "" ? "slows down at " degrees(slow) : ""
			if (off != "") text = text (text != "" ? ", " : "") "shuts down at " degrees(off)
			print text
		}'
}

# the limits of a reading of hwmon, as sensors writes them (high = +85.8°C, crit = +92.8°C);
# a limit no chip has, such as 65261°C (the largest number an NVMe drive can give), is left out
hwmon_limits() {
	local base=${1%_input} kind name out=""
	for kind in max crit; do
		[ -r "${base}_$kind" ] || continue
		name=high; [ "$kind" = crit ] && name=crit
		out+=$(awk -v name="$name" -v sep="${out:+, }" \
			'$1 > 0 && $1 < 200000 { printf "%s%s = %+.1f°C", sep, name, $1 / 1000 }' "${base}_$kind")
	done
	echo "$out"
}

# the temperatures of the other chips of a board that the kernel reads (hwmon), such as the
# NVMe drive and the RP1 chip of a Pi 5. They are named as in the view of a PC: the main
# reading of a chip by the chip (NVMe), the others by the chip and their label (NVMe Sensor
# 1). A chip that is a thermal zone (cpu_thermal for cpu-thermal) is already shown
hwmon_temperatures() {
	local zones=" " zone hwmon name chip input label
	for zone in /sys/class/thermal/thermal_zone*; do
		[ -r "$zone/type" ] && zones+="$(tr '-' '_' < "$zone/type") "
	done
	for hwmon in /sys/class/hwmon/hwmon*; do
		name=$(cat "$hwmon/name" 2> /dev/null)
		[ -n "$name" ] || continue
		[[ "$zones" == *" $name "* ]] && continue
		case "$name" in
			nvme)    chip="NVMe" ;;
			rp1_adc) chip="RP1" ;;
			*)       chip=$name ;;
		esac
		for input in "$hwmon"/temp*_input; do
			[ -r "$input" ] || continue
			label=$(cat "${input%_input}_label" 2> /dev/null)
			[ -n "$label" ] || label=$(basename "$input" _input)
			if [[ "$label" =~ ^(temp1|Composite|Tctl|edge)$ ]]; then label=$chip; else label="$chip $label"; fi
			row "$label" "$(awk '{printf "%+.1f°C", $1 / 1000}' "$input")" "$(hwmon_limits "$input")"
		done
	done
}

# the temperatures of a board: those the kernel keeps for its chip (CPU and GPU are one chip
# on a Pi), with the limits of a Pi or, on another board, those of the kernel; those of its
# other chips (hwmon); and with vcgencmd the power chip, the core voltage and the power supply
board_temperatures() {
	local zone pmic limits
	for zone in /sys/class/thermal/thermal_zone*; do
		[ -r "$zone/temp" ] || continue
		if [ -n "$pi_limits" ]; then limits=$pi_limits; else limits=$(zone_limits "$zone"); fi
		row "$(cat "$zone/type")" "$(awk '{printf "+%.1f°C", $1 / 1000}' "$zone/temp")" "$limits"
	done
	hwmon_temperatures
	if [ -n "$vc" ]; then
		if [ -n "$pmic_known" ]; then
			pmic=$($vc measure_temp pmic 2> /dev/null | grep -o "[0-9.]*")
			[ -n "$pmic" ] && row "Power chip" "+${pmic}°C" ""
		fi
		row "Core voltage" "$($vc measure_volts core 2> /dev/null | cut -d= -f2)" ""
		power_status
	fi
}

# the fans of a board: the official Pi 5 fan, or any other one the kernel knows about
board_fans() {
	local fan fans=0
	for fan in /sys/class/hwmon/hwmon*/fan*_input; do
		[ -r "$fan" ] || continue
		row "$(cat "$(dirname "$fan")/name") $(basename "$fan" _input)" "$(cat "$fan") RPM" ""
		fans=$((fans + 1))
	done
	[ $fans -eq 0 ] && echo "no fan"
}

if [ -n "$board" ]; then
	check_packages 'speaker-test:alsa-utils:low-RAM alarm'
else
	check_packages 'sensors:lm-sensors:temperatures and fans' \
		'speaker-test:alsa-utils:low-RAM alarm' \
		'lspci:pciutils:the name of the GPU'
fi

# the screen is cleared only once; after that each refresh is written over the
# previous one, so it does not flash
# how many colors the terminal shows, for the temperatures (none when the output is not a
# terminal)
colours=0
[ -t 1 ] && colours=$(tput colors 2> /dev/null)
[[ "$colours" =~ ^[0-9]+$ ]] || colours=0
tput civis                                  # hide the cursor
trap 'tput cnorm; echo; exit 130' INT TERM  # and bring it back on Ctrl+C
# the most a core can do, in MHz (0 when the kernel does not say)
cpu_max=$(( $(cat /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq 2> /dev/null || echo 0) / 1000 ))
# the RAM, in MB, and how little of it may be available before the tone: 3000 MB, or on a
# board, which has 1 to 16 GB, a tenth of it
total=$(free -m | awk '/^Mem:/{print $2}')
ram_min=3000
[ -n "$board" ] && ram_min=$(( total / 10 ))

# the speed of the cores now, from the kernel (lscpu no longer shows it): their
# average and the fastest one, laid out like the GPU lines. On a board: the speed that
# vcgencmd measures, else that of the first core, with how many cores there are and the model
cpu_speed() {
	local mhz
	if [ -n "$board" ]; then
		if [ -n "$vc" ]; then
			mhz=$(clock arm)
		else
			mhz=$(( $(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq 2> /dev/null || echo 0) / 1000 ))
		fi
		row "CPU" "$mhz MHz" "max $cpu_max MHz, $cores cores${model:+, $model}"
		return
	fi
	mhz=$(awk -F': *' '/^cpu MHz/ { print int($2) }' /proc/cpuinfo)
	[ -z "$mhz" ] && mhz=$(cat /sys/devices/system/cpu/cpu*/cpufreq/scaling_cur_freq 2> /dev/null | awk '{ print int($1 / 1000) }')
	[ -z "$mhz" ] && return
	awk -v max="$cpu_max" '{ sum += $1; n++; if ($1 > top) top = $1 }
		END { printf "%-15s %10s   fastest core %d MHz%s\n", "CPU", int(sum / n) " MHz", top, (max > 0 ? ", max " max " MHz" : "") }' <<< "$mhz"
}

clear

while :
do
	#celsius1=$(cat /sys/class/thermal/thermal_zone0/temp | sed 's/.\{3\}$/.&/')
	#\\t TEMPERATURE : $celsius1 \\n
	available=$(free -m | awk '/^Mem:/{print $7}')
	cpu_speed=$(cpu_speed)
	# only on machines with an NVIDIA card (nvidia-smi installed and working):
	# one line per card, laid out like the Intel line, with its temperature
	gpu_status=""
	if command -v nvidia-smi > /dev/null &&
		nvidia=$(nvidia-smi --query-gpu=clocks.gr,utilization.gpu,temperature.gpu,clocks.max.gr,name \
			--format=csv,noheader,nounits 2> /dev/null); then
		gpu_status=$(awk -F', ' '{ sub(/^NVIDIA /, "", $5)
			printf "%-15s %10s   busy %s%%, %s°C, max %s MHz, %s\n", "NVIDIA GPU", $1 " MHz", $2, $3, $4, $5 }' <<< "$nvidia")
	fi
	# in UTF-8, as in another locale sensors writes C instead of °C (not on a board, whose
	# lines come from /sys)
	sensors_output=""
	[ -z "$board" ] && sensors_output=$(LC_ALL=C.UTF-8 sensors 2> /dev/null)
	# the size of the terminal, read here, where the input is still the terminal
	columns=$(tput cols 2> /dev/null)
	[[ "$columns" =~ ^[0-9]+$ ]] || columns=80
	rows=$(tput lines 2> /dev/null)
	[[ "$rows" =~ ^[0-9]+$ ]] && [ "$rows" -ge 3 ] || rows=24
	cpu_temperature=$(sensors_table '°C' "$columns" "$colours" <<< "$sensors_output")
	cpu_fan=$(sensors_table 'RPM' "$columns" <<< "$sensors_output")
	[ -n "$intel_gpu" ] && intel_busy

	# the whole screen is collected first and printed at once
	screen=$({
	separator
	echo "AVAILABLE RAM : $available MB of $total MB"
	separator
	echo "$cpu_speed"
	separator
	if [ -n "$intel_gpu" ]; then
		printf "%-15s %10s   %s\n" "Intel GPU" "$(cat "$intel_gpu/gt_act_freq_mhz") MHz" \
			"busy ${busy:-..}%, max $(cat "$intel_gpu/gt_max_freq_mhz") MHz, ${intel_name}"
	fi
	if [ -n "$gpu_status" ]; then
		echo "$gpu_status"
	fi
	if [ -n "$vc" ]; then
		gpu_mem=$($vc get_mem gpu 2> /dev/null | cut -d= -f2)
		row "GPU" "$(clock core) MHz" "VideoCore${gpu_mem:+, memory $gpu_mem}"
	fi
	if [ -n "$intel_gpu" ] || [ -n "$gpu_status" ] || [ -n "$vc" ]; then
		separator
	fi
	if [ -n "$board" ]; then
		board_temperatures
		separator
		board_fans
	else
		echo "$cpu_temperature"
		separator
		echo "$cpu_fan"
	fi
	separator
	})

	# back to the top, each line cleared to its end, then anything left below. Each line
	# is cut to the width of the terminal, and a screen taller than the terminal is cut,
	# with a note on its last line: printed whole, it would scroll its top out of view
	mapfile -t lines <<< "$screen"
	for i in "${!lines[@]}"; do [[ ${lines[i]} == *$'\e'* ]] || lines[i]=${lines[i]:0:columns}; done
	tput cup 0 0
	if [ ${#lines[@]} -lt "$rows" ]; then
		printf '%s\e[K\n' "${lines[@]}"
	else
		printf '%s\e[K\n' "${lines[@]:0:rows-2}"
		printf '%s... %d more lines: the terminal is too short for them%s\e[K' "$yellow" $(( ${#lines[@]} - rows + 2 )) "$reset"
	fi
	tput ed

	if [[ "$available" -lt "$ram_min" ]]
	then
		if [ -n "$board" ]; then
			# a board often has no speakers, so the terminal bell (also works over ssh),
			# and a tone in case there are
			printf '\a'
			timeout 1 speaker-test -t sine -f 1000 > /dev/null 2>&1
		else
			# a second of 1,000 Hz, as on a board and in hw_watch.ps1; quietly: what it
			# prints would push the view down
			timeout 1 speaker-test -t sine -f 1000 > /dev/null 2>&1
		fi
	fi
	sleep 5
done
