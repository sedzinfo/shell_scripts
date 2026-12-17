#!/usr/bin/env bash
# Checks that dynamic DNS names point at the right public IP address, and that the forwarded
# ports answer from outside. For each name it shows what it resolves to (the A record) from
# the resolver of this system and from the name's own name server, so that a stale cache
# shows; the public address of the network the name should point at; and each port: open,
# refused, or no answer within the timeout.
# The public address is that of this network by default, from api.ipify.org (or, when that
# does not answer, ipv4.icanhazip.com). With --from it is that of another network, asked over
# ssh: the machine there runs curl against the same services. A name of ~/.ssh/machines.txt
# works as well as a login such as 'me@myhost.example.com -p 5000'.
# A check from inside the network that the name points at depends on the router's loopback
# (hairpin NAT): without it the router does not answer its own public address from inside,
# and a port that works from outside shows "no answer". Check from another network then, or
# with --from, from a machine there.
#   ddns_check.sh                                 the DNS names of ~/.ssh/machines.txt
#   ddns_check.sh myhost.example.com              this name (or several)
#   ddns_check.sh --ports 5000,5003,80 myhost.example.com
#   ddns_check.sh --from 'me@myhost.example.com -p 5000' myhost.example.com
#   ddns_check.sh --from myhost.example.com       the network of that machine of the list
#   ddns_check.sh --list ~/servers.txt            another list of machines
#   ddns_check.sh --timeout 10                    seconds a port has to answer (default 5)
# Without --ports, the ports are the ssh port of the name's line in the list, and 80 and 443.
# Without names, the names are the DNS names of the list (the same format as the one of
# setup/ssh_setup_keys.sh): not IP addresses, not .local names, not names without a dot,
# and not machines behind a jump host. Another service for the public address:
# DDNS_IP_SERVICES='https://one.example https://two.example' ddns_check.sh
# The ports are tried at the public address, so that they test the router, or at the address
# of the resolver when the public address is unknown. It only reports, and never changes
# anything. The exit code is 1 when a name does not resolve, points elsewhere or its public
# address is unknown, or a port does not answer, and for a wrong option or name.
# Needs curl, ssh for --from or the list, and dig (offered as dnsutils) for the name server.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

file="$HOME/.ssh/machines.txt"; list_given=0; from=""; ports=""; limit=5; names=()
while [ $# -gt 0 ]; do
  case "$1" in
    --from|--ports|--list|--timeout)
      [ $# -ge 2 ] && [ -n "$2" ] || { echo "$1 needs a value (see --help)"; exit 1; }
      case "$1" in --from) from=$2 ;; --ports) ports=$2 ;; --list) file=$2; list_given=1 ;; --timeout) limit=$2 ;; esac
      shift ;;
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    -*)        echo "Unknown option: $1 (see --help)"; exit 1 ;;
    *)         names+=("$1") ;;
  esac
  shift
done

