#!/usr/bin/env bash
# Copies the Shiny apps of ~/GitHub to a machine with Shiny Server, over ssh. An app is a
# folder with app.R: the golem apps, which are R packages, and the launcher, a page that
# lists the apps of the machine. Each goes into the folder Shiny Server serves its apps from
# (site_dir in its settings), as a folder of its own name: golemirt is then at
# http://<machine>/golemirt/. It copies only what the app runs from (app.R, DESCRIPTION,
# NAMESPACE, R/, inst/, data/, www/), without the files git ignores, such as .Renviron and
# its secrets. It first shows which apps are new or changed there and which R packages they
# need that the machine does not have, and asks before copying (and before installing those
# packages). An app that has not changed is not copied again. At the end it opens each app
# on the machine to see that it starts.
#   r_shiny_deploy_all.sh dimitrios@myhost.example.com -p 5000   every app, to that machine
#   r_shiny_deploy_all.sh --only golemirt,golemcat pi@192.168.2.17   only these apps
#   r_shiny_deploy_all.sh --check pi@192.168.2.17     only shows what it would copy
#   r_shiny_deploy_all.sh --yes pi@192.168.2.17       copies (and installs) without asking
#   r_shiny_deploy_all.sh --no-test pi@192.168.2.17   does not open the apps at the end
# Another folder than ~/GitHub: ROOT=~/Projects r_shiny_deploy_all.sh pi@192.168.2.17
# The machine is written as after ssh (a line of ~/.ssh/machines.txt works), or as
# user@host:port; the options come before it. setup/shiny_server_install.sh installs Shiny
# Server there. It logs in three times (to look, to copy, to put the apps in place), and once
# more to install packages, so use a key (setup/ssh_setup_keys.sh) to type no password. The
# packages are installed as r_install_dependencies_all.sh does, with the system packages (apt)
# they need. Needs ssh, scp, tar and git. The exit code is 1 if an app could not be copied or
# does not start, or a package could not be installed.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1
server_part="$(dirname "${BASH_SOURCE[0]}")/../lib/shiny_deploy_server.sh"
packages_part="$(dirname "${BASH_SOURCE[0]}")/../lib/r_dependencies_server.sh"
for part in "$server_part" "$packages_part"; do
  [ -f "$part" ] || { echo "lib/${part##*/} is missing next to this script"; exit 1; }
done

root="${ROOT:-$HOME/GitHub}"; check=0; yes=0; test=1; only=""; next=""; machine_words=()
# the options come first; from the first other word on, everything is the machine
while [ $# -gt 0 ]; do
  if [ ${#machine_words[@]} -gt 0 ]; then
    machine_words+=("$1"); shift; continue
  fi
  if [ -n "$next" ]; then
    printf -v "$next" '%s' "$1"; next=""; shift; continue
  fi
  case "$1" in
    --check)   check=1 ;;
    --yes)     yes=1 ;;
    --no-test) test=0 ;;
    --only)    next=only ;;
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    --)        shift; machine_words+=("$@"); break ;;
    -*)        echo "Unknown option: $1 (see --help)"; exit 1 ;;
    *)         machine_words+=("$1") ;;
  esac
  shift
done
if [ -n "$next" ]; then
  echo "--only needs the apps, such as --only golemirt,golemcat"; exit 1
