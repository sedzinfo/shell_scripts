#!/bin/bash
# The health of every drive of this machine, one row per drive: kind, size, the SMART result,
# temperature, hours on, wear (the share of the rated writes used, and the spare blocks
# left), reallocated, pending and uncorrectable sectors, media and interface errors, and the
# result of the last self-test. Problems are yellow or red, with a line that says what they
# mean. No serial numbers are shown. It only reports: the exit code is 1 when a drive fails,
# so that cron notices. Warning signs, and drives that could not be read, leave it 0 unless
# --strict is given.
#   hw_disks.sh                   every drive
#   hw_disks.sh sda nvme0n1       only these drives (the names lsblk shows)
#   hw_disks.sh --strict          warning signs and unread drives are an error too
# smartctl (smartmontools) reads the drives, and needs root: run it with sudo, or the script
# uses sudo itself when that asks no password. Without root it asks udisks, which gives
# the health, temperature, hours, wear and sector counts of NVMe and SATA drives without a
# password, but no USB drives and less of the self-test. A USB drive that smartctl does not
# know is tried again with -d sat. An SD card (or eMMC chip) has no SMART: it is listed as such.
# Red (a failing drive): SMART result FAILED; an NVMe critical warning; wear 90% or more;
# spare blocks at or below the drive's own limit; 100 or more reallocated sectors; any
# pending or uncorrectable sector; any NVMe media error; a failed last self-test;
# 60 C or more on a hard disk, 80 C or more on an SSD.
# Yellow (a warning sign): wear 80% or more; spare blocks below 80%; 1 to 99 reallocated
# sectors; any interface (CRC) error of a SATA drive; 50 C or more on a hard disk, 70 C or
# more on an SSD; a drive that could not be read.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

