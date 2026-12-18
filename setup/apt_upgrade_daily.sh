#!/usr/bin/env bash
# Makes this Linux machine update itself every night, as
# sudo apt update && sudo apt dist-upgrade -y && sudo apt autoremove -y would: a systemd timer,
# apt-dist-upgrade.timer, runs them as root at 04:00, at a random moment in the hour after. A
# machine that was off then runs them within an hour of starting. The runs ask nothing: a
# configuration file you changed is kept (the package's new one is put next to it, ending in
# .dpkg-dist), and other questions get their default answer. They do not restart the machine.
# A run that failed is a failed unit, which ssh_health_all.sh shows; what the runs printed:
# journalctl -u apt-dist-upgrade. A release whose support ended, whose packages come only from
# archive.debian.org or old-releases.ubuntu.com, gets no updates, so it gets no timer either:
# the script says so and changes nothing. It shows what it would change and asks first. On every
# machine of ~/.ssh/machines.txt, from this computer (each machine asks, and so does sudo where
# it needs a password):
#   ssh_run_all.sh --script setup/apt_upgrade_daily.sh
#   ssh_run_all.sh --script setup/apt_upgrade_daily.sh --remove
# On the machine itself:
#   setup/apt_upgrade_daily.sh            puts the timer in, or the version of this script
#   setup/apt_upgrade_daily.sh --remove   takes it away
#   setup/apt_upgrade_daily.sh --check    only shows what it would change
#   setup/apt_upgrade_daily.sh --yes      without asking first
# For Linux with apt and systemd (Raspberry Pi OS, Debian, Ubuntu, Linux Mint). The exit code
# is 1 if the timer could not be put in or taken away, cannot start, or its last run failed.

remove=0; check=0; yes=0
for arg in "$@"; do
  case "$arg" in
    --remove)  remove=1 ;;
    --check)   check=1 ;;
    --yes)     yes=1 ;;
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    *)         echo "Unknown option: $arg (see --help)"; exit 1 ;;
  esac
done

# The machine has no copy of lib/helpers.sh when ssh_run_all.sh sends this script there, so
# it has its own colors and question
if [ -t 1 ]; then
  red=$'\e[31m'; green=$'\e[32m'; yellow=$'\e[33m'; reset=$'\e[0m'
else
  red=''; green=''; yellow=''; reset=''
fi
yes_no() {
  local answer
  read -r -p "$1 [y/N]: " answer
  [[ "$answer" =~ ^[Yy]([Ee][Ss])?$ ]]
}

if [ "$(uname -s)" != Linux ] || ! command -v apt-get > /dev/null || [ ! -d /run/systemd/system ]; then
  echo "This is for Linux machines with apt and systemd (Raspberry Pi OS, Debian, Ubuntu, Linux Mint)."
  echo "To set up such a machine from here: ssh_run_all.sh --script setup/apt_upgrade_daily.sh"
  exit 1
fi

name=apt-dist-upgrade
units=/etc/systemd/system
# when the runs start; each one at a random moment in the hour after
at=04:00

# The commands the timer runs, as root. DEBIAN_FRONTEND gives the questions their default
# answer, and dpkg keeps a configuration file you changed (confold) unless you left it as it
# was (confdef). The first command finishes an upgrade that stopped halfway, such as at a
# power cut; the - before it lets the run go on when it fails, as it does while another apt
# runs, for which apt-get then waits up to half an hour. apt-get deletes what it downloaded
# once it is installed, as apt does
service_text="[Unit]
Description=apt update, dist-upgrade and autoremove (shell_scripts: setup/apt_upgrade_daily.sh)
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
Environment=DEBIAN_FRONTEND=noninteractive
ExecStart=-/usr/bin/dpkg --force-confdef --force-confold --configure -a
ExecStart=/usr/bin/apt-get -q -o DPkg::Lock::Timeout=1800 update
ExecStart=/usr/bin/apt-get -q -y -o DPkg::Lock::Timeout=1800 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold -o APT::Keep-Downloaded-Packages=false dist-upgrade
ExecStart=/usr/bin/apt-get -q -y -o DPkg::Lock::Timeout=1800 autoremove"

