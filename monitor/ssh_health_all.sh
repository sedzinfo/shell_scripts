#!/usr/bin/env bash
# Health of every machine of your list (~/.ssh/machines.txt, the list of setup/ssh_setup_keys.sh,
# with the same format), or of the machines named: one table with a line per machine, then a part
# for each machine that has problems, then Summary. Read-only, with no sudo: each machine gets one
# short read-only script over ssh and sends back what it finds, and nothing is changed.
#   ssh_health_all.sh [--list file] [--strict] [machine ...]
# What it looks at, and when it is a problem (yellow: look at it, red: act):
#   reached     no login, a password asked or an unknown host key: red
#   uptime      shown only
#   load        the 5 minute load per CPU: 1 or more yellow, 2 or more red
#   RAM         used (what is not available): 90% yellow, 95% red
#   disk        each local filesystem (ext4, xfs, btrfs, vfat, ntfs, ...): 90% yellow, 95% red
#   reboot      required: yellow, red after 7 days, with the packages (Ubuntu, Linux Mint). Without
#               update-notifier-common (Raspberry Pi OS): the running kernel is gone from
#               /lib/modules, yellow. "?" where neither can tell
#   updates     pending, from the last apt update: 20 or more yellow; any for security red
#   failed      failed systemd units: any red
#   looping     services that fail and start again and again: systemd started them again 10
#               times or more a day since the boot, on average (its NRestarts): any red
#   systemd     its state: a start that has not finished 30 minutes after the boot never will,
#               and no timer runs until it does: red (yellow in the first 30 minutes)
#   temp        the hottest sensor: 70 C yellow, 80 C red
#   power       Raspberry Pi, from vcgencmd get_throttled (the user must be in the video
#               group): under-voltage or throttling now red, since the boot yellow
#   ntp         the clock is not synced: yellow
#   shiny, apache  where installed: not running red
# Machines named are looked for in the list by their host name, their user@host or their
# line; with none named, all are checked. All at the same time, 8 at a time. The logins must
# not ask for a password (setup/ssh_setup_keys.sh sets that up): a machine that asks is red.
#   --list ~/servers.txt   another list of machines
#   --strict               a yellow finding makes the exit code 1 too
# The exit code is 1 when a machine cannot be reached or has a red problem (with --strict, a
# yellow one too), so that cron notices. Yellow findings are named in the Summary.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

file="$HOME/.ssh/machines.txt"; only=(); strict=0
while [ $# -gt 0 ]; do
  case "$1" in
    --list)    [ $# -lt 2 ] && { echo "--list needs a file (see --help)"; exit 1; }; file=$2; shift ;;
    --strict)  strict=1 ;;
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    -*)        echo "Unknown option: $1 (see --help)"; exit 1 ;;
    *)         only+=("$1") ;;
  esac
  shift
done
if [ ! -f "$file" ]; then
  echo "No list of machines: $file (setup/ssh_setup_keys.sh --help says how to write it)"; exit 1
fi
check_packages 'ssh:openssh-client:logging in to the machines'
command -v ssh > /dev/null || { echo "ssh is needed: sudo apt install openssh-client"; exit 1; }

# the script that each machine runs: it prints key=value lines. It is sent as one argument,
# in base64, so that the login shell of the machine and its quoting do not matter
IFS= read -r -d '' snippet << 'SNIPPET' || true
# read-only health check of this machine: prints key=value lines, nothing is changed
export LC_ALL=C
# SSH_HEALTH_ROOT is for the tests of ssh_health_all only: a folder that stands in for / and /proc
root=${SSH_HEALTH_ROOT:-}
echo "name=$(hostname 2> /dev/null)"
now=$(date +%s)
echo "now=$now"
echo "up=$(cut -d. -f1 "$root/proc/uptime")"
read -r load1 load5 load15 _ < "$root/proc/loadavg"
echo "load1=$load1"; echo "load5=$load5"; echo "load15=$load15"
echo "cpus=$(nproc 2> /dev/null || grep -c '^processor' "$root/proc/cpuinfo")"
awk '/^MemTotal:/ {t = $2} /^MemAvailable:/ {a = $2} END {print "mem_total_kb=" t; print "mem_avail_kb=" a}' "$root/proc/meminfo"
# the local disks: mount point, percent used, size and used in KB
timeout 10 df -PTl 2> /dev/null | awk 'NR > 1 && $2 ~ /^(ext[234]|xfs|btrfs|vfat|f2fs|ntfs3?|exfat|zfs|fuseblk|jfs|reiserfs)$/ && !seen[$1]++ {print "disk=" $7 "|" $6 + 0 "|" $3 "|" $4}'
# a reboot is required when the packages left this file. Without update-notifier-common (Raspberry Pi OS)
# it is when the modules of the running kernel are gone from /lib/modules, as after a kernel upgrade
reboot_file="$root/var/run/reboot-required"
if [ -e "$reboot_file" ]; then
  since=$(stat -c %Y "$reboot_file")
  echo "reboot=1"
  echo "reboot_since=$(date -d "@$since" +%d/%m/%Y)"
  echo "reboot_days=$(((now - since) / 86400))"
  [ -r "$reboot_file.pkgs" ] && echo "reboot_pkgs=$(sort -u "$reboot_file.pkgs" | tr '\n' ' ' | sed 's/ $//')"
