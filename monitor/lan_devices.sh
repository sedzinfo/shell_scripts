#!/bin/bash
# The devices on the local network, found by arp-scan, which asks every address of the
# network who has it: a line for each IP and MAC address, sorted by IP, with the maker of
# the network card (from the MAC) and a name, from DNS or from Avahi (name.local). This
# machine is in the list too. With --watch it scans again and again and marks the devices
# that came after the first scan (new) and those that went (gone: missing from two scans
# in a row, since a reply can get lost), with a line for each under the table. Runs itself
# with sudo, as arp-scan needs root; when arp-scan is missing, it offers to install it.
#   lan_devices.sh                       one scan of the network of the default route
#   lan_devices.sh 192.168.2.0/24        this network instead (or several, or a range a-b)
#   lan_devices.sh --interface wlan0     the network of this adapter
#   lan_devices.sh --watch               a scan every 30 seconds; Ctrl+C to stop
#   lan_devices.sh --watch 60            a scan every 60 seconds
#   lan_devices.sh --watch --log FILE    also add the lines of what came and went to FILE
#   lan_devices.sh --file scan.txt       show what arp-scan wrote to a file (no scan, no sudo)

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

args=("$@")
iface=""
targets=()
watch=""
log=""
file=""
while [ $# -gt 0 ]; do
	case "$1" in
		--interface) iface=${2:-}; shift ;;
		--watch)     watch=30; [[ "${2:-}" =~ ^[0-9]+$ ]] && { watch=$2; shift; } ;;
		--log)       log=${2:-}; shift ;;
		--file)      file=${2:-}; shift ;;
		-h|--help)   sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
		-*)          echo "Unknown option: $1 (see --help)"; exit 1 ;;
		*)           targets+=("$1") ;;
	esac
	shift
done
if [ -n "$watch" ] && [ "$watch" -eq 0 ]; then
	echo "--watch takes a number of seconds, not: 0"; exit 1
fi
if [ -n "$log" ] && [ -z "$watch" ]; then
	echo "--log goes with --watch: one scan has nothing that came or went"; exit 1
fi
if [ -n "$file" ] && [ ! -r "$file" ]; then
	echo "Cannot read the file: $file"; exit 1
fi

if [ -z "$file" ]; then
	check_packages 'arp-scan:arp-scan:network scan' 'avahi-resolve:avahi-utils:names ending in .local'
	command -v arp-scan > /dev/null || exit 1
	# made here, before sudo, so that the log belongs to you and not to root
	if [ -n "$log" ]; then touch "$log" || exit 1; fi
	# arp-scan sends and reads network packets itself, which needs root
	if [ "$EUID" -ne 0 ]; then
		exec sudo "$BASH" "$0" "${args[@]}"
	fi
fi
has_avahi=0
command -v avahi-resolve > /dev/null && has_avahi=1