# Persistent: a machine that was off at the time runs it when it starts (also within the hour)
timer_text="[Unit]
Description=apt update, dist-upgrade and autoremove every day at $at (shell_scripts: setup/apt_upgrade_daily.sh)

[Timer]
OnCalendar=*-*-* $at
RandomizedDelaySec=1h
Persistent=true

[Install]
WantedBy=timers.target"

# A release whose support ended moves to one of these archives, where it gets no more updates
archives="archive.debian.org old-releases.ubuntu.com"
# the sites apt takes the packages from, one per line
sites() {
  # shellcheck disable=SC2016 # $(SITE) is for apt-get, not for the shell
  apt-get indextargets --format '$(SITE)' 2> /dev/null | sort -u
}
# whether every site is such an archive, so that a nightly upgrade could never find anything
no_more_updates() {
  local site host archived=1
  while IFS= read -r site; do
    [ -z "$site" ] && continue
    host=${site#*://}; host=${host%%/*}; host=${host##*@}; host=${host%%:*}
    [[ " $archives " == *" $host "* ]] || return 1
    archived=0
  done <<< "$(sites)"
  return $archived
}

# the text a unit file of the timer should have
text_of() {
  if [ "$1" = "$name.timer" ]; then printf '%s' "$timer_text"; else printf '%s' "$service_text"; fi
}
# whether a unit file has the text it should have
same_file() { [ -f "$units/$1" ] && [ "$(cat "$units/$1")" = "$(text_of "$1")" ]; }
enabled() { [ "$(systemctl is-enabled "$name.timer" 2> /dev/null)" = enabled ]; }
running() { [ "$(systemctl show -p ActiveState --value "$name.timer" 2> /dev/null)" = active ]; }
next_run() {
  local when
  when=$(systemctl show -p NextElapseUSecRealtime --value "$name.timer" 2> /dev/null)
  printf '%s' "${when:-none}"
}
# says so when the last run failed, and is then true
last_failed() {
  systemctl is-failed -q "$name.service" || return 1
  echo "${red}The last run failed: journalctl -u $name says why${reset}"
}
# the question, unless --yes answered it; without a terminal nothing can be asked
ask() {
  [ $yes -eq 1 ] && return 0
  if [ ! -t 0 ]; then
    echo "Not a terminal, so nothing can be asked: add --yes"; exit 1
  fi
  yes_no "$1" || { echo "Nothing was changed"; exit 0; }
}
# root runs the commands that change the machine, anyone else through sudo, which asks for
# the password where it needs one (sudo true, as sudo -v asks for it on Raspberry Pi OS even
# when no password is needed)
as_root=()
become_root() {
  [ "$(id -u)" -eq 0 ] && return 0
  as_root=(sudo)
  if ! sudo true; then
    echo "${red}sudo is needed, to change the timers in $units${reset}"; exit 1
  fi
}

# what is here now: none, same (as this version makes it, on and running) or different
state=none
if [ -e "$units/$name.timer" ] || [ -e "$units/$name.service" ]; then
  state=different
  same_file "$name.service" && same_file "$name.timer" && enabled && running && state=same
fi

if [ $remove -eq 1 ]; then
  if [ $state = none ]; then
    echo "Not here: nothing to take away"; exit 0
  fi
  echo "Here: $name.timer, next run: $(next_run)"
  [ $check -eq 1 ] && { echo "Would take it away"; exit 0; }
  ask "Take it away?"
  become_root
  # the timer stops; an upgrade that is running goes on to its end. Its record of the last run
  # goes too, and so does a failed last run, which ssh_health_all.sh would still show
  "${as_root[@]}" systemctl --no-block disable -q --now "$name.timer" 2> /dev/null
  if ! "${as_root[@]}" rm -f "$units/$name.timer" "$units/$name.service" "/var/lib/systemd/timers/stamp-$name.timer" ||
    ! "${as_root[@]}" systemctl daemon-reload; then
    echo "${red}Could not take the timer away${reset}"; exit 1
  fi
  "${as_root[@]}" systemctl reset-failed "$name.service" 2> /dev/null
  echo "${green}Taken away: this machine no longer updates itself${reset}"
  exit 0
fi

# a release whose support ended: a timer would find nothing
if no_more_updates; then
  release=$(. /etc/os-release 2> /dev/null && echo "$PRETTY_NAME")
  echo "${yellow}${release:-This release} gets no more updates:${reset} its packages come only from"
  echo "$(sites | tr '\n' ' ' | sed 's/ $//; s/ /, /g'),"
  echo "where releases go when their support ends. A nightly upgrade would find nothing, so"
  echo "nothing was changed. A newer release of the system would get updates again."
  [ $state != none ] && echo "The timer that is here finds nothing either: --remove takes it away"
  exit 0
fi

case $state in
  same)
    echo "Already here, unchanged. Next run: $(next_run)"
    last_failed && exit 1
    exit 0 ;;
  none)
    echo "Not here yet: $name.timer would run apt update, dist-upgrade and autoremove as root"
    echo "every day at $at, or in the hour after" ;;
  different)
    echo "Here, but not as this version of the script makes it:"
    # what differs: the unit files, and whether the timer is on and running
    for unit in "$name.service" "$name.timer"; do
      if [ ! -f "$units/$unit" ]; then
        echo "  $units/$unit is missing"
      elif ! same_file "$unit"; then
        diff -u --label "$units/$unit (here)" --label "(this version)" "$units/$unit" <(text_of "$unit"; echo) | sed 's/^/  /'
      fi
    done
    enabled || echo "  the timer is not on at every start"
    running || echo "  the timer is not running" ;;
