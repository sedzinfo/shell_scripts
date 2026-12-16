#!/usr/bin/env bash
# The part of r/r_shiny_deploy_all.sh (and .ps1) that runs on the machine with Shiny Server.
# They send this file there over ssh, packed into the command line, so that machine needs
# no copy of it; it is not run by hand. Lists are written with commas, as the command line
# of Windows changes words in quotes, and - is an empty list. Two steps:
#   state APPS PACKAGES   what the machine has, one fact a line: its name, Shiny Server,
#                         the folder of the apps and whether you can write in it, the
#                         addresses of the apps, which of PACKAGES the apps cannot find, and
#                         the fingerprint of each of APPS copied there before
#   deploy BUNDLE INSTALL PACKAGES TEST APPS APP=FINGERPRINT ...
#                         puts each APP of BUNDLE (a .tar.gz with one folder per app) in the
#                         folder of the apps, in place of the one there; installs PACKAGES
#                         for all users when INSTALL is 1; and, when TEST is 1, opens each of
#                         APPS once to see that it starts
# The exit code is 1 if something failed.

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

# the packages of a list that the apps do not find: Shiny Server runs them as its own user
# (shiny), which sees the libraries of all users, not yours
missing_packages() {
  [ "$1" = - ] && return 0
  env -u R_LIBS R_LIBS_USER=/nonexistent Rscript --no-init-file -e \
    "p <- strsplit('$1', ',')[[1]]; cat(p[!nzchar(vapply(p, function(x) system.file(package = x), ''))])" 2> /dev/null
}

if [ "$step" = state ]; then
  apps=$1; packages=$2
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
  echo "missing $(missing_packages "$packages")"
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

bundle=$1; install=$2; packages=$3; test=$4; apps=$5
shift 5
status=0
failed() { echo "${red}$1${reset}"; status=1; }
# the apps put in place, and those that were not or that do not start
copied=(); bad=()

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

packages_failed=0
if [ "$install" = 1 ] && [ "$packages" != - ]; then
  echo
  banner "${bold}R packages $(words "$packages" | tr '\n' ' ')for all users${reset}"
  release=$(. /etc/os-release 2> /dev/null && echo "${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}")
  # ready built by Posit on a PC, compiled from CRAN's sources on a Pi (as in
  # shiny_server_install.sh)
  repos=https://cloud.r-project.org
  if [ "$(dpkg --print-architecture)" = amd64 ] && [ -n "$release" ] &&
    curl -fsIL --max-time 30 "https://packagemanager.posit.co/cran/__linux__/$release/latest/src/contrib/PACKAGES" > /dev/null 2>&1; then
    repos="https://packagemanager.posit.co/cran/__linux__/$release/latest"
  fi
  # into the library of all users; the user agent tells Posit's package manager which
  # ready-built packages fit this R
  if ! sudo Rscript -e "
    options(repos = c(CRAN = '$repos'), HTTPUserAgent = sprintf('R/%s R (%s)', getRversion(),
      paste(getRversion(), R.version[['platform']], R.version[['arch']], R.version[['os']])))
    packages <- strsplit('$packages', ',')[[1]]
    lib <- '/usr/local/lib/R/site-library'
    dir.create(lib, recursive = TRUE, showWarnings = FALSE)
    install.packages(packages, lib = lib)
    missing <- packages[!nzchar(vapply(packages, function(p) system.file(package = p, lib.loc = lib), ''))]
    if (length(missing)) stop('not installed: ', paste(missing, collapse = ', '))"; then
    failed "Installing the R packages failed; the messages above say why"; packages_failed=1
  fi
fi

if [ "$test" = 1 ] && [ "$apps" != - ] && ! command -v curl > /dev/null; then
  echo "${yellow}curl is missing, so the apps were not opened to see that they start${reset}"
elif [ "$test" = 1 ] && [ "$apps" != - ]; then
  echo
  banner "${bold}Opening each app, as a visitor would (an app may take a minute to start)${reset}"
  tmp=$(mktemp -d)
  # all at once: each starts its own R
  for app in $(words "$apps"); do
    [ -d "$site/$app" ] || continue
    curl -s -o /dev/null -w '%{http_code}' --max-time 300 "http://127.0.0.1:$port/$app/" > "$tmp/$app" 2> /dev/null &
  done
  wait
  for app in $(words "$apps"); do
    [ -f "$tmp/$app" ] || continue
    code=$(cat "$tmp/$app")
    if [ "$code" = 200 ]; then
      echo "  ${green}starts${reset}   $app"
    else
      failed "  does not start ($([ "$code" = 000 ] && echo "no answer in 5 minutes" || echo "HTTP $code")): $app"
      [[ " ${bad[*]} " == *" $app "* ]] || bad+=("$app")
      # the end of its newest log, which says why
      log=$(ls -t "$log_dir/$app"-shiny-*.log 2> /dev/null | head -n 1)
      if [ -n "$log" ] && [ -r "$log" ]; then
        tail -n 12 "$log" | sed 's/^/      /'
      else
        echo "      its log is in $log_dir ($app-shiny-*.log)"
      fi
    fi
  done
  rm -rf "$tmp"
fi

echo
banner "${bold}Summary${reset}"
[ ${#bad[@]} -gt 0 ] && echo "${red}Failed: ${bad[*]}${reset}"
[ $packages_failed -eq 1 ] && echo "${red}R packages could not be installed${reset}"
[ $status -ne 0 ] && echo
good=0
for app in "${copied[@]}"; do
  [[ " ${bad[*]} " == *" $app "* ]] || good=$((good + 1))
done
# nothing was done for the ones that did not change
totals apps $good ${#bad[@]} $(($(words "$apps" | wc -w) - good - ${#bad[@]}))
exit $status
