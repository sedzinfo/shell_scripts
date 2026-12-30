#!/usr/bin/env bash
# How many times a machine lost its internet connection, and how many times its public IP address
# changed. It logs in to the machine over ssh and reads the log of the cron job that keeps its
# FreeDNS name up to date: every few minutes FreeDNS answers with the address it was asked from,
# and a check that could not reach FreeDNS is a disconnection.
#   ddns_history.sh                                  every machine of ~/.ssh/machines.txt
#   ddns_history.sh myhost.example.com:5000          this machine (or several)
#   ddns_history.sh 'me@myhost.example.com -p 5000'  a login as you type it after ssh, in quotes
#   ddns_history.sh --days 2                         only the last 2 days
#   ddns_history.sh --log '~/freedns.log'            another log (default /tmp/freedns_*.log)
#   ddns_history.sh --list ~/servers.txt             another list of machines
# A machine of the list is named by its host, host:port, user@host or user@host:port: a host name
# that several machines share means all of them. For each machine it shows the disconnections and
# IP changes of each day, when each disconnection was, and the public addresses; the Summary has
# the totals. Checks that fail one after the other are one disconnection.
# The checks are minutes apart, so a shorter disconnection shows only when a check falls in it, or
# as an IP change, and the times are as exact as the checks. It is what this machine saw: when two
# machines of one network do not agree, the trouble is in the network or the machine, not in the
# internet line. A log in /tmp starts again when the machine does.
# The cron line that writes such a log is the one that freedns.afraid.org gives for wget. It only
# reads, and never shows the log itself, which has the key of the DNS name in it. The logins must
# not ask for a password (setup/ssh_setup_keys.sh sets that up). The exit code is 1 when a machine
# cannot be reached or has no such log, and for a wrong option or name.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

server="$(dirname "${BASH_SOURCE[0]}")/../lib/ddns_history_server.sh"
file="$HOME/.ssh/machines.txt"; list_given=0; log='/tmp/freedns_*.log'; days=0; only=()
while [ $# -gt 0 ]; do
  case "$1" in
    --days|--log|--list)
      [ $# -ge 2 ] && [ -n "$2" ] || { echo "$1 needs a value (see --help)"; exit 1; }
      case "$1" in --days) days=$2 ;; --log) log=$2 ;; --list) file=$2; list_given=1 ;; esac
      shift ;;
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    -*)        echo "Unknown option: $1 (see --help; a login with options goes in quotes)"; exit 1 ;;
    *)         only+=("$1") ;;
  esac
  shift
done
if [ "$days" != 0 ] && ! [[ "$days" =~ ^0*[1-9][0-9]{0,3}$ ]]; then
  echo "--days takes a number of days, not: $days"; exit 1
