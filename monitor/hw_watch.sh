#!/bin/bash
# Live view of this machine, refreshed every 5 seconds in place and fitted to the terminal:
# the available RAM, the CPU speed, the Intel and NVIDIA graphics, and all temperatures and
# fans (from lm-sensors). Below 3000 MB of available RAM it plays a tone (speaker-test).
# hw_watch_pi.sh does the same on a Raspberry Pi.
#   hw_watch.sh     Ctrl+C to quit

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1
case "${1:-}" in -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;; esac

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

check_packages 'sensors:lm-sensors:temperatures and fans' \
	'speaker-test:alsa-utils:low-RAM alarm' \
	'lspci:pciutils:the name of the GPU'

# the screen is cleared only once; after that each refresh is written over the
# previous one, so it does not flash
# how many colors the terminal shows, for the temperatures (none when the output is not a
# terminal)
colours=0
[ -t 1 ] && colours=$(tput colors 2> /dev/null)
[[ "$colours" =~ ^[0-9]+$ ]] || colours=0
tput civis                                  # hide the cursor
trap 'tput cnorm; echo; exit' INT TERM      # and bring it back on Ctrl+C
# the most a core can do, in MHz (0 when the kernel does not say)
cpu_max=$(( $(cat /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq 2> /dev/null || echo 0) / 1000 ))

# the speed of the cores now, from the kernel (lscpu no longer shows it): their
# average and the fastest one, laid out like the GPU lines
cpu_speed() {
	local mhz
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
	free=$(free -m|awk '/^Mem:/{print $4}')
	total=$(free -m|awk '{print $2}' | awk 'END{print}')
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
	# in UTF-8, as in another locale sensors writes C instead of °C
	sensors_output=$(LC_ALL=C.UTF-8 sensors 2> /dev/null)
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
	echo "AVAILABLE RAM : $available MB"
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
	if [ -n "$intel_gpu" ] || [ -n "$gpu_status" ]; then
		separator
	fi
	echo "$cpu_temperature"
	separator
	echo "$cpu_fan"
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

	if [[ "$available" -lt 3000 ]]
	then
		# quietly: what it prints would push the view down
		speaker-test -t sine -f 20000 -l 1 > /dev/null 2>&1
	fi
	sleep 5
done