fi
if [ ${#machine_words[@]} -eq 0 ]; then
  echo "Which machine? For example: r_shiny_deploy_all.sh pi@192.168.2.17 (see --help)"; exit 1
fi

check_packages 'ssh:openssh-client:logs in to the machine' 'scp:openssh-client:copies the apps' \
  'git:git:lists the files of each app'
for program in ssh scp tar git; do
  command -v "$program" > /dev/null || { echo "$program is needed"; exit 1; }
done

ask_folder
root=$(cd "$root" && pwd)

if ! parse_machine "${machine_words[*]}"; then
  echo "Which machine? For example: r_shiny_deploy_all.sh pi@192.168.2.17 (see --help)"; exit 1
fi
# the same for scp, which writes the port as -P and the user only before the @, and has no
# use for the other settings
scp_args=(); scp_destination=$destination
for ((i = 0; i < ${#login_args[@]}; i++)); do
  case "${login_args[$i]}" in
    -p)          scp_args+=(-P "${login_args[$((i + 1))]}"); i=$((i + 1)) ;;
    -p*)         scp_args+=(-P "${login_args[$i]#-p}") ;;
    -l)          scp_destination="${login_args[$((i + 1))]}@${destination#*@}"; i=$((i + 1)) ;;
    -[iJoFc])    scp_args+=("${login_args[$i]}" "${login_args[$((i + 1))]}"); i=$((i + 1)) ;;
    -[iJoFc]?*|-4|-6) scp_args+=("${login_args[$i]}") ;;
    -?)          i=$((i + 1)) ;;
  esac
done

# the apps: the folders with app.R, or the ones of --only
apps=()
# sorted as bytes are (LC_ALL=C), as the .ps1 sorts them: sedzinfo before sedzinfo.github.io.
# A name with a space or a comma is left out: the list sent to the machine is written with
# commas, and split there at spaces too
while IFS= read -r name; do
  case "$name" in
    *[[:space:],]*) ;;
    *)              apps+=("$name") ;;
  esac
done < <(for dir in "$root"/*; do [ -f "$dir/app.R" ] && basename "$dir"; done | LC_ALL=C sort)
if [ -n "$only" ]; then
  wanted_apps=()
  IFS=, read -r -a names <<< "$only"
  for name in "${names[@]}"; do
    # without the spaces around it, and the / that Tab puts after a folder
    name=$(printf '%s' "$name" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//; s|[/\\]*$||')
    [ -z "$name" ] && continue
    # a folder of $root itself: not a path, and not a hidden folder
    case "$name" in
      .*|*/*|*\\*|*[[:space:]]*) app_file="" ;;
      *)                         app_file="$root/$name/app.R" ;;
    esac
    if [ -z "$app_file" ] || [ ! -f "$app_file" ]; then
      echo "Not an app of $root (a folder with app.R): $name"; exit 1
    fi
    # once, even if named twice: the machine would put the second copy inside the first
    [[ " ${wanted_apps[*]} " == *" $name "* ]] || wanted_apps+=("$name")
  done
  apps=("${wanted_apps[@]}")
fi
if [ ${#apps[@]} -eq 0 ]; then
  echo "No apps in $root (folders with app.R)"; exit 1
fi

# the files an app runs from, as paths inside its folder, one per line and sorted: those of
# app.R, DESCRIPTION, NAMESPACE, R/, inst/, data/ and www/ that git does not ignore (all of
# them outside a git repository), without the ones deleted but not yet committed
parts=(app.R DESCRIPTION NAMESPACE R inst data www)
app_files() {
  (
    cd "$root/$1" || exit 1
    if git rev-parse --git-dir > /dev/null 2>&1; then
      git -c core.quotePath=false ls-files -co --exclude-standard -- "${parts[@]}"
    else
      find "${parts[@]}" -type f 2> /dev/null
    fi | tr -d '\r' | LC_ALL=C sort -u | while IFS= read -r file; do
      [ -f "$file" ] && printf '%s\n' "$file"
    done
  )
}
# the fingerprint of an app: the SHA-256 of the lines "<SHA-256 of a file>  <its path>" of
# its files, so that the machine can tell whether the app changed since it was copied
fingerprint() {
  # one sha256sum for all of them; on Windows it marks each file as binary (hash *path)
  app_files "$1" | (cd "$root/$1" && xargs -r -d '\n' sha256sum) |
    sed 's/^\([0-9a-f]\{64\}\) [ *]/\1  /' | sha256sum | cut -c1-64
}
# the R packages an app (its folder) needs. A golem app: pkgload, which its app.R loads it
# with, and the packages its DESCRIPTION names in Imports and Depends, without R and the
# versions. An app without a DESCRIPTION, such as the launcher: shiny, and the packages that
# its app.R and the .R files of its R/ load with library() or require(), comments left out.
# A call with character.only = TRUE names a variable, not a package, so it is skipped
needs() {
  if [ -f "$1/DESCRIPTION" ]; then
    echo pkgload
    tr -d '\r' < "$1/DESCRIPTION" | awk '/^[^ \t]/ {f = ($0 ~ /^(Imports|Depends):/)} f {sub(/^(Imports|Depends):/, ""); print}' |
      tr ',' '\n' | sed 's/(.*//; s/[[:space:]]//g' | grep -E '^[A-Za-z][A-Za-z0-9.]*$' | grep -vx R
  else
    {
      echo shiny
      for file in "$1/app.R" "$1"/R/*.[Rr]; do
        # each file from a new line, even if its last line has no line break
        [ -f "$file" ] && { tr -d '\r' < "$file"; echo; }
      done |
        sed -E 's/#.*//; s/(library|require)\([^)]*character\.only[[:space:]]*=[[:space:]]*T[^)]*\)//g; s/(library|require)\([[:space:]]*package[[:space:]]*=/\1(/g' |
        LC_ALL=C grep -oE '(^|[^A-Za-z0-9._])(library|require)\([^A-Za-z)]*[A-Za-z][A-Za-z0-9.]*[^A-Za-z0-9._=(),]*[,)]' |
        sed -E 's/^.*(library|require)\([^A-Za-z)]*//; s/[^A-Za-z0-9.].*$//'
    } | LC_ALL=C sort -u
  fi
}