fi
days=$((10#$days))
if [ ! -f "$file" ] && { [ $list_given -eq 1 ] || [ ${#only[@]} -eq 0 ]; }; then
  echo "No list of machines: $file (setup/ssh_setup_keys.sh --help says how to write it)"; exit 1
fi
[ -f "$server" ] || { echo "Missing: $server"; exit 1; }
check_packages 'ssh:openssh-client:logging in to the machines'
command -v ssh > /dev/null || exit 1

m_lines=(); m_names=(); m_users=(); m_hosts=(); m_ports=(); m_destinations=()
if [ -f "$file" ]; then read_machines "$file"; fi

# the machines to read: all of the list, or those named, which need not be in it
selected=()
if [ ${#only[@]} -eq 0 ]; then
  selected=("${!m_lines[@]}")
  [ ${#selected[@]} -gt 0 ] || { echo "No machines in $file"; exit 1; }
fi
for want in "${only[@]}"; do
  found=()
  for i in "${!m_lines[@]}"; do
    for name in "${m_names[$i]}" "${m_hosts[$i]}" "${m_hosts[$i]}:${m_ports[$i]}" "${m_users[$i]}@${m_hosts[$i]}" \
      "${m_destinations[$i]}" "${m_lines[$i]}"; do
      [ "$want" = "$name" ] && { found+=("$i"); break; }
    done
  done
  if [ ${#found[@]} -eq 0 ]; then
    if ! parse_machine "$want" || ! resolve_machine; then echo "Not a machine: $want (see --help)"; exit 1; fi
    for i in "${!m_names[@]}"; do [ "${m_names[$i]}" = "$machine_name" ] && found+=("$i"); done
    if [ ${#found[@]} -eq 0 ]; then
      found=("${#m_lines[@]}")
      m_lines+=("${login_args[*]} $destination"); m_names+=("$machine_name"); m_users+=("$machine_user")
      m_hosts+=("$machine_host"); m_ports+=("$machine_port"); m_destinations+=("$destination")
    fi
  fi
  for i in "${found[@]}"; do [[ " ${selected[*]} " == *" $i "* ]] || selected+=("$i"); done
done

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
command=$(remote_script "$server" "$log" "$days")

# reads the log of machine number $1, in the background for in_parallel: what it printed goes to
# $tmp/N.out, what ssh said to $tmp/N.err, and the exit code to $tmp/N.code. Three tries, as the
# connection of such a machine may be a bad one. MSYS_NO_PATHCONV: see run_there in helpers.sh
read_history() {
  parse_line "${m_lines[$1]}"
  MSYS_NO_PATHCONV=1 timeout 90 ssh -n -T -o BatchMode=yes -o ConnectTimeout=10 -o ConnectionAttempts=3 \
    -o ServerAliveInterval=5 -o ServerAliveCountMax=6 -o LogLevel=ERROR "${login_args[@]}" "$destination" \
    "$command" > "$tmp/$1.out" 2> "$tmp/$1.err"
  echo $? > "$tmp/$1.code"
}
[ -t 2 ] && printf 'Reading the log of %s ...' "$(count "${#selected[@]}" machine)" >&2
in_parallel read_history "${selected[@]}"
[ -t 2 ] && printf '\r\033[K' >&2

# the rows of the summary, and the machines whose log could not be read, with the reason
rows=(); lost=()
for i in "${selected[@]}"; do
  banner "${m_names[$i]}"
  numbers=""; reason=""
  while IFS='|' read -r kind level text; do
    case "$kind" in
      line)
        case "$level" in g) color=$grey ;; r) color=$red ;; y) color=$yellow ;; *) color="" ;; esac
        printf '%s%s%s\n' "$color" "$text" "${color:+$reset}" ;;
      problem) reason=$level ;;
      sum)     numbers="$level|$text" ;;
    esac
  done < <(tr -d '\r' < "$tmp/$i.out")
  if [ -n "$numbers" ]; then rows+=("${m_names[$i]}|$numbers"); continue; fi
  if [ -z "$reason" ]; then
    code=$(cat "$tmp/$i.code"); said=$(cat "$tmp/$i.err")
    if [ "$code" = 124 ]; then reason="no answer in 90 seconds"
    elif [ "$code" = 255 ]; then login_failure "$said"
    else reason="could not read the log (exit code $code): $(last_line "$said")"; fi
  fi
  printf '  %s%s%s\n' "$red" "$reason" "$reset"
  lost+=("${m_names[$i]}: $reason")
done

banner "Summary"
if [ ${#rows[@]} -gt 0 ]; then
  width=7
  for row in "${rows[@]}"; do name=${row%%|*}; [ ${#name} -gt $width ] && width=${#name}; done
  printf '  %s%s   disconnections   time offline   IP changes   addresses   last address%s\n' \
    "$grey" "$(pad machine $width)" "$reset"
  for row in "${rows[@]}"; do
    IFS='|' read -r name drops offline changes addresses address <<< "$row"
    printf '  %s   %s   %s   %s   %9d   %s\n' "$(pad "$name" $width)" "$(number "$drops" 14 "$red")" \
      "$(pad "$offline" 12 r)" "$(number "$changes" 10 "$yellow")" "$addresses" "$address"
  done
fi
if [ ${#lost[@]} -gt 0 ]; then
  echo "Could not check (${#lost[@]}):"
  printf "  $red%s$reset\n" "${lost[@]}"
  exit 1
fi
