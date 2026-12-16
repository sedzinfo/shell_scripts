#!/bin/bash
# Network speed to another machine on the LAN, in Mbit/s, upload and download, with iperf3:
# it starts the iperf3 server on the other machine over ssh, runs both tests and stops the
# server again. Only the network is measured, not disks or ssh encryption as scp would.
# Needs iperf3 on both machines and the port (default 5201) open on the other one; when
# iperf3 is missing here, it offers to install it (sudo apt install iperf3).
#   speed_lan.sh user@host                 10 seconds each way, one connection
#   speed_lan.sh user@host --time 30       seconds per test (default 10)
#   speed_lan.sh user@host --streams 4     connections at once (default 1)
#   speed_lan.sh user@host --port 5202     port of the iperf3 server (default 5201)

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

ssh_server=
seconds=10
streams=1
port=5201
while [ $# -gt 0 ]; do
	case "$1" in
		--time)    seconds=$2; shift ;;
		--streams) streams=$2; shift ;;
		--port)    port=$2; shift ;;
		-h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
		-*)        echo "Unknown option: $1 (see --help)"; exit 1 ;;
		*)         ssh_server=$1 ;;
	esac
	shift
done
[ -z "$ssh_server" ] && { echo "Which machine? speed_lan.sh user@host (see --help)"; exit 1; }
for value in "$seconds" "$streams" "$port"; do
	if ! [[ "$value" =~ ^[0-9]+$ ]] || [ "$value" -eq 0 ]; then
		echo "--time, --streams and --port take a whole number, not: $value"; exit 1
	fi
done

check_packages 'iperf3:iperf3:network speed test'
command -v iperf3 > /dev/null || exit 1
ssh "$ssh_server" 'command -v iperf3 > /dev/null' ||
	{ echo "iperf3 is missing on $ssh_server (or ssh failed): sudo apt install iperf3 there"; exit 1; }

# the address iperf3 connects to, also when $ssh_server is an alias in ~/.ssh/config
host=$(ssh -G "$ssh_server" | awk '/^hostname /{print $2}')
pidfile=/tmp/speed_lan.iperf3.pid

stop_server() {
	echo "Stopping the iperf3 server on $ssh_server"
	ssh "$ssh_server" "kill \$(cat $pidfile) 2> /dev/null; rm -f $pidfile"
}

echo "Starting the iperf3 server on $ssh_server (port $port)"
ssh "$ssh_server" "iperf3 -s -D -p $port --pidfile $pidfile" ||
	{ echo "Could not start the iperf3 server on $ssh_server"; exit 1; }
trap stop_server EXIT
# the server opens its port only after it has gone into the background
sleep 1

# one test; prints the Mbit/s the receiving side counted (its [SUM] line with several streams)
speed_test() {
	iperf3 -c "$host" -p "$port" -t "$seconds" -P "$streams" -f m "$@" |
		awk '/receiver/{v=$(NF-2)} END{print v}'
}

echo "Upload to $host: $seconds seconds, $streams connection(s)"
up=$(speed_test)
echo "Download from $host: $seconds seconds, $streams connection(s)"
down=$(speed_test -R)

echo
banner "${bold}Summary${reset}"
echo "Upload:   ${up:-failed} Mbit/s"
echo "Download: ${down:-failed} Mbit/s"