declare -A hash needed_by
for app in "${apps[@]}"; do
  hash[$app]=$(fingerprint "$app")
  for package in $(needs "$root/$app"); do
    needed_by[$package]="${needed_by[$package]:+${needed_by[$package]}, }$app"
  done
done
apps_list=$(IFS=,; echo "${apps[*]}")
packages_list=$(printf '%s\n' "${!needed_by[@]}" | LC_ALL=C sort | paste -sd, -)

# What the machine has
state=$(run_there "$server_part" state "$apps_list" "$packages_list" < /dev/null)
code=$?
if [ $code -eq 255 ]; then
  echo "${red}ssh could not log in to ${machine_words[*]}, or lost the connection${reset}"; exit 1
fi
value() { awk -v key="$1" '$1 == key {sub(/^[^ ]+ ?/, ""); print; exit}' <<< "$state"; }
host=$(value host)
if grep -q '^error ' <<< "$state"; then
  echo "${red}$(value error)${reset}"; exit 1
fi
site=$(value site)
if [ $code -ne 0 ] || [ -z "$site" ]; then
  echo "${red}Could not find out what ${machine_words[*]} has:${reset}"; printf '%s\n' "$state"; exit 1
fi
read -r server running <<< "$(value server)"
url=$(value url); public=$(value public)
read -r -a missing <<< "$(value missing)"

# the machine is the title of what follows
banner "${bold}${host}${reset}: Shiny Server $server ($running), apps in $site$([ "$(value writable)" = 1 ] || echo ", copied with sudo")"
to_copy=()
for app in "${apps[@]}"; do
  there_hash=$(awk -v app="$app" '$1 == "app" && $2 == app {print $3; exit}' <<< "$state")
  note=""
  [ -f "$root/$app/.Renviron" ] && note=" ${yellow}(its .Renviron is not copied)${reset}"
  case "$there_hash" in
    "${hash[$app]}") printf '  %-20s %s\n' "$app" "${grey}unchanged${reset}" ;;
    missing)         printf '  %-20s %s\n' "$app" "${green}new${reset}$note"; to_copy+=("$app") ;;
    none)            printf '  %-20s %s\n' "$app" "${yellow}replaces a folder of that name that this script did not copy${reset}$note"; to_copy+=("$app") ;;
    *)               printf '  %-20s %s\n' "$app" "changed$note"; to_copy+=("$app") ;;
  esac
