#!/usr/bin/env bash
# The part of r/r_shiny_deploy_all.sh (and .ps1) that runs on the machine with Shiny Server.
# They send this file there over ssh, packed into the command line, so that machine needs
# no copy of it; it is not run by hand. Lists are written with commas, as the command line
# of Windows changes words in quotes, and - is an empty list. Two steps:
#   state APPS PROGRAMS   what the machine has, one fact a line: its name, Shiny Server,
#                         the folder of the apps and whether you can write in it, the
#                         addresses of the apps, the path of each of PROGRAMS as the apps
#                         find it (- for none), and the fingerprint of each of APPS copied
#                         there before
#   deploy BUNDLE TEST APPS [APP=FINGERPRINT ...]
#                         puts each APP of BUNDLE (a .tar.gz with one folder per app) in the
#                         folder of the apps, in place of the one there; and, when TEST is 1,
#                         opens each of APPS once to see that it starts. When TEST is only,
#                         BUNDLE is - and nothing is copied: it only opens each of APPS there
# The R packages the apps need are checked by lib/r_dependencies_server.sh --list. The exit
# code is 1 if something failed.

if [ -t 1 ]; then
  red=$'\e[31m'; yellow=$'\e[33m'; green=$'\e[32m'; grey=$'\e[90m'; bold=$'\e[1m'; reset=$'\e[0m'
else
  red=''; yellow=''; green=''; grey=''; bold=''; reset=''
fi
# a title with a line of # above it, as banner in lib/helpers.sh, which that machine has no
# copy of
banner() { printf '#%.0s' {1..80}; printf '\n%s\n' "$1"; }
# the table at the end, as number and totals in lib/helpers.sh
number() {
  if [ "$1" -gt 0 ]; then printf '%s%*d%s' "$3" "$2" "$1" "$reset"; else printf '%*d' "$2" "$1"; fi
}
totals() {  # apps, succeeded, failed, nothing done
  printf '  %s%s   succeeded   failed   nothing done%s\n' "$grey" "$1" "$reset"
  printf '  %*d   %s   %s   %12d\n' ${#1} $(($2 + $3 + $4)) "$(number "$2" 9 "$green")" "$(number "$3" 6 "$red")" "$4"
}

step=$1
shift
# a list written with commas, as words
words() { [ "$1" = - ] || printf '%s\n' "${1//,/ }"; }

conf=/etc/shiny-server/shiny-server.conf
# the first value of a setting of Shiny Server (listen 3838; site_dir /srv/shiny-server;)
setting() { awk -v key="$1" '$1 == key {sub(/;.*/, "", $2); print $2; exit}' "$conf" 2> /dev/null; }
site=$(setting site_dir); site=${site:-/srv/shiny-server}
port=$(setting listen); port=${port:-3838}
log_dir=$(setting log_dir); log_dir=${log_dir:-/var/log/shiny-server}

if [ "$step" = state ]; then
  apps=$1; programs=$2
  echo "host $(hostname)"
  if [ ! -f "$conf" ] || ! command -v Rscript > /dev/null; then
    echo "error Shiny Server or R is not installed on $(hostname): setup/shiny_server_install.sh installs them"
    exit 1
  fi
  if [ ! -d "$site" ]; then
    echo "error The folder of the apps, $site (site_dir in $conf), does not exist on $(hostname)"
    exit 1
  fi
  # shellcheck disable=SC2016 # ${Version} is dpkg-query's, not the shell's
  echo "server $(dpkg-query -W -f='${Version}' shiny-server 2> /dev/null || echo -)" \
    "$(systemctl is-active shiny-server 2> /dev/null || echo unknown)"
  echo "site $site"
  echo "writable $([ -w "$site" ] && echo 1 || echo 0)"
  # where the apps are: the address on the tailnet when Tailscale is there, otherwise the
  # first one of the machine; without the port when a web server (Apache, nginx) in front
  # passes port 80 on to Shiny Server
  address=$(tailscale ip -4 2> /dev/null | head -n 1)
  [ -z "$address" ] && address=$(hostname -I 2> /dev/null | awk '{print $1}')
  address=${address:-$(hostname)}
  url="http://$address:$port/"
  if command -v curl > /dev/null &&
    curl -fsI --max-time 5 http://127.0.0.1/ 2> /dev/null | grep -qi '^x-powered-by: *shiny server'; then
    url="http://$address/"
  fi
  echo "url $url"
  # the address on the internet, when Tailscale Funnel passes it on
  public=$(tailscale funnel status 2> /dev/null | awk '/\(Funnel on\)/ {print $1; exit}')
  [ -n "$public" ] && echo "public ${public%/}/"
  # each program the apps name in SystemRequirements: where they find it, on the PATH that
  # systemd gives services such as Shiny Server (not yours), or - when they do not
  for program in $(words "$programs"); do
    echo "program $program $(PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin command -v "$program" || echo -)"
  done
  # each app: missing, none (a folder this script did not copy) or the fingerprint it wrote
  for app in $(words "$apps"); do
    if [ ! -d "$site/$app" ]; then
      echo "app $app missing"
    elif [ -f "$site/$app/.deploy_hash" ]; then
      echo "app $app $(head -n 1 "$site/$app/.deploy_hash")"
    else
      echo "app $app none"
    fi
  done
  exit 0
fi

if [ "$step" != deploy ]; then
  echo "Unknown step: $step"; exit 1
fi

bundle=$1; test=$2; apps=$3
shift 3
case "$test" in
  0|1|only) ;;
  *) echo "Unknown TEST: $test (0, 1 or only)"; [ "$bundle" = - ] || rm -f "$bundle"; exit 1 ;;