elif dpkg-query -W -f='${Status}' update-notifier-common 2> /dev/null | grep -q 'ok installed'; then
  echo "reboot=0"
elif [ -d "$root/lib/modules" ] && release=$(uname -r); then
  if [ -d "$root/lib/modules/$release" ]; then echo "reboot=0"; else echo "reboot=1"; echo "reboot_why=kernel"; fi
else
  echo "reboot=?"
fi
# pending updates, from the package lists of the last apt update (a simulation: nothing is installed)
if command -v apt-get > /dev/null; then
  if plan=$(timeout 60 apt-get -s -o Debug::NoLocking=1 dist-upgrade 2> /dev/null); then
    echo "updates=$(grep -c '^Inst ' <<< "$plan")"
    echo "security=$(sed -n 's/^Inst [^(]*(//p' <<< "$plan" | grep -ci 'security')"
  else
    echo "updates=?"; echo "security=?"
  fi
else
  echo "updates=?"; echo "security=?"
fi
if units=$(systemctl --failed --no-legend --plain 2> /dev/null); then
  echo "failed_units=$(awk '{print $1}' <<< "$units" | tr '\n' ' ' | sed 's/ $//')"
else
  echo "failed_units=?"
fi
# the services that systemd started again by itself (Restart=), as unit:times, without those
# that gave up (failed) or were stopped
if list=$(systemctl list-units --type=service --all --no-legend --plain 2> /dev/null); then
  echo "restarts=$(systemctl show -p Id -p NRestarts -p ActiveState $(awk '{print $1}' <<< "$list") 2> /dev/null |
    awk -F= '/^Id=/ {id = $2} /^NRestarts=/ {n = $2} /^ActiveState=/ {s = $2}
      /^$/ {if (n > 0 && s != "failed" && s != "inactive") printf "%s:%s ", id, n; n = 0}
      END {if (n > 0 && s != "failed" && s != "inactive") printf "%s:%s ", id, n}' | sed 's/ $//')"
else
  echo "restarts=?"
fi
# the state of systemd: starting until the start of the machine has finished, and then the
# jobs that are running, which the start waits for
state=$(systemctl is-system-running 2> /dev/null)
echo "systemd=${state:-?}"
if [ "$state" = starting ] || [ "$state" = initializing ]; then
  echo "systemd_waits=$(systemctl list-jobs --no-legend 2> /dev/null | awk '$4 == "running" {printf "%s ", $2}' | sed 's/ $//')"
fi
# the hottest sensor, in whole degrees
temp=$(cat "$root"/sys/class/thermal/thermal_zone*/temp 2> /dev/null | sort -n | tail -n 1)
[ -z "$temp" ] && temp=$(cat "$root"/sys/class/hwmon/hwmon*/temp*_input 2> /dev/null | sort -n | tail -n 1)
if [ -n "$temp" ]; then
  echo "temp_c=$(((temp + 500) / 1000))"
elif command -v vcgencmd > /dev/null; then
  temp=$(vcgencmd measure_temp 2> /dev/null | sed "s/[^0-9.]//g")
  [ -n "$temp" ] && echo "temp_c=$(awk -v t="$temp" 'BEGIN {printf "%d", t + 0.5}')"