done
if [ ${#missing[@]} -gt 0 ]; then
  echo "R packages the apps need that are not installed for all users there (the apps run as the user shiny):"
  for package in "${missing[@]}"; do
    printf '  %-20s %s\n' "$package" "${needed_by[$package]}"
  done
fi
echo "Each app is at ${url}<app>/${public:+ and ${public}<app>/}"

would=""; [ $check -eq 1 ] && would="would copy"
if [ ${#to_copy[@]} -eq 0 ] && [ ${#missing[@]} -eq 0 ]; then
  echo "${green}Nothing to copy: the apps there are the same as here${reset}"
  echo
  banner "${bold}Summary${reset}"
  totals apps 0 0 ${#apps[@]} "$would"
  exit 0
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
bundle=-
if [ ${#to_copy[@]} -gt 0 ]; then
  # one .tar.gz with a folder per app
  for app in "${to_copy[@]}"; do
    app_files "$app" | sed "s|^|$app/|"
  done > "$tmp/files"
  if ! tar -czf "$tmp/apps.tar.gz" -C "$root" -T "$tmp/files"; then
    echo "${red}The apps could not be packed${reset}"; exit 1
  fi
  bundle="$tmp/apps.tar.gz"
  size=$(size_text "$(stat -c %s "$bundle")")
fi

if [ $check -eq 1 ]; then
  [ ${#to_copy[@]} -gt 0 ] && echo "It would copy ${#to_copy[@]} app(s), $size packed"
  echo "Nothing was copied (--check)"
  echo
  banner "${bold}Summary${reset}"
  totals apps ${#to_copy[@]} 0 $((${#apps[@]} - ${#to_copy[@]})) "$would"
  exit 0
fi
install=0
if [ $yes -eq 0 ]; then
  if [ ! -t 0 ]; then
    echo "Not a terminal, so nothing can be asked: add --yes to copy"; exit 1
  fi
  if [ ${#to_copy[@]} -gt 0 ] && ! yes_no "Copy ${#to_copy[@]} app(s), $size packed, to $host?"; then
    to_copy=(); bundle=-
  fi
  if [ ${#missing[@]} -gt 0 ] && yes_no "Install ${missing[*]} there for all users (sudo asks for the password there)?"; then
    install=1
  fi
  if [ ${#to_copy[@]} -eq 0 ] && [ $install -eq 0 ]; then
    echo "Nothing was copied"; exit 0
  fi
else
  [ ${#missing[@]} -gt 0 ] && install=1
fi

# the packages first, so that the apps find them when they start
packages_failed=0
if [ $install -eq 1 ]; then
  run_there "$packages_part" --yes "$(IFS=,; echo "${missing[*]}")"
  code=$?
  if [ $code -eq 255 ]; then
    echo "${red}ssh could not log in to ${machine_words[*]}, or lost the connection${reset}"; exit 1
  fi
  [ $code -eq 0 ] || packages_failed=1
  echo
fi

# the apps to the machine's /tmp; the part there takes them away when it is done
remote_bundle=-
if [ "$bundle" != - ]; then
  remote_bundle="/tmp/r_shiny_deploy.$$.$RANDOM.tar.gz"
  echo "Copying ${to_copy[*]} ..."
  if ! MSYS_NO_PATHCONV=1 scp -q -o ConnectTimeout=10 "${scp_args[@]}" "$bundle" "$scp_destination:$remote_bundle"; then
    echo "${red}scp could not copy the apps to ${machine_words[*]}${reset}"; exit 1
  fi
fi

# in place there. The part there ends with the summary
pairs=()
for app in "${to_copy[@]}"; do pairs+=("$app=${hash[$app]}"); done
run_there "$server_part" deploy "$remote_bundle" "$test" "$apps_list" "${pairs[@]}"
code=$?
if [ $code -eq 255 ]; then
  echo "${red}ssh could not log in to ${machine_words[*]}, or lost the connection${reset}"; exit 1
fi
if [ $packages_failed -eq 1 ]; then
  echo; echo "${red}Some R packages could not be installed (see above)${reset}"; exit 1
fi
[ $code -eq 0 ] && { echo; echo "${green}Done: ${url}<app>/${reset}"; }
exit $code