esac
status=0
failed() { echo "${red}$1${reset}"; status=1; }
# the apps put in place, those that were not or that do not start, and those that start
copied=(); bad=(); started=()

# sudo where you cannot write in the folder of the apps (/srv/shiny-server belongs to root)
run=()
if [ "$bundle" != - ] && [ ! -w "$site" ]; then
  run=(sudo)
  # sudo asks for the password here, once, where it needs one
  sudo true || { echo "${red}sudo did not run, so nothing was copied${reset}"; rm -f "$bundle"; exit 1; }
fi
staging=""
cleanup() {
  [ -n "$staging" ] && "${run[@]}" rm -rf "$staging"
  [ "$bundle" != - ] && rm -f "$bundle"
}
trap cleanup EXIT

if [ "$bundle" != - ]; then
  # unpacked next to the apps, so that each one takes the place of the old one at once (mv)
  staging="$site/.r_shiny_deploy.$$"
  if ! "${run[@]}" mkdir "$staging" ||
    ! "${run[@]}" tar -xzf "$bundle" -C "$staging" --no-same-owner ||
    ! "${run[@]}" chmod -R u+rwX,go+rX,go-w "$staging"; then
    echo "${red}The apps could not be unpacked in $site; nothing was copied${reset}"; exit 1
  fi
  for pair in "$@"; do
    app=${pair%%=*}
    # each app once, and only a folder of the apps itself (the scripts that send this check it
    # too): the second copy of an app would go inside the first. A wrong name is not one of
    # the apps, so it is not counted among them at the end
    [[ " ${copied[*]} ${bad[*]} " == *" $app "* ]] && continue
    case "$app" in
      ""|.*|*/*) failed "  $app: not the name of an app"; continue ;;
    esac
    # its fingerprint, for the next time; and restart.txt, which tells Shiny Server to start
    # the new app for new visitors instead of the old one still running
    printf '%s\n' "${pair#*=}" | "${run[@]}" tee "$staging/$app/.deploy_hash" > /dev/null
    "${run[@]}" touch "$staging/$app/restart.txt"
    if [ -e "$site/$app" ] && ! "${run[@]}" mv "$site/$app" "$staging/$app.old"; then
      failed "  $app: the old folder could not be moved away, so it stays"; bad+=("$app"); continue
    fi
    if "${run[@]}" mv "$staging/$app" "$site/$app"; then
      echo "  copied   $app"; copied+=("$app")
    else
      failed "  $app: could not be put in $site"; bad+=("$app")
      # the old one back
      [ -e "$staging/$app.old" ] && "${run[@]}" mv "$staging/$app.old" "$site/$app"
    fi
  done
fi

if [ "$test" != 0 ] && [ "$apps" != - ] && ! command -v curl > /dev/null; then
  # only a warning after a copy; a failure when opening the apps is all there is to do
  if [ "$test" = only ]; then
    failed "curl is missing, so the apps were not opened to see that they start"
  else
    echo "${yellow}curl is missing, so the apps were not opened to see that they start${reset}"
  fi
elif [ "$test" != 0 ] && [ "$apps" != - ]; then
  echo
  banner "${bold}Opening each app, as a visitor would (an app may take a minute to start)${reset}"
  tmp=$(mktemp -d)
  mkdir "$tmp/http" "$tmp/curl"
  # the logs written after this file are those of the test. It is dated 2 seconds back, as
  # some file systems keep the time of a file in whole seconds
  touch -d '2 seconds ago' "$tmp/start" 2> /dev/null || touch "$tmp/start"
  # all at once: each starts its own R. Where no HTTP code came back, the exit code of curl
  # says why: 7, nothing answers on the port; 28, no answer in time
  for app in $(words "$apps"); do
    [ -d "$site/$app" ] || continue
    {
      curl -s -o /dev/null -w '%{http_code}' --max-time 300 "http://127.0.0.1:$port/$app/" > "$tmp/http/$app" 2> /dev/null
      echo $? > "$tmp/curl/$app"
    } &
  done
  wait
  for app in $(words "$apps"); do
    if [ ! -f "$tmp/http/$app" ]; then
      # when opening the apps is all there is to do, each app asked for gets a line
      [ "$test" = only ] && echo "  ${grey}not there${reset}   $app"
      continue
    fi
    code=$(cat "$tmp/http/$app")
    if [ "$code" = 200 ]; then
      echo "  ${green}starts${reset}   $app"; started+=("$app")
      continue
    fi
    curl_code=$(cat "$tmp/curl/$app" 2> /dev/null)
    case "$curl_code" in
      0)  why="HTTP $code" ;;
      7)  why="nothing answers on port $port" ;;
      28) why="no answer in 5 minutes" ;;
      *)  why="no answer, curl exit code $curl_code" ;;
    esac
    failed "  does not start ($why): $app"
    [[ " ${bad[*]} " == *" $app "* ]] || bad+=("$app")
    # shows the end of the log it wrote during the test, which says why. The logs belong to
    # the user shiny: where you cannot read one, sudo reads it if it asks no password there
    # (or was given it for the copy)
    log=$(ls -t "$log_dir/$app"-shiny-*.log 2> /dev/null | head -n 1)
    [ -n "$log" ] && [ ! "$log" -nt "$tmp/start" ] && log=""
    text=""; read_log=0
    if [ -n "$log" ] && [ -r "$log" ]; then
      text=$(tail -n 12 "$log"); read_log=1
    elif [ -n "$log" ] && text=$(sudo -n tail -n 12 "$log" 2> /dev/null); then
      read_log=1
    fi
    if [ -n "$text" ]; then
      printf '%s\n' "$text" | sed 's/^/      /'
    elif [ $read_log -eq 1 ]; then
      echo "      its log is empty so far: $log"
    elif [ -n "$log" ]; then
      echo "      its log needs sudo: sudo tail -n 12 $log"
    elif [ -r "$log_dir" ]; then
      echo "      it wrote no log during the test (the logs are in $log_dir)"
    else
      echo "      its log is in $log_dir ($app-shiny-*.log)"
    fi
  done
  rm -rf "$tmp"
fi

echo
banner "${bold}Summary${reset}"
[ ${#bad[@]} -gt 0 ] && { echo "${red}Failed: ${bad[*]}${reset}"; echo; }
if [ "$test" = only ]; then
  # the apps that start succeeded; nothing was done for those that are not there
  good=${#started[@]}
else
  # the apps put in place succeeded; nothing was done for the ones that did not change
  good=0
  for app in "${copied[@]}"; do
    [[ " ${bad[*]} " == *" $app "* ]] || good=$((good + 1))
  done
fi
totals apps $good ${#bad[@]} $(($(words "$apps" | wc -w) - good - ${#bad[@]}))
exit $status