esac
if [ $check -eq 1 ]; then
  if [ $state = none ]; then echo "Would put it in"; else echo "Would change it"; fi
  last_failed && exit 1
  exit 0
fi
if [ $state = none ]; then ask "Put it in?"; else ask "Change it?"; fi
become_root

# writes the unit files that differ from what they should be, and then reloads systemd
changed=0
for unit in "$name.service" "$name.timer"; do
  same_file "$unit" && continue
  { text_of "$unit"; echo; } | "${as_root[@]}" tee "$units/$unit" > /dev/null ||
    { echo "${red}Could not write $units/$unit${reset}"; exit 1; }
  changed=1
done
# on at every start, and from now; a timer whose files changed starts again, to follow them.
# Without waiting for it (--no-block): a timer waits for the machine's start to finish, which
# on a machine that is stuck in its start would be forever. --no-reload: enable would reload
# systemd, which picks a new random moment for the next run
if [ $changed -eq 1 ]; then
  "${as_root[@]}" systemctl daemon-reload && "${as_root[@]}" systemctl --no-reload enable -q "$name.timer" &&
    "${as_root[@]}" systemctl --no-block restart "$name.timer"
else
  "${as_root[@]}" systemctl --no-reload enable -q "$name.timer" &&
    "${as_root[@]}" systemctl --no-block start "$name.timer"
fi || { echo "${red}Could not start the timer${reset}"; exit 1; }
for _ in 1 2 3 4 5 6 7 8 9 10; do
  running && break
  sleep 0.5
done
if ! running; then
  echo "${red}The timer is in, but cannot start: no timer runs here until systemd finishes starting"
  echo "the machine, which waits for: $(systemctl list-jobs --no-legend 2> /dev/null |
    awk '$4 == "running" {printf "%s ", $2}')(systemctl list-jobs shows them all)${reset}"
  exit 1
fi
if [ $state = none ]; then echo "${green}Put in.${reset} Next run: $(next_run)"; else echo "${green}Changed.${reset} Next run: $(next_run)"; fi
last_failed && exit 1
exit 0