# the adapter of the default route, unless one was given; arp-scan would otherwise take the
# first adapter that is up, which can be one of Docker
self_ip=""
if [ -z "$file" ]; then
	[ -z "$iface" ] && iface=$(ip route show default | awk '{ for (i = 1; i < NF; i++)
		if ($i == "dev") { print $(i + 1); exit } }')
	[ -z "$iface" ] && { echo "No default route: say which adapter with --interface"; exit 1; }
	[ -e "/sys/class/net/$iface" ] || { echo "No such network adapter: $iface"; exit 1; }
	if [ ${#targets[@]} -eq 0 ]; then
		where=(--localnet)
		network=$(ip -o -4 addr show dev "$iface" | awk '{ print $4; exit }')
		where_text="$iface (${network:-no IPv4 address})"
		# arp-scan does not list the machine that scans, so it is added by hand
		self_ip=${network%/*}
		self_mac=$(cat "/sys/class/net/$iface/address")
		oui=$(tr -d : <<< "${self_mac:0:8}")
		self_maker=$(awk -F'\t' -v oui="${oui^^}" 'toupper($1) == oui { print $2; exit }' \
			/usr/share/arp-scan/ieee-oui.txt 2> /dev/null)
	else
		where=("${targets[@]}")
		where_text="${targets[*]} on $iface"
	fi
else
	where_text="the file $file"
fi

tmp=$(mktemp -d) || exit 1
mkdir "$tmp/names"
trap 'rm -rf "$tmp"' EXIT
trap 'tput cnorm 2> /dev/null; echo; exit 130' INT TERM
[ -n "$self_ip" ] && echo "$(hostname) (this machine)" > "$tmp/names/$self_ip"

# a time of the day, from seconds since 1970
clock() { printf '%(%T)T' "$1"; }

# one scan into $tmp/now: a line for each IP and MAC that answered, and the maker, separated
# by tabs; nothing else of what arp-scan prints. arp-scan adds (DUP: 2) when an IP answers
# from a second MAC; that is left out, as the table shows it by itself
scan() {
	if [ -n "$file" ]; then
		cat "$file" > "$tmp/raw" || return 1
	elif ! arp-scan --retry 3 -I "$iface" "${where[@]}" > "$tmp/raw" 2> "$tmp/errors"; then
		return 1
	fi
	awk -F'\t' '$1 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ && $2 ~ /^[0-9a-fA-F:]+$/ && length($2) == 17 {
		mac = tolower($2); sub(/ \(DUP: [0-9]+\)$/, "", $3)
		if (!seen[$1 FS mac]++) print $1 FS mac FS $3 }' "$tmp/raw" > "$tmp/now"
	if [ -n "$self_ip" ]; then
		printf '%s\t%s\t%s\n' "$self_ip" "$self_mac" "${self_maker:-(Unknown)}" >> "$tmp/now"
	fi
}

# what each IP and MAC (a key: IP, a tab, MAC) has been: its maker, the last scan it was in,
# how many scans in a row it has missed, new, back or gone (nothing: there from the start),
# and when that changed. What came or went in this scan waits in pending for its line
declare -A vendor=() last=() missed=() state=() changed=()
pending=()
events=()
scans=0

# brings the above up to date with the scan in $tmp/now, made at $now
update() {
	local ip mac maker key
	local -A here=()
	while IFS=$'\t' read -r ip mac maker; do
		key=$ip$'\t'$mac
		here[$key]=1
		vendor[$key]=$maker
		if [ -z "${last[$key]:-}" ] && [ "$scans" -gt 0 ]; then
			state[$key]=new; changed[$key]=$now; pending+=("new"$'\t'"$key")
		elif [ "${state[$key]:-}" = gone ]; then
			state[$key]=back; changed[$key]=$now; pending+=("back"$'\t'"$key")
		fi
		# a device that came can be another one than before at the same IP: its name again
		if [ "${changed[$key]:-}" = "$now" ] && [ "$ip" != "$self_ip" ]; then
			rm -f "$tmp/names/$ip"; unset "name_tries[$ip]"
		fi
		last[$key]=$now; missed[$key]=0
	done < "$tmp/now"
	for key in "${!last[@]}"; do
		if [ -n "${here[$key]:-}" ] || [ "${state[$key]:-}" = gone ]; then continue; fi
		missed[$key]=$(( missed[$key] + 1 ))
		if [ "${missed[$key]}" -ge 2 ]; then
			state[$key]=gone; changed[$key]=$now; pending+=("gone"$'\t'"$key")
		fi
	done
}

# the name of an IP, from DNS or else from Avahi, into a file of $tmp/names; each lookup
# gives up after a second or two, so that a device that does not answer holds nothing up.
# A DNS answer that is only the IP again, as some routers give, is no name
look_up() {
	local name
	name=$(timeout 1 getent hosts "$1" | awk '{ print $2; exit }')
	[ "$name" = "$1" ] && name=''
	if [ -z "$name" ] && [ "$has_avahi" -eq 1 ]; then
		name=$(timeout 2 avahi-resolve -a "$1" 2> /dev/null | awk '{ print $2; exit }')
	fi
	echo "$name" > "$tmp/names/$1"
}

# the names of the IPs of this scan not looked up yet, all at the same time. With --watch, a
# name still missing is asked for again at each of the next 5 scans, as an answer can get
# lost (mostly over Wi-Fi); then no more, until the device comes again. name_tries: how many
# times each IP has been asked
declare -A name_tries=()
look_up_new() {
	local ip
	local -A asked=()
	while IFS=$'\t' read -r ip _; do
		# once for an IP that answers from several MACs
		[ -n "${asked[$ip]:-}" ] && continue
		# asked already: again only for a missing name, with --watch, 5 times at most
		if [ -e "$tmp/names/$ip" ]; then
			if [ -z "$watch" ] || [ -n "$(name_of "$ip")" ] || [ "${name_tries[$ip]:-0}" -gt 5 ]; then
				continue
			fi
		fi
		asked[$ip]=1
		name_tries[$ip]=$(( ${name_tries[$ip]:-0} + 1 ))
		look_up "$ip" &
	done < "$tmp/now"
	wait
}

name_of() { cat "$tmp/names/$1" 2> /dev/null; }

# one line of what came or went: on the screen, in the log, and printed straight away
# when the output is not a terminal
event() {
	events+=("$(clock "$now") $1")
	[ -n "$log" ] && printf '%(%F %T)T %s\n' "$now" "$1" >> "$log"
	[ -t 1 ] || echo "${events[-1]}"
}

# the lines of what came and went in this scan
report() {
	local entry what key ip name line
	for entry in "${pending[@]}"; do
		what=${entry%%$'\t'*}; key=${entry#*$'\t'}; ip=${key%%$'\t'*}
		name=$(name_of "$ip")
		printf -v line '%-4s %-15s %s  %s' "$what" "$ip" "${key#*$'\t'}" "${vendor[$key]}"
		[ -n "$name" ] && line+=", $name"
		[ "$what" = gone ] && line+=", last seen $(clock "${last[$key]}")"
		event "$line"
	done
	pending=()
}

# one line of the table; the first column, of what came and went, only with --watch
row() {
	local mark_width=0 line
	[ -n "$watch" ] && mark_width=14
	printf -v line '%-*s%-16s %-17s  %-31.31s  %s' "$mark_width" "$1" "$2" "$3" "$4" "$5"
	# without the spaces at the end of a line without a name
	echo "${line%"${line##*[! ]}"}"
}

# the table of every IP and MAC seen, sorted by IP, and the IP only on the first of its
# lines when it answers from several MACs; then a count and what the marks mean
table() {
	local key ip mac maker shown="" mark colour several=0
	local -A ips=() macs=()
	for key in "${!last[@]}"; do printf '%s\t%s\n' "$key" "${vendor[$key]}"; done |
		sort -t. -k1,1n -k2,2n -k3,3n -k4,4n > "$tmp/all"
	row "" IP MAC Maker Name
	while IFS=$'\t' read -r ip mac maker; do
		key=$ip$'\t'$mac
		mark=${state[$key]:-}; colour=""
		# the count is of what is there now, so not of what has gone
		[ "$mark" = gone ] || { ips[$ip]=1; macs[$mac]=1; }
		case "$mark" in
			new|back) colour=$green; mark="$mark $(clock "${changed[$key]}")" ;;
			gone)     colour=$grey; mark="gone $(clock "${last[$key]}")" ;;
		esac
		printf '%s' "$colour"
		if [ "$ip" = "$shown" ]; then
			several=1
			row "$mark" "" "$mac" "$maker" ""
		else
			row "$mark" "$ip" "$mac" "$maker" "$(name_of "$ip")"
		fi
		printf '%s' "$reset"
		shown=$ip
	done < "$tmp/all"
	echo "${#ips[@]} IP addresses, ${#macs[@]} MAC addresses (network cards)"
	if [ "$several" -eq 1 ]; then
		echo "A line without an IP: the IP above answers from one more MAC. Mostly a machine with"
		echo "two network cards here (cable and Wi-Fi, both answering for all its IPs); or two"
		echo "devices with the same IP."
	fi
	if [ -n "$watch" ]; then
		echo "new, back: since then; gone: last seen then (missing from 2 scans in a row)"
	fi
}

# the screen of --watch, drawn over the previous one so that it does not flash, with as
# many of the last lines of what came and went as fit under the table
screen() {
	local lines=() rows room
	mapfile -t lines < <(
		echo "Devices on $where_text: a scan every $watch seconds since $(clock "$started")," \
			"the last at $(clock "$now"); Ctrl+C to stop"
		separator
		table
		separator
	)
	rows=$(tput lines 2> /dev/null)
	[[ "$rows" =~ ^[0-9]+$ ]] || rows=24
	room=$(( rows - ${#lines[@]} - 1 ))
	[ "$room" -lt 3 ] && room=3
	[ ${#events[@]} -lt "$room" ] && room=${#events[@]}
	[ ${#events[@]} -eq 0 ] && lines+=("Nothing came or went yet")
	lines+=("${events[@]: -room}")
	tput cup 0 0
	printf '%s\e[K\n' "${lines[@]}"
	tput ed
}

started=$(date +%s)
table_shown=0
if [ -n "$watch" ] && [ -t 1 ]; then
	clear
	tput civis
	trap 'rm -rf "$tmp"; tput cnorm 2> /dev/null' EXIT
fi
while :; do
	now=$(date +%s)
	if scan; then
		update
		look_up_new
		report
		scans=$((scans + 1))
	elif [ -z "$watch" ]; then
		grep -v 'host part of .* is non-zero' "$tmp/errors"
		echo "arp-scan failed on $where_text"; exit 1
	else
		# a failed scan counts for nothing: no device is missing from it
		event "scan failed: $(grep -v 'host part of .* is non-zero' "$tmp/errors" | head -1)"
	fi
	if [ -z "$watch" ]; then
		echo "Devices on $where_text, $(clock "$now")"
		separator
		table
		exit 0
	fi
	if [ -t 1 ]; then
		screen
	elif [ "$scans" -eq 1 ] && [ "$table_shown" -eq 0 ]; then
		# not on a terminal (a file, a pipe): the table once, then only what came and went
		echo "Devices on $where_text, $(clock "$now"); below, what comes and goes"
		table
		table_shown=1
	fi
	sleep "$watch"
done