fi
# a Raspberry Pi: its model, and the power supply, now and since the boot, from vcgencmd
model=""
[ -r "$root/proc/device-tree/model" ] && model=$(tr -d '\0' < "$root/proc/device-tree/model")
case "$model" in *Raspberry*) echo "pi=$model" ;; *) model="" ;; esac
if [ -n "$model" ] || command -v vcgencmd > /dev/null; then
  value=$(vcgencmd get_throttled 2> /dev/null | cut -d= -f2)
  if [[ "$value" =~ ^0x[0-9a-fA-F]+$ ]]; then
    value=$((value))
    words=(under-voltage frequency-capped throttled temperature-limit)
    now_text=""; boot_text=""
    for bit in 0 1 2 3; do
      (( value >> bit & 1 )) && now_text+="${now_text:+,}${words[$bit]}"
      (( value >> (bit + 16) & 1 )) && boot_text+="${boot_text:+,}${words[$bit]}"
    done
    echo "thr_now=$now_text"; echo "thr_boot=$boot_text"
  else
    echo "thr_now=?"; echo "thr_boot=?"
  fi
fi
echo "ntp=$(timedatectl show -p NTPSynchronized --value 2> /dev/null || true)"
# a service: none when it is not installed, else what systemd says (active, inactive, failed, ...)
service() {
  local key=$1 unit state=none
  shift
  for unit in "$@"; do
    if systemctl list-unit-files "$unit.service" 2> /dev/null | grep -q "^$unit.service"; then
      state=$(systemctl is-active "$unit" 2> /dev/null); break
    fi
  done
  echo "$key=${state:-unknown}"
}
service shiny shiny-server
service apache apache2 httpd
echo "end=1"
SNIPPET
remote="echo $(printf '%s\n' "$snippet" | base64 | tr -d '\n') | base64 -d | bash"