drives=(); strict=0
while [ $# -gt 0 ]; do
	case "$1" in
		-h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
		--strict)  strict=1 ;;
		-*)        echo "Unknown option: $1 (see --help)"; exit 1 ;;
		*)         name=${1#/dev/}; [[ " ${drives[*]} " == *" $name "* ]] || drives+=("$name") ;;
	esac
	shift
done

# whole drives, not their partitions; no CD/DVD drives, RAM disks (zram), empty card
# readers, or the boot areas of eMMC chips
if [ ${#drives[@]} -eq 0 ]; then
	mapfile -t drives < <(lsblk -dn -b -o NAME,TYPE,SIZE |
		awk '$2 == "disk" && $3 > 0 && $1 !~ /^(zram|ram|loop)|boot[0-9]$|rpmb$/ { print $1 }')
fi
for name in "${drives[@]}"; do
	if [ "$(lsblk -dn -o TYPE "/dev/$name" 2> /dev/null)" != disk ]; then
		echo "Not a drive: $name (the names are the ones lsblk shows, such as sda or nvme0n1)"; exit 1
	fi
done
[ ${#drives[@]} -eq 0 ] && { echo "No drives found"; exit 1; }

# the tools: smartctl (and jq to read its answer) is offered for installing; udisks is
# what is left to ask without root
check_packages 'smartctl:smartmontools:the SMART data of the drives' 'jq:jq:reading the SMART data'
command -v jq > /dev/null || exit 1

# who may run smartctl: root, or sudo when it asks no password (a password typed a moment
# ago, or none set); the way sudo is run is in runner
runner=(); smartctl_ok=0
if command -v smartctl > /dev/null; then
	if [ "$EUID" -eq 0 ]; then
		smartctl_ok=1
	elif command -v sudo > /dev/null && sudo -n true 2> /dev/null; then
		runner=(sudo -n); smartctl_ok=1
	fi
fi
# a drive that is asleep, failing or behind a bad USB bridge can make smartctl wait for a
# long time: every call to the drives gets a time limit, and an answer that does not come in
# time is read as no answer
within=(); command -v timeout > /dev/null && within=(timeout -k 5 60)
udisks_ok=0
if command -v udisksctl > /dev/null && command -v busctl > /dev/null; then udisks_ok=1; fi

# jq programs: the answer of smartctl --json, or of udisks, as one line of 15 tab-separated
# fields (a - for what is not there): whether SMART is there (yes, no, unread), the SMART
# result (true, false), temperature (C), hours on, rotating (yes, no), wear (% used), spare
# blocks (%), their limit (%), NVMe critical warning (bits), reallocated, pending and
# uncorrectable sectors, errors (NVMe media errors, or SATA interface errors), what those
# errors are (media, crc), and the last self-test (passed, failed, running, aborted, none).
# smartctl: the ids of the attributes are the standard ones; wear is read from the one of
# 231, 233, 202, 177 or 169 that is named for it, as 100 minus its value.
# shellcheck disable=SC2016 # the $ are those of jq
smartctl_jq='
def n: if . == null then "-" else tostring end;
def attr($id): [.ata_smart_attributes.table[]? | select(.id == $id)][0];
def count($id): attr($id) | if . == null then null else .raw.value % 4294967296 end;
def kind($passed; $text):
  if $passed == true then "passed"
  elif ($text | test("progress"; "i")) then "running"
  elif ($text | test("abort|interrupt|reset"; "i")) then "aborted"
  else "failed" end;
(.nvme_smart_health_information_log // null) as $v |
([231, 233, 202, 177, 169] as $ids | [$ids[] as $i | (.ata_smart_attributes.table[]? |
  select(.id == $i and (.name | test("wear|life|remain"; "i"))))] | .[0]) as $w |
([.ata_smart_attributes.table[]? | select((.id == 232 or .id == 170) and (.name | test("reserv|spare"; "i")))] | .[0]) as $s |
(.ata_smart_self_test_log.standard.table[0]? // null) as $a |
(.nvme_self_test_log.table[0]? // null) as $t |
[ (if has("smart_status") then "yes" elif (((.smartctl.exit_status // 0) / 2 | floor) % 2) == 1 then "unread" else "no" end),
  (.smart_status.passed | n),
  (.temperature.current | n),
  (.power_on_time.hours | n),
  (if ((.rotation_rate // 0) > 0) then "yes" else "no" end),
  (if $v then ($v.percentage_used | n)
   elif $w then ([0, ([100, (100 - $w.value)] | min)] | max | n) else "-" end),
  (if $v then ($v.available_spare | n) elif $s then ($s.value | n) else "-" end),
  (if $v then ($v.available_spare_threshold | n) elif $s then ($s.thresh | n) else "-" end),
  (if $v then ($v.critical_warning | n) else "-" end),
  (if $v then "-" else (count(5) | n) end),
  (if $v then "-" else (count(197) | n) end),
  (if $v then "-" else (count(198) | n) end),
  (if $v then ($v.media_errors | n) else (count(199) | n) end),
  (if $v then "media" else "crc" end),
  (if $a then kind($a.status.passed; $a.status.string // "")
   elif $t then kind(($t.self_test_result.value == 0); $t.self_test_result.string // "")
   else "none" end)
] | join("\t")'

# udisks, an NVMe drive: the properties of its controller, then the attributes
# shellcheck disable=SC2016
udisks_nvme_jq='
def n: if . == null then "-" else tostring end;
$p.data[0] as $p | ($a.data[0] // {}) as $a |
(["spare", "temperature", "degraded", "readonly", "volatile_mem"] as $names |
  [$p.SmartCriticalWarning.data[]? | . as $w | ($names | index($w)) // 2 | pow(2; .)] | add // 0) as $crit |
[ (if $p.SmartUpdated.data > 0 then "yes" else "no" end),
  (if $crit == 0 then "true" else "false" end),
  (if $p.SmartTemperature.data > 0 then $p.SmartTemperature.data - 273 | n else "-" end),
  ($p.SmartPowerOnHours.data | n), "no",
  ($a.percent_used.data | n), ($a.avail_spare.data | n), ($a.spare_thresh.data | n), ($crit | n),
  "-", "-", "-", ($a.media_errors.data | n), "media",
  ({"success": "passed", "inprogress": "running", "aborted": "aborted", "": "none"}[$p.SmartSelftestStatus.data] // "failed")
] | join("\t")'

# udisks, a SATA drive: the properties of the drive, then its attributes
# [id, name, flags, value, worst, threshold, pretty value, unit, extra]
# shellcheck disable=SC2016
udisks_ata_jq='
def n: if . == null then "-" else tostring end;
$p.data[0] as $p | ($a.data[0] // []) as $at |
def pretty($id): [$at[] | select(.[0] == $id)][0] | if . == null then null else .[6] end;
([231, 233, 202, 177] as $ids | [$ids[] as $i | ($at[] | select(.[0] == $i and (.[1] | test("wear|life|remain"; "i"))))] | .[0]) as $w |
([$at[] | select((.[0] == 232 or .[0] == 170) and (.[1] | test("reserv|spare"; "i")))] | .[0]) as $s |
[ (if $p.SmartSupported.data and $p.SmartUpdated.data > 0 then "yes" else "no" end),
  (if $p.SmartFailing.data then "false" else "true" end),
  (if $p.SmartTemperature.data > 0 then (($p.SmartTemperature.data - 273.15) | round | n) else "-" end),
  (($p.SmartPowerOnSeconds.data / 3600) | floor | n), "no",
  (if $w then ([0, ([100, (100 - $w[3])] | min)] | max | n) else "-" end),
  (if $s then ($s[3] | n) else "-" end), (if $s then ($s[5] | n) else "-" end), "-",
  (pretty(5) | n), (pretty(197) | n), (pretty(198) | n), (pretty(199) | n), "crc",
  ({"success": "passed", "inprogress": "running", "aborted": "aborted", "": "none"}[$p.SmartSelftestStatus.data] // "failed")
] | join("\t")'

# kind of the drive, as speed_disk.sh finds it, with the lsblk columns it needs
describe() {
	local name=$1
	case "$name" in
		nvme*)   kind=NVMe ;;
		mmcblk*) kind="SD card" ;;
		*)
			if [ "$(lsblk -dn -o TRAN "/dev/$name" | tr -d ' ')" = usb ]; then
				kind=USB
			elif [ "$(lsblk -dn -o ROTA "/dev/$name" | tr -d ' ')" = 1 ]; then
				kind=HDD
			else
				kind=SSD
			fi ;;
	esac
	model=$(lsblk -dn -o MODEL "/dev/$name" | sed 's/ *$//')
	[ -z "$model" ] && model=$(cat "/sys/block/$name/device/name" 2> /dev/null)
	[ -z "$model" ] && model="-"
	size=$(LC_ALL=C lsblk -dn -b -o SIZE "/dev/$name" | tr -d ' ' |
		awk '{ b = $1; split("T G M K", u); split("1099511627776 1073741824 1048576 1024", f)
			for (i = 1; i <= 4; i++) if (b >= f[i]) { v = int(b / f[i] * 10 + 0.5) / 10; sub(/\.0$/, "", v); print v u[i]; exit } print b "B" }')
}

# smartctl for one drive, with sudo when that is how it is allowed
run_smartctl() {
	local name=$1
	shift
	"${within[@]}" "${runner[@]}" smartctl -a --json "$@" "/dev/$name" 2> /dev/null
}

# the fields of the drive from smartctl; a USB drive that gives no SMART is asked again as
# a SATA drive (-d sat), as most USB bridges need
smartctl_record() {
	local name=$1 record again
	record=$(run_smartctl "$name" | jq -r "$smartctl_jq" 2> /dev/null)
	if [ "$kind" = USB ] && [ "${record%%$'\t'*}" != yes ]; then
		again=$(run_smartctl "$name" -d sat | jq -r "$smartctl_jq" 2> /dev/null)
		[ "${again%%$'\t'*}" = yes ] && record=$again
	fi
	printf '%s' "$record"
}

# the fields of the drive from udisks, which answers without a password
udisks_record() {
	local name=$1 object interface method props attrs
	object=$("${within[@]}" udisksctl info -b "/dev/$name" 2> /dev/null | awk -F"'" '/^ *Drive:/ { print $2 }')
	[ -z "$object" ] || [ "$object" = / ] && return
	if [ "$kind" = NVMe ]; then
		interface=org.freedesktop.UDisks2.NVMe.Controller
	else
		interface=org.freedesktop.UDisks2.Drive.Ata
	fi
	props=$("${within[@]}" busctl --system --json=short call org.freedesktop.UDisks2 "$object" \
		org.freedesktop.DBus.Properties GetAll s "$interface" 2> /dev/null) || return
	attrs=$("${within[@]}" busctl --system --json=short call org.freedesktop.UDisks2 "$object" \
		"$interface" SmartGetAttributes 'a{sv}' 0 2> /dev/null) || attrs=null
	if [ "$kind" = NVMe ]; then method=$udisks_nvme_jq; else method=$udisks_ata_jq; fi
	jq -rn --argjson p "$props" --argjson a "${attrs:-null}" "$method" 2> /dev/null
}

# the cell of a table: the text padded to its width ($2 is l or r), then in the color of its
# level (0 none, 1 yellow, 2 red, 3 grey)
cell() {  # width align level text
	local padded color=""
	if [ "$2" = r ]; then printf -v padded '%*s' "$1" "$4"; else printf -v padded '%-*s' "$1" "$4"; fi
	case "$3" in 1) color=$yellow ;; 2) color=$red ;; 3) color=$grey ;; esac
	printf '%s%s%s' "$color" "$padded" "${color:+$reset}"
}

# a field that is a whole number
is_number() { [[ "$1" =~ ^[0-9]+$ ]]; }

# the problems found: level|drive|what it means. A drive's level is the worst of its problems
problems=()
problem() {  # level text
	problems+=("$1|$name|$2")
	[ "$1" -gt "$level" ] && level=$1
}

# the level of each cell of the row, and the problems, of one drive
judge() {
	level=0; l_smart=0; l_temp=0; l_used=0; l_spare=0; l_real=0; l_pend=0; l_unc=0; l_err=0; l_self=0
	if [ "$supported" = no ]; then
		l_smart=3; return
	elif [ "$supported" = unread ]; then
		l_smart=1; level=1
		[ $smartctl_ok -eq 1 ] && problem 1 "SMART could not be read: smartctl gave no usable answer."
		return
	fi
	if is_number "$crit" && [ "$crit" -gt 0 ]; then
		l_smart=2
		local words=() bit text
		for bit in "1:the spare blocks are below their limit" "2:the temperature is out of range" \
			"4:its reliability is degraded" "8:it went read-only" "16:its volatile memory backup failed"; do
			(( crit & ${bit%%:*} )) && words+=("${bit#*:}")
		done
		text=$(IFS=,; echo "${words[*]}")
		problem 2 "The drive gives a critical warning (${text//,/, }). Back up its data now."
	elif [ "$passed" = false ]; then
		l_smart=2
		problem 2 "SMART says the drive is failing. Back up its data now and replace it."
	elif [ "$passed" = warning ]; then
		l_smart=1
		problem 1 "The drive reports a health warning. Back up its data and watch it."
	fi
	if is_number "$temp"; then
		local warm=70 hot=80
		if [ "$rotating" = yes ] || [ "$kind" = HDD ]; then warm=50; hot=60; fi
		if [ "$temp" -ge "$hot" ]; then
			l_temp=2; problem 2 "It is at $temp C, too hot for a drive. Check the airflow and the fans."
		elif [ "$temp" -ge "$warm" ]; then
			l_temp=1; problem 1 "It is at $temp C, hotter than it should be. Check the airflow and the fans."
		fi
	fi
	if is_number "$used"; then
		if [ "$used" -ge 90 ]; then
			l_used=2; problem 2 "$used% of its rated writes are used. Replace it soon, and keep a backup."
		elif [ "$used" -ge 80 ]; then
			l_used=1; problem 1 "$used% of its rated writes are used. Plan to replace it."
		fi
	fi
	if is_number "$spare"; then
		if is_number "$limit" && [ "$spare" -le "$limit" ]; then
			l_spare=2; problem 2 "Only $spare% of its spare blocks are left (limit $limit%). It is wearing out: back it up and replace it."
		elif [ "$spare" -lt 80 ]; then
			l_spare=1; problem 1 "$spare% of its spare blocks are left. It is wearing out: plan to replace it."
		fi
	fi
	if is_number "$realloc" && [ "$realloc" -gt 0 ]; then
		if [ "$realloc" -ge 100 ]; then
			l_real=2; problem 2 "Sectors moved to spare ones: $realloc. The surface is failing: back it up and replace it."
		else
			l_real=1; problem 1 "Sectors moved to spare ones: $realloc. Watch it: when the number grows, replace the drive."
		fi
	fi
	if is_number "$pending" && [ "$pending" -gt 0 ]; then
		l_pend=2; problem 2 "Sectors waiting to be moved: $pending. Their data cannot be read now. Back it up and replace the drive."
	fi
	if is_number "$uncorrectable" && [ "$uncorrectable" -gt 0 ]; then
		l_unc=2; problem 2 "Sectors that cannot be read or corrected: $uncorrectable. Back it up and replace the drive."
	fi
	if is_number "$errors" && [ "$errors" -gt 0 ]; then
		if [ "$errkind" = media ]; then
			l_err=2; problem 2 "Media errors (data the flash could not keep): $errors. Back it up and replace the drive."
		else
			l_err=1; problem 1 "Interface errors: $errors, on the cable and not on the surface. Check the cable and the port."
		fi
	fi
	if [ "$selftest" = failed ]; then
		l_self=2; problem 2 "The last self-test failed. Back up its data and replace the drive."
	fi
}

# one value of a table, or a dash in grey when the drive has none
dash() { [ "$1" = - ] && echo 3 || echo "$2"; }

rows_one=(); rows_two=(); unavailable=()
healthy=0; warnings=0; failing=0; without=0; unread=0
for name in "${drives[@]}"; do
	describe "$name"
	record=""
	if [ "$kind" = "SD card" ]; then
		record="no"
	elif [ $smartctl_ok -eq 1 ]; then
		record=$(smartctl_record "$name")
	elif [ $udisks_ok -eq 1 ]; then
		record=$(udisks_record "$name")
	fi
	[ -z "$record" ] && record="unread"
	IFS=$'\t' read -r supported passed temp hours rotating used spare limit crit realloc pending \
		uncorrectable errors errkind selftest <<< "$record"
	: "${passed:=-}" "${temp:=-}" "${hours:=-}" "${rotating:=no}" "${used:=-}" "${spare:=-}" "${limit:=-}"
	: "${crit:=-}" "${realloc:=-}" "${pending:=-}" "${uncorrectable:=-}" "${errors:=-}" "${errkind:=crc}" "${selftest:=-}"
	judge

	if [ "$supported" = yes ]; then
		case "$passed" in true) smart=PASSED ;; false) smart=FAILED ;; warning) smart=WARNING ;; *) smart=-; l_smart=3 ;; esac
	elif [ "$supported" = unread ]; then
		smart=unread
	else
		smart="no SMART"
		case "$kind" in
			"SD card") unavailable+=("$name: an SD card has no SMART, so its health cannot be read.") ;;
			USB)       if [ $smartctl_ok -eq 1 ]; then
					unavailable+=("$name: this USB drive gives no SMART data, not even with -d sat.")
				else
					unavailable+=("$name: this USB drive gives no SMART data.")
				fi ;;
			*)         unavailable+=("$name: this drive gives no SMART data.") ;;
		esac
	fi
	[ "$supported" != yes ] && { temp=-; hours=-; selftest=-; }
	[ "$supported" = unread ] && unread=$((unread + 1))

	case "$supported/$level" in
		no/*) without=$((without + 1)) ;;
		*/0)  healthy=$((healthy + 1)) ;;
		*/1)  warnings=$((warnings + 1)) ;;
		*)    failing=$((failing + 1)) ;;
	esac

	rows_one+=("$(cell 9 l 0 "$name")  $(cell 7 l 0 "$kind")  $(cell 7 r 0 "$size")  $(cell 8 l "$l_smart" "$smart")  $(cell 6 r "$(dash "$temp" "$l_temp")" "$temp")  $(cell 6 r "$(dash "$hours" 0)" "$hours")  ${model:0:25}")
	rows_two+=("$(cell 9 l 0 "$name")  $(cell 6 r "$(dash "$used" "$l_used")" "$used")  $(cell 7 r "$(dash "$spare" "$l_spare")" "$spare")  $(cell 7 r "$(dash "$realloc" "$l_real")" "$realloc")  $(cell 7 r "$(dash "$pending" "$l_pend")" "$pending")  $(cell 7 r "$(dash "$uncorrectable" "$l_unc")" "$uncorrectable")  $(cell 6 r "$(dash "$errors" "$l_err")" "$errors")  $(cell 0 l "$(dash "$selftest" "$l_self")" "$selftest")")
done

banner "Drives"
printf '%s%-9s  %-7s  %7s  %-8s  %6s  %6s  %s%s\n' "$grey" drive kind size SMART "temp C" hours model "$reset"
printf '%s\n' "${rows_one[@]}"

banner "Wear and errors"
printf '%s%-9s  %6s  %7s  %7s  %7s  %7s  %6s  %s%s\n' "$grey" drive "used %" "spare %" realloc pending uncorr errors "last self-test" "$reset"
printf '%s\n' "${rows_two[@]}"

# the problems, the red ones first
if [ ${#problems[@]} -gt 0 ]; then
	banner "Problems"
	for line in "${problems[@]}"; do
		[ "${line%%|*}" = 2 ] || continue
		IFS='|' read -r _ name text <<< "$line"
		printf '%s%-9s  %s%s\n' "$red" "$name" "$text" "$reset"
	done
	for line in "${problems[@]}"; do
		[ "${line%%|*}" = 1 ] || continue
		IFS='|' read -r _ name text <<< "$line"
		printf '%s%-9s  %s%s\n' "$yellow" "$name" "$text" "$reset"
	done
fi

banner "Summary"
printf '  %s, %s healthy, %s with a warning, %s failing' "$(count ${#drives[@]} drive)" \
	"$(number "$healthy" ${#healthy} "$green")" "$(number "$warnings" ${#warnings} "$yellow")" "$(number "$failing" ${#failing} "$red")"
[ "$without" -gt 0 ] && printf ', %s without SMART' "$without"
echo
for line in "${unavailable[@]}"; do
	printf '  %s%s%s\n' "$grey" "$line" "$reset"
done
if [ $smartctl_ok -eq 1 ]; then
	printf '  %sRead with smartctl%s%s\n' "$grey" "$([ ${#runner[@]} -gt 0 ] && echo ' (sudo)')" "$reset"
elif [ $udisks_ok -eq 1 ]; then
	printf '  %sRead through udisks, without root: no USB drives and less of the self-tests%s\n' "$grey" "$reset"
else
	printf '  %sNothing to read the drives with without root%s\n' "$grey" "$reset"
fi
# one hint, when root would read what could not be read
if [ $smartctl_ok -eq 0 ] && [ $unread -gt 0 ]; then
	if command -v smartctl > /dev/null; then
		printf '  %sThe drives that show unread: sudo %s reads those too%s\n' "$grey" "$(basename "$0")" "$reset"
	else
		printf '  %sThe drives that show unread: install smartmontools and run sudo %s to read those%s\n' "$grey" "$(basename "$0")" "$reset"
	fi
fi

# red problems are an error; yellow ones only with --strict
[ "$failing" -eq 0 ] || exit 1
[ "$strict" -eq 0 ] || [ "$warnings" -eq 0 ] || exit 1
