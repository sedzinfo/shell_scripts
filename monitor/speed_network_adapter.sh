#!/bin/bash
# Live graphs of what every network adapter sends and receives, drawn by speedometer:
# every adapter in /sys/class/net, the loopback lo too. In one column, the two graphs
# of each adapter are one above the other; in two, what the adapters send is on the
# left and what they receive on the right, a row for each adapter. Two columns are
# used when one would leave fewer than 8 lines of the terminal to a graph. When
# speedometer is missing, it offers to install it (sudo apt install speedometer).
#   speed_network_adapter.sh                one or two columns, as the terminal fits; Ctrl+C to quit
#   speed_network_adapter.sh --columns 2    always two columns (1: always one)

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

columns=auto
while [ $# -gt 0 ]; do
	case "$1" in
		--columns) columns=$2; shift ;;
		-h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
		*)         echo "Unknown option: $1 (see --help)"; exit 1 ;;
	esac
	shift
done
if [ "$columns" != auto ] && [ "$columns" != 1 ] && [ "$columns" != 2 ]; then
	echo "--columns takes 1 or 2, not: $columns"; exit 1
fi

check_packages 'speedometer:speedometer:network speed graphs'
command -v speedometer > /dev/null || exit 1

shopt -s nullglob
adapters=()
for adapter in /sys/class/net/*; do
	adapters+=("$(basename "$adapter")")
done
[ ${#adapters[@]} -eq 0 ] && { echo "No network adapters in /sys/class/net"; exit 1; }

# two columns when one would leave fewer than 8 lines of the terminal to each graph
if [ "$columns" = auto ]; then
	rows=$(tput lines 2> /dev/null)
	[[ "$rows" =~ ^[0-9]+$ ]] || rows=24
	if [ $((rows / (2 * ${#adapters[@]}))) -ge 8 ]; then columns=1; else columns=2; fi
fi
graphs=()
if [ "$columns" = 1 ]; then
	for adapter in "${adapters[@]}"; do
		graphs+=(-t "$adapter" -r "$adapter")
	done
else
	for adapter in "${adapters[@]}"; do
		graphs+=(-t "$adapter")
	done
	graphs+=(-c)
	for adapter in "${adapters[@]}"; do
		graphs+=(-r "$adapter")
	done
fi
# speedometer 2.9 is older than the urwid it draws with on Ubuntu 24.04 and Mint 22 (2.6),
# which warns, twice for each graph, that its graphs are not urwid widgets; they draw
# correctly, so those warnings are hidden, and only those
PYTHONWARNINGS='ignore:<__main__.SpeedGraph' speedometer "${graphs[@]}"