# the machines of the list, each once, as user@host:port (and the jump host, as the same
# address behind two jump hosts is two machines)
lines=(); labels=(); hosts=(); users=(); ports=(); destinations=(); line_number=0
declare -A seen=()
while IFS= read -r line || [ -n "$line" ]; do
  line_number=$((line_number + 1))
  line=$(sed 's/^[[:space:]]*//; s/[[:space:]]*$//' <<< "$line")
  [ -z "$line" ] || [ "${line:0:1}" = "#" ] && continue
  parse_line "$line"
  if [ -z "$destination" ] || ! resolved=$(ssh -G "${login_args[@]}" "$destination" 2> /dev/null); then
    echo "${yellow}line $line_number is not a machine ssh understands, skipped: $line${reset}"; continue
  fi
  label=$(awk '$1 == "user" {u = $2} $1 == "hostname" {h = $2} $1 == "port" {p = $2}
    $1 == "proxyjump" && $2 != "none" {j = " via " $2}
    $1 == "proxycommand" && $2 != "none" {j = " via " substr($0, length($1) + 2)}
    END {print u "@" h ":" p j}' <<< "$resolved")
  [ -n "${seen[$label]:-}" ] && continue
  seen[$label]=1
  lines+=("$line"); labels+=("$label"); destinations+=("$destination")
  users+=("$(awk '$1 == "user" {print $2; exit}' <<< "$resolved")")
  hosts+=("$(awk '$1 == "hostname" {print $2; exit}' <<< "$resolved")")
  ports+=("$(awk '$1 == "port" {print $2; exit}' <<< "$resolved")")
done < "$file"
if [ ${#lines[@]} -eq 0 ]; then
  echo "No machines in $file"; exit 1
fi

# the name of each machine in the table: its host, with the port when that is not 22; the
# whole user@host:port where two machines would have the same name
names=(); short=()
for i in "${!lines[@]}"; do
  short[i]=${hosts[$i]}; [ "${ports[$i]}" != 22 ] && short[i]+=":${ports[$i]}"
  names[i]=${short[$i]}
done
for i in "${!lines[@]}"; do
  for j in "${!lines[@]}"; do
    [ "$i" != "$j" ] && [ "${short[$i]}" = "${short[$j]}" ] && { names[i]=${labels[$i]}; break; }
  done
done

# the machines to check: those named, or all
selected=()
if [ ${#only[@]} -eq 0 ]; then
  selected=("${!lines[@]}")
else
  for want in "${only[@]}"; do
    found=0
    for i in "${!lines[@]}"; do
      for name in "${names[$i]}" "${hosts[$i]}" "${labels[$i]}" "${destinations[$i]}" "${users[$i]}@${hosts[$i]}" "${lines[$i]}"; do
        [ "$want" = "$name" ] || continue
        found=1; [[ " ${selected[*]} " == *" $i "* ]] || selected+=("$i"); break
      done
    done
    [ $found -eq 0 ] && { echo "Not in the list: $want"; exit 1; }
  done
fi

tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT

# logs in to machine number $1 and runs the script there: what it printed goes to $tmp/N.out, what
# ssh said to $tmp/N.err, and the exit code to $tmp/N.code (255 when ssh could not log in, 124 when
# nothing came back in 90 seconds). No terminal, no password, no hanging on a machine that waits
check_machine() {
  parse_line "${lines[$1]}"
  timeout 90 ssh -n -T -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=5 -o ServerAliveCountMax=3 \
    -o LogLevel=ERROR "${login_args[@]}" "$destination" "$remote" > "$tmp/$1.out" 2> "$tmp/$1.err"
  echo $? > "$tmp/$1.code"
}
[ -t 2 ] && printf 'Checking %s ...' "$(count "${#selected[@]}" machine)" >&2
in_parallel check_machine "${selected[@]}"
[ -t 2 ] && printf '\r\033[K' >&2

# the colors of the levels: r red, y yellow, g grey (unknown or nothing), o green
color_of() {
  case "$1" in r) printf '%s' "$red" ;; y) printf '%s' "$yellow" ;; g) printf '%s' "$grey" ;; o) printf '%s' "$green" ;; esac
}

# a number of seconds as 12d 4h, 5h 30m or 7m
age() {
  local d=$(($1 / 86400)) h=$(($1 % 86400 / 3600)) m=$(($1 % 3600 / 60))
  if [ $d -gt 0 ]; then echo "${d}d ${h}h"; elif [ $h -gt 0 ]; then echo "${h}h ${m}m"; else echo "${m}m"; fi
}

# a size in KB as GB with one decimal, by whole numbers
gb() { local t=$((($1 * 10 + 524288) / 1048576)); echo "$((t / 10)).$((t % 10))"; }

# the columns of the table: title and alignment (l, r); a cell is its text and its level
titles=(machine status up load RAM disk mount reboot updates security failed looping systemd temp power ntp shiny apache)
aligns=(l l r r r r l l r r r r l r l l l l)
declare -A cells=() level=()
# a cell of the table: row (a machine), column, text and level
put() { cells["$1,$2"]=$3; level["$1,$2"]=${4:-}; }

# the problems of the machine being judged: level and text
plevels=(); ptexts=()
problem() { plevels+=("$1"); ptexts+=("$2"); }
declare -A problems_of=() state_of=()
declare -A v=()

# the table row and the problems of machine number $1, from what it printed
judge() {
  local i=$1 line key value
  local load5_h cpus total avail used_pct disks=() worst=-1 worst_mount="" mount pct size used free
  local level_of updates security days texts words word times n
  v=(); plevels=(); ptexts=()
  while IFS= read -r line; do
    [[ "$line" =~ ^([a-z_0-9]+)=(.*)$ ]] || continue
    key=${BASH_REMATCH[1]}; value=${BASH_REMATCH[2]%$'\r'}
    [ "$key" = disk ] && { disks+=("$value"); continue; }
    v[$key]=$value
  done < "$tmp/$i.out"

  put "$i" 0 "${names[$i]}"
  # up
  if is_number "${v[up]:-}"; then put "$i" 2 "$(age "${v[up]}")"; else put "$i" 2 "?" g; fi
  # load: the 5 minute load against the number of CPUs, in hundredths
  load5_h=${v[load5]:-}; load5_h=${load5_h/./}; cpus=${v[cpus]:-}
  if is_number "$load5_h" && is_number "$cpus" && [ "$cpus" -gt 0 ]; then
    level_of=""
    [ $((10#$load5_h)) -ge $((cpus * 100)) ] && level_of=y
    [ $((10#$load5_h)) -ge $((cpus * 200)) ] && level_of=r
    put "$i" 3 "${v[load5]}/$cpus" "$level_of"
    [ -n "$level_of" ] && problem "$level_of" "load is ${v[load5]} (5 minutes) on $(count "$cpus" CPU)"
  else
    put "$i" 3 "?" g
  fi
  # RAM
  total=${v[mem_total_kb]:-}; avail=${v[mem_avail_kb]:-}
  if is_number "$total" && is_number "$avail" && [ "$total" -gt 0 ]; then
    used=$((total - avail)); used_pct=$(((used * 100 + total / 2) / total))
    level_of=""
    [ "$used_pct" -ge 90 ] && level_of=y
    [ "$used_pct" -ge 95 ] && level_of=r
    put "$i" 4 "${used_pct}%" "$level_of"
    [ -n "$level_of" ] && problem "$level_of" "RAM is ${used_pct}% used ($(gb "$used") of $(gb "$total") GB)"
  else
    put "$i" 4 "?" g
  fi
  # disk: the fullest filesystem in the table, every one over the limits below it
  for value in "${disks[@]}"; do
    IFS='|' read -r mount pct size used <<< "$value"
    is_number "$pct" || continue
    [ "$pct" -gt "$worst" ] && { worst=$pct; worst_mount=$mount; }
    level_of=""
    [ "$pct" -ge 90 ] && level_of=y
    [ "$pct" -ge 95 ] && level_of=r
    if [ -n "$level_of" ]; then
      free=$((size - used))
      problem "$level_of" "disk $mount is ${pct}% full ($(gb "$free") GB free of $(gb "$size") GB)"
    fi
  done
  if [ "$worst" -ge 0 ]; then
    level_of=""
    [ "$worst" -ge 90 ] && level_of=y
    [ "$worst" -ge 95 ] && level_of=r
    put "$i" 5 "${worst}%" "$level_of"; put "$i" 6 "$worst_mount" "$level_of"
  else
    put "$i" 5 "-" g; put "$i" 6 "" g
  fi
  # reboot
  case "${v[reboot]:-?}" in
    1)
      if [ "${v[reboot_why]:-}" = kernel ]; then
        put "$i" 7 "yes" y
        problem y "reboot required: the modules of the running kernel are gone (a kernel upgrade)"
      else
        days=${v[reboot_days]:-0}; level_of=y
        is_number "$days" || days=0
        [ "$days" -ge 7 ] && level_of=r
        put "$i" 7 "yes, ${days}d" "$level_of"
        texts="reboot required since ${v[reboot_since]:-?} ($(count "$days" day))"
        [ -n "${v[reboot_pkgs]:-}" ] && texts+=", for: ${v[reboot_pkgs]}"
        problem "$level_of" "$texts"
      fi ;;
    0) put "$i" 7 "no" ;;
    *) put "$i" 7 "?" g ;;
  esac
  # updates
  updates=${v[updates]:-?}; security=${v[security]:-?}
  if is_number "$updates" && is_number "$security"; then
    level_of=""
    [ "$updates" -ge 20 ] && level_of=y
    put "$i" 8 "$updates" "$level_of"
    if [ "$security" -gt 0 ]; then
      put "$i" 9 "$security" r
      problem r "$(count "$updates" update) pending, $security of them for security (from the last apt update)"
    else
      put "$i" 9 "$security"
      [ -n "$level_of" ] && problem "$level_of" "$(count "$updates" update) pending (from the last apt update)"
    fi
  else
    put "$i" 8 "?" g; put "$i" 9 "?" g
  fi
  # failed units
  if [ "${v[failed_units]-?}" = "?" ]; then
    put "$i" 10 "?" g
  else
    words=${v[failed_units]:-}
    # shellcheck disable=SC2086 # the names have no spaces; the words are counted
    set -- $words
    put "$i" 10 "$#" "$([ $# -gt 0 ] && echo r)"
    [ $# -gt 0 ] && problem r "failed units: $words"
  fi
  # services that fail and start again and again: systemd started them again by itself 10
  # times or more a day since the boot, on average, and they are still at it
  if [ "${v[restarts]-?}" = "?" ]; then
    put "$i" 11 "?" g
  else
    days=1
    is_number "${v[up]:-}" && [ "${v[up]}" -ge 172800 ] && days=$((${v[up]} / 86400))
    texts=""; n=0
    # shellcheck disable=SC2086 # the names have no spaces
    for word in ${v[restarts]}; do
      times=${word##*:}
      is_number "$times" && [ "$times" -ge $((days * 10)) ] || continue
      texts+="${texts:+, }${word%:*} ($(count "$times" restart))"
      n=$((n + 1))
    done
    put "$i" 11 "$n" "$([ $n -gt 0 ] && echo r)"
    [ $n -gt 0 ] && problem r "failing and starting again: $texts"
  fi
  # systemd: whether the start of the machine has finished. One that has not, 30 minutes after
  # the boot, never will, and no timer runs until it does
  case "${v[systemd]:-?}" in
    running|degraded) put "$i" 12 "${v[systemd]}" ;;
    starting|initializing)
      if is_number "${v[up]:-}" && [ "${v[up]}" -ge 1800 ]; then
        put "$i" 12 "stuck" r
        if [ -n "${v[systemd_waits]:-}" ]; then texts="systemd waits for ${v[systemd_waits]}"
        else texts="systemctl list-jobs shows what systemd waits for"; fi
        problem r "its start never finished, so no timer runs (log rotation, apt, cleanups): $texts"
      else
        put "$i" 12 "starting" y; problem y "its start has not finished yet"
      fi ;;
    maintenance) put "$i" 12 "maintenance" r; problem r "systemd is in maintenance (the rescue or emergency target)" ;;
    stopping)    put "$i" 12 "stopping" y; problem y "it is shutting down" ;;
    offline)     put "$i" 12 "-" g ;;
    *)           put "$i" 12 "?" g ;;
  esac
  # temperature
  if is_number "${v[temp_c]:-}"; then
    level_of=""
    [ "${v[temp_c]}" -ge 70 ] && level_of=y
    [ "${v[temp_c]}" -ge 80 ] && level_of=r
    put "$i" 13 "${v[temp_c]}C" "$level_of"
    [ -n "$level_of" ] && problem "$level_of" "temperature is ${v[temp_c]} C"
  else
    put "$i" 13 "-" g
  fi
  # power (Raspberry Pi)
  if [ -z "${v[thr_now]+x}" ]; then
    put "$i" 14 "-" g
  elif [ "${v[thr_now]}" = "?" ]; then
    put "$i" 14 "?" g
  elif [ -n "${v[thr_now]}" ]; then
    put "$i" 14 "now" r
    problem r "power supply, now: ${v[thr_now]//,/, }"
    [ "${v[thr_boot]}" != "${v[thr_now]}" ] && [ -n "${v[thr_boot]}" ] && problem y "power supply, since the boot: ${v[thr_boot]//,/, }"
  elif [ -n "${v[thr_boot]}" ]; then
    put "$i" 14 "since boot" y
    problem y "power supply, since the boot: ${v[thr_boot]//,/, }"
  else
    put "$i" 14 "ok"
  fi
  # NTP
  case "${v[ntp]:-?}" in
    yes) put "$i" 15 "yes" ;;
    no)  put "$i" 15 "no" y; problem y "the clock is not synced (NTP)" ;;
    *)   put "$i" 15 "?" g ;;
  esac
  # the services
  service_cell "$i" 16 "${v[shiny]:-}" "Shiny Server"
  service_cell "$i" 17 "${v[apache]:-}" "Apache"
}