is_ipv4() { [[ "$1" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; }

if [ -n "$ports" ]; then
  if ! [[ "$ports" =~ ^[0-9]+(,[0-9]+)*$ ]]; then
    echo "Not a list of ports such as 5000,5003,80: $ports"; exit 1
  fi
  # a number of 1 to 5 digits (leading zeros allowed), so that no number overflows
  for port in ${ports//,/ }; do
    [[ "$port" =~ ^0*[1-9][0-9]{0,4}$ ]] && [ $((10#$port)) -le 65535 ] || { echo "Not a port (1 to 65535): $port"; exit 1; }
  done
fi
if ! [[ "$limit" =~ ^0*[1-9][0-9]{0,4}$ ]]; then
  echo "--timeout takes a number of seconds, not: $limit"; exit 1
fi
limit=$((10#$limit))
given=()
for name in "${names[@]}"; do
  lower=${name%.}; lower=${lower,,}
  if is_ipv4 "$lower" || [[ "$lower" == *:* ]]; then
    echo "Not a DNS name: $name (it is an IP address)"; exit 1
  fi
  [[ "$lower" =~ ^[a-z0-9_]([a-z0-9_.-]*[a-z0-9_])?$ ]] || { echo "Not a DNS name: $name"; exit 1; }
  [[ " ${given[*]} " == *" $lower "* ]] || given+=("$lower")
done
names=("${given[@]}")
if [ $list_given -eq 1 ] && [ ! -f "$file" ]; then
  echo "No list of machines: $file (setup/ssh_setup_keys.sh --help says how to write it)"; exit 1
fi
if [ ${#names[@]} -eq 0 ] && [ ! -f "$file" ]; then
  echo "No names given, and no list of machines: $file (see --help)"; exit 1
fi

ip_services=(https://api.ipify.org https://ipv4.icanhazip.com)
if [ -n "${DDNS_IP_SERVICES:-}" ]; then
  read -r -a ip_services <<< "$DDNS_IP_SERVICES"
  for url in "${ip_services[@]}"; do
    [[ "$url" =~ ^https?://[^\'\"]+$ ]] || { echo "Not an address in DDNS_IP_SERVICES: $url"; exit 1; }
  done
fi

check_packages 'dig:dnsutils:asks the name server of a name'
[ -z "$from" ] && check_packages 'curl:curl:asks for the public address'
{ [ -n "$from" ] || [ -f "$file" ]; } && check_packages 'ssh:openssh-client:reads the list of machines and asks another network'
if [ -z "$from" ] && ! command -v curl > /dev/null; then exit 1; fi
if { [ -n "$from" ] || [ -f "$file" ]; } && ! command -v ssh > /dev/null; then exit 1; fi
has_dig=0
command -v dig > /dev/null && has_dig=1

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT

# the parts of a line that matter for logging in (port, user, jump host, identity, -o
# settings), into login_args, and the machine, into destination; forwards (-L -R -D), flags
# such as -N or -t, and a command after the machine are left out (the same as in
# ssh_run_all.sh)
parse_line() {
  local words=() word i=0
  read -r -a words <<< "$1"
  [ "${words[0]:-}" = ssh ] && words=("${words[@]:1}")
  login_args=(); destination=""
  while [ $i -lt ${#words[@]} ]; do
    word=${words[$i]}
    case "$word" in
      -[DLRWwOQS])           i=$((i + 2)) ;;
      -[DLRWwOQS]?*)         i=$((i + 1)) ;;
      -[BbcEeFIiJlmopP])     login_args+=("$word" "${words[$((i + 1))]:-}"); i=$((i + 2)) ;;
      -[BbcEeFIiJlmopP]?*)   login_args+=("$word"); i=$((i + 1)) ;;
      -4|-6)                 login_args+=("$word"); i=$((i + 1)) ;;
      -*)                    i=$((i + 1)) ;;
      *)
        [ -n "$destination" ] && break
        destination=$word; i=$((i + 1)) ;;
    esac
  done
}

# the machines of the list, as ssh resolves each line (so ~/.ssh/config applies): the line,
# the host name in lower case, the port, and whether there is a jump host
m_lines=(); m_hosts=(); m_ports=(); m_jumps=()
read_machines() {
  local line resolved host port jump
  [ -f "$file" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line#"${line%%[![:space:]]*}"}"; line="${line%"${line##*[![:space:]]}"}"
    if [ -z "$line" ] || [ "${line:0:1}" = "#" ]; then continue; fi
    parse_line "$line"
    [ -n "$destination" ] || continue
    resolved=$(ssh -G "${login_args[@]}" "$destination" 2> /dev/null) || continue
    read -r host port jump <<< "$(awk '$1 == "hostname" { h = tolower($2) } $1 == "port" { p = $2 }
      ($1 == "proxyjump" || $1 == "proxycommand") && $2 != "none" { j = "jump" }
      END { print h, p, (j == "" ? "-" : j) }' <<< "$resolved")"
    m_lines+=("$line"); m_hosts+=("$host"); m_ports+=("$port"); m_jumps+=("$jump")
  done < "$file"
}
if [ -f "$file" ]; then read_machines; fi

# without names, the DNS names of the list, each once
if [ ${#names[@]} -eq 0 ]; then
  for i in "${!m_hosts[@]}"; do
    host=${m_hosts[$i]}
    if [ "${m_jumps[$i]}" != "-" ] || is_ipv4 "$host" || [[ "$host" == *:* || "$host" != *.* || "$host" == *.local ]]; then
      continue
    fi
    [[ " ${names[*]} " == *" $host "* ]] || names+=("$host")
  done
  if [ ${#names[@]} -eq 0 ]; then
    echo "No DNS names in $file (IP addresses, .local names and names without a dot are skipped)"; exit 1
  fi
fi

# the machine of --from: a machine of the list by its name, or else a login as typed
from_login=(); from_destination=""
if [ -n "$from" ]; then
  from_line=$from
  for i in "${!m_lines[@]}"; do
    if [ "${m_hosts[$i]}" = "${from,,}" ] || [ "${m_lines[$i]}" = "$from" ]; then from_line=${m_lines[$i]}; break; fi
  done
  parse_line "$from_line"
  from_login=("${login_args[@]}"); from_destination=$destination
  [ -n "$from_destination" ] || { echo "Not a machine: $from (see --help)"; exit 1; }
fi

# the public address that the names should point at, into expected, with where it comes from
# in expected_from; when it cannot be found, expected is empty and expected_from says why
expected=""; expected_from=""
find_public_address() {
  local url answer command=""
  if [ -n "$from" ]; then
    for url in "${ip_services[@]}"; do
      command+="${command:+ || }curl -4 -fsS --max-time 10 '$url'"
    done
    answer=$(ssh -o BatchMode=yes -o ConnectTimeout=10 -o LogLevel=ERROR "${from_login[@]}" \
      "$from_destination" "$command" 2> "$tmp/ssh_error" | tr -d '[:space:]')
    if is_ipv4 "$answer"; then
      expected=$answer; expected_from="the network of $from, asked over ssh"
    else
      expected_from="no answer over ssh from $from: $(head -n 1 "$tmp/ssh_error" 2> /dev/null)"
    fi
    return 0
  fi
  for url in "${ip_services[@]}"; do
    answer=$(curl -4 -fsS --max-time 10 "$url" 2> /dev/null | tr -d '[:space:]')
    if is_ipv4 "$answer"; then
      expected=$answer; expected_from="this network, from ${url#*//}"
      return 0
    fi
  done
  expected_from="no service answered: ${ip_services[*]#https://}"
}

# prints rows as a table: the titles in the first row, in grey; the columns separated by
# tabs on the standard input; the columns named in $1 (such as 4) right-aligned, as they hold
# numbers. The first column is the verdict, green for ok and open, grey for not checked, red
# for anything else
table() {
  awk -F'\t' -v right=",$1," -v grey="$grey" -v green="$green" -v red="$red" -v reset="$reset" '
    { row[NR] = $0; n = split($0, f, "\t"); if (n > cols) cols = n
      for (i = 1; i <= n; i++) if (length(f[i]) > w[i]) w[i] = length(f[i]) }
    END {
      for (r = 1; r <= NR; r++) {
        n = split(row[r], f, "\t"); line = "  "
        for (i = 1; i <= cols; i++) {
          if (index(right, "," i ",")) cell = sprintf("%*s", w[i], f[i])
          else if (i < cols) cell = sprintf("%-*s", w[i], f[i])
          else cell = f[i]
          if (r == 1) cell = grey cell reset
          else if (i == 1) cell = (f[1] == "ok" || f[1] == "open" ? green : f[1] == "not checked" ? grey : red) cell reset
          line = line cell (i < cols ? "   " : "")
        }
        print line
      }
    }'
}

# a list of addresses, one per line, as one line
joined() { local text=${1//$'\n'/, }; printf '%s' "${text:--}"; }
# the same for a table cell: one address and how many more, so that a round robin name does
# not make a row of hundreds of characters; the public address first when it is in the list
short() {
  local first count
  count=$(grep -c . <<< "$1")
  if [ "$count" -le 1 ]; then joined "$1"; return 0; fi
  first=$(head -n 1 <<< "$1")
  if [ -n "$expected" ] && has_ip "$1" "$expected"; then first=$expected; fi
  printf '%s (+%s)' "$first" "$((count - 1))"
}
has_ip() { grep -qxF -- "$2" <<< "$1"; }
sort_ips() { LC_ALL=C sort -u -t. -k1,1n -k2,2n -k3,3n -k4,4n; }

# the IPv4 addresses of a name from the resolver of this system (its cache, /etc/hosts)
system_a() { timeout 10 getent ahostsv4 "$1" 2> /dev/null | awk '{ print $1 }' | sort_ips; }

# the name servers of the zone of a name: those of the name itself, or else of the closest
# parent with some, but never of the top level (com). One per line
name_servers() {
  local zone=$1 found
  while [[ "$zone" == *.* ]]; do
    found=$(dig +short +time=3 +tries=1 NS "$zone" 2> /dev/null | grep -v '^;' | sed 's/\.$//')
    if [ -n "$found" ]; then printf '%s\n' "$found"; return 0; fi
    zone=${zone#*.}
  done
}

# asks the name servers of a name for its A record, the first that answers: the addresses into
# auth_ips, the server into auth_server, and in auth_state: answered, cname (the name is an
# alias: auth_text says of what), none (no name server found), down (none answered) or
# skipped (no dig). auth_text is what the table shows. A server that refuses, fails
# (SERVFAIL) or only refers to another server did not answer: the next one is asked. Only
# NOERROR or NXDOMAIN from a server that is the authority (flag aa), or with an answer, counts
auth_ips=""; auth_server=""; auth_state=""; auth_text=""
ask_name_server() {
  local server servers answer target status
  auth_ips=""; auth_server="-"; auth_text=""
  if [ $has_dig -eq 0 ]; then auth_state=skipped; auth_text="not checked (dig is missing)"; return 0; fi
  mapfile -t servers < <(name_servers "$1")
  if [ ${#servers[@]} -eq 0 ]; then auth_state=none; auth_text="no name server found"; return 0; fi
  for server in "${servers[@]}"; do
    answer=$(dig +time=3 +tries=1 +noall +comments +answer @"$server" A "$1" 2> /dev/null) || continue
    status=$(sed -n 's/.*->>HEADER<<-.*status: \([A-Z]*\).*/\1/p' <<< "$answer" | head -n 1)
    [ "$status" = NOERROR ] || [ "$status" = NXDOMAIN ] || continue
    auth_ips=$(awk '$1 !~ /^;/ && $3 == "IN" && $4 == "A" { print $5 }' <<< "$answer" | sort_ips)
    target=$(awk '$1 !~ /^;/ && $3 == "IN" && $4 == "CNAME" { print $5; exit }' <<< "$answer")
    if [ -z "$auth_ips" ] && [ -z "$target" ] && ! grep -q '^;; flags:[^;]* aa' <<< "$answer"; then continue; fi
    auth_server=$server; auth_state=answered
    if [ -z "$auth_ips" ]; then
      if [ -n "$target" ]; then auth_state=cname; auth_text="CNAME ${target%.}"; else auth_text="no A record"; fi
    else
      auth_text=$(joined "$auth_ips")
    fi
    return 0
  done
  auth_state=down; auth_text="no answer"
}

# one port, in the background for in_parallel: open, refused (the machine answers that
# nothing listens), or no answer (nothing came back within the timeout, or no route)
check_port() {
  local error code
  error=$(LC_ALL=C timeout "$limit" bash -c 'exec 3<>"/dev/tcp/$0/$1"' "${job_addresses[$1]}" "${job_ports[$1]}" 2>&1)
  code=$?
  if [ $code -eq 0 ]; then echo open
  elif [ $code -ne 124 ] && [[ "$error" == *refused* ]]; then echo refused
  else echo "no answer"; fi > "$tmp/port.$1"
}

# the ports of a name, into name_ports: those given, each once, or the ssh ports of its lines
# in the list, then 80 and 443
ports_of() {
  local i port
  name_ports=()
  if [ -n "$ports" ]; then
    for port in ${ports//,/ }; do
      port=$((10#$port))
      [[ " ${name_ports[*]} " == *" $port "* ]] || name_ports+=("$port")
    done
    return 0
  fi
  for i in "${!m_hosts[@]}"; do
    [ "${m_hosts[$i]}" = "$1" ] && [[ " ${name_ports[*]} " != *" ${m_ports[$i]} "* ]] && name_ports+=("${m_ports[$i]}")
  done
  for port in 80 443; do
    [[ " ${name_ports[*]} " == *" $port "* ]] || name_ports+=("$port")
  done
}

problems=()

banner "Public address"
find_public_address
if [ -n "$expected" ]; then
  printf '  %s%s%s   %s\n' "$green" "$expected" "$reset" "$expected_from"
else
  echo "  could not be found, so the names are not compared: $expected_from"
  problems+=("public address: could not be found")
fi

# in the background for in_parallel: the lookups of the name with this index, into files
dns_lookup() {
  system_a "${names[$1]}" > "$tmp/dns.$1.system"
  ask_name_server "${names[$1]}"
  printf '%s\n' "$auth_state" > "$tmp/dns.$1.state"; printf '%s\n' "$auth_server" > "$tmp/dns.$1.server"
  printf '%s\n' "$auth_ips" > "$tmp/dns.$1.ips"; printf '%s\n' "$auth_text" > "$tmp/dns.$1.text"
}

banner "DNS"
rows=$'verdict\tname\tsystem resolver\tname server\tasked'
dns_indices=()
for i in "${!names[@]}"; do dns_indices+=("$i"); done
in_parallel dns_lookup "${dns_indices[@]}"
for i in "${!names[@]}"; do
  name=${names[$i]}
  sys_ips=$(cat "$tmp/dns.$i.system")
  auth_state=$(cat "$tmp/dns.$i.state"); auth_server=$(cat "$tmp/dns.$i.server")
  auth_ips=$(cat "$tmp/dns.$i.ips"); auth_text=$(cat "$tmp/dns.$i.text")
  verdict=ok; why=""
  if [ -z "$sys_ips" ]; then
    verdict="NO ADDRESS"; why="does not resolve"
    [ -n "$auth_ips" ] && why+=" (the name server says $(joined "$auth_ips"))"
  elif [ -z "$expected" ]; then
    verdict=UNKNOWN; why="no public address to compare with"
  elif ! has_ip "$sys_ips" "$expected"; then
    if [ -n "$auth_ips" ] && has_ip "$auth_ips" "$expected"; then
      verdict="STALE CACHE"; why="the resolver answers $(joined "$sys_ips"), the name server $expected"
    else
      verdict="WRONG IP"; why="points at $(joined "$sys_ips"), not $expected"
    fi
  elif [ -n "$auth_ips" ] && ! has_ip "$auth_ips" "$expected"; then
    verdict="WRONG IP"; why="the name server says $(joined "$auth_ips"), not $expected"
  elif [ "$auth_state" = answered ] && [ -z "$auth_ips" ]; then
    verdict="STALE CACHE"; why="the resolver answers $(joined "$sys_ips"), the name server has no A record"
  elif [ "$auth_state" = down ]; then
    verdict="NS NO ANSWER"; why="no name server answers"
  fi
  [ "$verdict" = ok ] || problems+=("$name: $why")
  if [ "$auth_state" = answered ] && [ -n "$auth_ips" ]; then auth_text=$(short "$auth_ips"); fi
  rows+=$'\n'"$verdict"$'\t'"$name"$'\t'"$(short "$sys_ips")"$'\t'"$auth_text"$'\t'"$auth_server"
done
table "" <<< "$rows"

banner "Ports"
job_names=(); job_addresses=(); job_ports=()
for name in "${names[@]}"; do
  ports_of "$name"
  port_address=$expected
  [ -n "$port_address" ] || port_address=$(system_a "$name" | head -n 1)
  for port in "${name_ports[@]}"; do
    job_names+=("$name"); job_addresses+=("$port_address"); job_ports+=("$port")
  done
done
checked=()
for i in "${!job_ports[@]}"; do [ -n "${job_addresses[$i]}" ] && checked+=("$i"); done
in_parallel check_port "${checked[@]}"
rows=$'verdict\tname\taddress\tport'
for i in "${!job_ports[@]}"; do
  if [ -n "${job_addresses[$i]}" ]; then
    verdict=$(cat "$tmp/port.$i")
    [ "$verdict" = open ] || problems+=("${job_names[$i]}: port ${job_ports[$i]} $verdict")
  else
    verdict="not checked"
  fi
  rows+=$'\n'"$verdict"$'\t'"${job_names[$i]}"$'\t'"${job_addresses[$i]:--}"$'\t'"${job_ports[$i]}"
done
table 4 <<< "$rows"
if [ -n "$expected" ]; then
  echo "  tried at the public address $expected, whatever the names resolve to"
else
  echo "  tried at the first address each name resolves to (the public address is unknown)"
fi

banner "Summary"
if [ ${#problems[@]} -gt 0 ]; then
  echo "With a problem (${#problems[@]}):"
  printf '  %s\n' "${problems[@]}"
  exit 1
fi
echo "No problems"