# the cell of a service: running, "-" where it is not installed, red where it stopped
service_cell() {
  case "$3" in
    active)     put "$1" "$2" "running" ;;
    none|"")    put "$1" "$2" "-" g ;;
    activating) put "$1" "$2" "starting" y; problem y "$4 is starting" ;;
    *)          put "$1" "$2" "stopped" r; problem r "$4 is not running ($3)" ;;
  esac
}

# what went wrong with the login, from the exit code and what ssh said
reach_failure() {
  local code err
  code=$(cat "$tmp/$1.code"); err=$(cat "$tmp/$1.err")
  if [ "$code" = 124 ]; then echo "no answer in 90 seconds"
  elif grep -qE "Permission denied|No more authentication methods" <<< "$err"; then echo "asks for a password (setup/ssh_setup_keys.sh sets up the key)"
  elif grep -q "Host key verification failed" <<< "$err"; then echo "not known yet: log in once with ssh to confirm its fingerprint"
  elif [ "$code" = 255 ]; then echo "cannot reach it: $(grep . <<< "$err" | tail -n 1 | tr -d '\r')"
  else echo "no answer from the check (exit code $code)${err:+: $(grep . <<< "$err" | tail -n 1 | tr -d '\r')}"; fi
}

ok_names=(); problem_names=(); warning_names=(); lost_names=()
for i in "${selected[@]}"; do
  if grep -q '^end=1' "$tmp/$i.out"; then
    judge "$i"
    texts=""
    for n in "${!ptexts[@]}"; do texts+="${plevels[$n]}|${ptexts[$n]}"$'\n'; done
    problems_of[$i]=$texts
    if [ ${#ptexts[@]} -eq 0 ]; then
      put "$i" 1 "ok" o; ok_names+=("${names[$i]}"); state_of[$i]=ok
    else
      worst=y; for l in "${plevels[@]}"; do [ "$l" = r ] && worst=r; done
      put "$i" 1 "$(count "${#ptexts[@]}" problem)" "$worst"; state_of[$i]=problems
      if [ "$worst" = r ]; then problem_names+=("${names[$i]}"); else warning_names+=("${names[$i]}"); fi
    fi
  else
    reason=$(reach_failure "$i")
    case "$reason" in
      "asks for a password"*) status="asks password" ;;
      "not known yet"*)       status="unknown host key" ;;
      "no answer in"*)        status="no answer" ;;
      *)                      status="unreachable" ;;
    esac
    put "$i" 0 "${names[$i]}"; put "$i" 1 "$status" r
    problems_of[$i]="r|$reason"$'\n'; lost_names+=("${names[$i]}"); state_of[$i]=lost
  fi
done

# the table: each column as wide as its longest cell; the text is padded first, then colored,
# as the color codes would count as characters. The padding is made of spaces counted in
# characters: printf pads by bytes, which breaks the columns for a name with non-ASCII letters
widths=()
for c in "${!titles[@]}"; do
  widths[c]=${#titles[$c]}
  for i in "${selected[@]}"; do
    [ ${#cells["$i,$c"]} -gt "${widths[$c]}" ] && widths[c]=${#cells["$i,$c"]}
  done
done
last=$((${#titles[@]} - 1))
banner "Machines"
printf '%s' "$grey"
for c in "${!titles[@]}"; do
  where=""; [ "$c" -eq $last ] && where=last
  pad "${titles[$c]}" "${widths[$c]}" "${aligns[$c]}" "$where"
  [ "$c" -lt $last ] && printf '  '
done
printf '%s\n' "$reset"
for i in "${selected[@]}"; do
  for c in "${!titles[@]}"; do
    where=""; [ "$c" -eq $last ] && where=last
    padded=$(pad "${cells["$i,$c"]:-}" "${widths[$c]}" "${aligns[$c]}" "$where")
    color=$(color_of "${level["$i,$c"]:-}")
    if [ -n "$color" ]; then printf '%s%s%s' "$color" "$padded" "$reset"; else printf '%s' "$padded"; fi
    [ "$c" -lt $last ] && printf '  '
  done
  echo
done

# a part for each machine that has problems
for i in "${selected[@]}"; do
  [ "${state_of[$i]}" = ok ] && continue
  echo
  banner "${bold}${names[$i]}${reset}"
  while IFS='|' read -r l text; do
    [ -n "$text" ] && echo "  $(color_of "$l")$text${reset}"
  done <<< "${problems_of[$i]}"
done

echo
banner "${bold}Summary${reset}"
echo "Checked $(count "${#selected[@]}" machine)"
[ ${#ok_names[@]} -gt 0 ] && echo "${green}Healthy: ${ok_names[*]}${reset}"
[ ${#warning_names[@]} -gt 0 ] && echo "${yellow}Warnings on: ${warning_names[*]}${reset}"
[ ${#problem_names[@]} -gt 0 ] && echo "${red}Problems on: ${problem_names[*]}${reset}"
[ ${#lost_names[@]} -gt 0 ] && echo "${red}Could not check: ${lost_names[*]}${reset}"
# red findings and machines that could not be checked make the exit code 1; yellow ones only with --strict
[ ${#problem_names[@]} -eq 0 ] && [ ${#lost_names[@]} -eq 0 ] && { [ "$strict" -eq 0 ] || [ ${#warning_names[@]} -eq 0 ]; }
