#!/usr/bin/env bash
# Copies the Shiny apps of ~/GitHub to a machine with Shiny Server, over ssh. An app is a
# folder with app.R: the golem apps, which are R packages, and the launcher, a page that
# lists the apps of the machine. Each goes into /srv/shiny-server, the folder that Shiny
# Server serves its apps from, as a folder of its own name: golemirt is then at
# http://<machine>/golemirt/. Where the settings of Shiny Server name another folder
# (site_dir), it offers to move what is in that one there and to change the settings. It
# copies only what the app runs from (app.R, DESCRIPTION, NAMESPACE, R/, inst/, data/,
# www/), without the files git ignores, such as .Renviron and its secrets. It first shows
# which apps are new or changed there, and which of the R packages they need are missing
# there or do not work: it checks them and all they need, as Shiny Server's user (shiny),
# which runs the apps, loads them. It asks before copying, and before it installs or
# reinstalls those packages. It also warns when a program that an app names in the
# SystemRequirements of its DESCRIPTION, such as typst, is missing there. An app that has
# not changed is not copied again. Where http://<machine>/ still shows the welcome page of
# Shiny Server, it offers to list the apps there, with the launcher. At the end it opens each
# app on the machine to see that it starts.
#   r_shiny_deploy_all.sh dimitrios@myhost.example.com -p 5000   every app, to that machine
#   r_shiny_deploy_all.sh --only golemirt,golemcat pi@192.168.2.17   only these apps
#   r_shiny_deploy_all.sh --check pi@192.168.2.17     only shows what it would copy
#   r_shiny_deploy_all.sh --yes pi@192.168.2.17       answers yes to all it would ask
#   r_shiny_deploy_all.sh --no-test pi@192.168.2.17   does not open the apps at the end
#   r_shiny_deploy_all.sh --test pi@192.168.2.17      only opens each app there to see that
#                                                     it starts: copies and installs nothing
# Another folder than ~/GitHub: ROOT=~/Projects r_shiny_deploy_all.sh pi@192.168.2.17
# The machine is written as after ssh (a line of ~/.ssh/machines.txt works), or as
# user@host:port; the options come before it. setup/shiny_server_install.sh installs Shiny
# Server there, and typst. It logs in four times (twice to look, to copy, to put the apps
# in place), and once more each to move the apps and to install packages, so use a key
# (setup/ssh_setup_keys.sh) to type no password. The packages are installed as
# r_install_dependencies_all.sh does, with the system packages (apt) they need. Needs ssh,
# scp, tar and git. The exit code is 1 if an app could not be copied or moved or does not
# start, the welcome page could not be replaced, or a package could not be installed or still
# does not work.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1
server_part="$(dirname "${BASH_SOURCE[0]}")/../lib/shiny_deploy_server.sh"
packages_part="$(dirname "${BASH_SOURCE[0]}")/../lib/r_dependencies_server.sh"
for part in "$server_part" "$packages_part"; do
  [ -f "$part" ] || { echo "lib/${part##*/} is missing next to this script"; exit 1; }
done

root="${ROOT:-$HOME/GitHub}"; check=0; yes=0; test=1; just_test=0; only=""; next=""; machine_words=()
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
    --test)    just_test=1 ;;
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
# --test only opens the apps there, as the deploy does at its end
if [ $just_test -eq 1 ] && [ $check -eq 1 ]; then
  echo "--test cannot go with --check: --test copies nothing anyway (see --help)"; exit 1
fi
if [ $just_test -eq 1 ] && [ $test -eq 0 ]; then
  echo "--test cannot go with --no-test: --test only opens the apps (see --help)"; exit 1
fi
[ $just_test -eq 1 ] && test=only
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
# the programs an app (its folder) needs, from the SystemRequirements of its DESCRIPTION
# (which can go on over lines that start with a space or a tab): one per line, with what it
# is for after a tab. Each entry between commas is a program with a note in parentheses,
# such as "typst (for the PDF report)"; an entry whose first word cannot be a program, such
# as "libcurl: libcurl-devel (rpm)", is left out
programs_of() {
  [ -f "$1/DESCRIPTION" ] || return 0
  tr -d '\r' < "$1/DESCRIPTION" | awk '
    /^[^ \t]/ {f = ($0 ~ /^SystemRequirements:/)}
    f {sub(/^SystemRequirements:/, ""); text = text " " $0}
    END {
      n = split(text, entries, ",")
      for (i = 1; i <= n; i++) {
        entry = entries[i]; note = ""
        if (match(entry, /\([^)]*\)/)) note = substr(entry, RSTART + 1, RLENGTH - 2)
        gsub(/\([^)]*\)/, " ", entry)
        gsub(/[ \t]+/, " ", note); gsub(/^ | $/, "", note)
        if (split(entry, words, " ") > 0 && words[1] ~ /^[A-Za-z0-9][A-Za-z0-9._+-]*$/) print words[1] "\t" note
      }
    }'
}

declare -A hash needed_by program_apps
for app in "${apps[@]}"; do
  hash[$app]=$(fingerprint "$app")
  for package in $(needs "$root/$app"); do
    needed_by[$package]="${needed_by[$package]:+${needed_by[$package]}, }$app"
  done
  # each program with the apps that need it and what for: golemcat (for the PDF report)
  while IFS=$'\t' read -r program note; do
    program_apps[$program]="${program_apps[$program]:+${program_apps[$program]}, }$app${note:+ ($note)}"
  done < <(programs_of "$root/$app")
done
apps_list=$(IFS=,; echo "${apps[*]}")
packages_list=$(printf '%s\n' "${!needed_by[@]}" | LC_ALL=C sort | paste -sd, -)
programs_list=$(printf '%s\n' "${!program_apps[@]}" | LC_ALL=C sort | paste -sd, -)

# What the machine has, and where the apps find the programs they need
state=$(run_there "$server_part" state "$apps_list" "${programs_list:--}" < /dev/null)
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
# the folder that every machine serves its apps from, when this one serves another
new_site=$(value move)
# whether the first page of a folder there is the welcome page of Shiny Server
welcomes() { grep -qxF "welcome $1" <<< "$state"; }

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
# The R packages the apps need and all those need, as the user shiny loads them there: a
# line "problem NAME KIND USERS TEXT" for each that is missing or does not work, and a line
# "blocked NAME USERS ROOTS" for each that does not load only because of those
packages_state=$(run_there "$packages_part" --list "$packages_list" < /dev/null)
code=$?
if [ $code -eq 255 ]; then
  echo "${red}ssh could not log in to ${machine_words[*]}, or lost the connection${reset}"; exit 1
fi
if [ $code -ne 0 ] || ! grep -q '^tree ' <<< "$packages_state"; then
  echo "${red}Could not check the R packages there:${reset}"; printf '%s\n' "$packages_state"; exit 1
fi
problems=(); reasons=()
while read -r tag package kind _ text; do
  [ "$tag" = problem ] || continue
  # a missing one that the apps name themselves: the apps that need it
  [ "$kind" = missing ] && [ "$text" = missing ] && [ -n "${needed_by[$package]:-}" ] &&
    text="missing (${needed_by[$package]})"
  problems+=("$package"); reasons+=("$text")
done <<< "$packages_state"
blocked_count=$(grep -c '^blocked ' <<< "$packages_state")
if [ ${#problems[@]} -gt 0 ]; then
  echo "R packages the apps need that are missing or do not work there (the apps run as the user shiny):"
  for i in "${!problems[@]}"; do
    printf '  %-20s %s\n' "${problems[$i]}" "${reasons[$i]}"
  done
  [ "$blocked_count" -gt 0 ] && echo "${grey}  and $blocked_count more that do not load until these are fixed${reset}"
fi
echo "Each app is at ${url}<app>/${public:+ and ${public}<app>/}"
# only a warning: an app can start without such a program, as golemcat does without typst
mapfile -t no_programs < <(awk '$1 == "program" && $3 == "-" {print $2}' <<< "$state")
if [ ${#no_programs[@]} -gt 0 ]; then
  echo "${yellow}Programs the apps need (SystemRequirements) that Shiny Server does not find there:${reset}"
  for program in "${no_programs[@]}"; do
    printf '%s  %-20s %s%s\n' "$yellow" "$program" "${program_apps[$program]:-}" "$reset"
  done
  [[ " ${no_programs[*]} " == *" typst "* ]] && echo "${yellow}  setup/shiny_server_install.sh installs typst${reset}"
fi

# --test: only opens each app there, with nothing copied or installed. The part there ends
# with the summary
if [ "$test" = only ]; then
  run_there "$server_part" deploy - only 0 "$apps_list"
  code=$?
  if [ $code -eq 255 ]; then
    echo "${red}ssh could not log in to ${machine_words[*]}, or lost the connection${reset}"; exit 1
  fi
  [ $code -eq 0 ] && { echo; echo "${green}Done: ${url}<app>/${reset}"; }
  exit $code
fi

would=""; [ $check -eq 1 ] && would="would copy"
if [ ${#to_copy[@]} -eq 0 ] && [ ${#problems[@]} -eq 0 ] && [ -z "$new_site" ] && ! welcomes "$site"; then
  echo "${green}Nothing to copy: the apps there are the same as here${reset}"
  echo "${grey}(--test opens them to see that they start)${reset}"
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
  [ -n "$new_site" ] && echo "It would move the apps there to $new_site, and serve them from it"
  [ ${#to_copy[@]} -gt 0 ] && echo "It would copy ${#to_copy[@]} app(s), $size packed"
  welcomes "${new_site:-$site}" && echo "It would list the apps at $url, in place of Shiny Server's welcome page"
  echo "Nothing was copied (--check)"
  echo
  banner "${bold}Summary${reset}"
  totals apps ${#to_copy[@]} 0 $((${#apps[@]} - ${#to_copy[@]})) "$would"
  exit 0
fi
install=0; move=0; first=0
if [ $yes -eq 0 ]; then
  if [ ! -t 0 ]; then
    echo "Not a terminal, so nothing can be asked: add --yes to copy"; exit 1
  fi
  # without it the apps are copied to the folder that the machine serves now
  if [ -n "$new_site" ] &&
    yes_no "Move the apps there to $new_site, and serve them from it (sudo asks for the password there; open apps close)?"; then
    move=1
  fi
  if [ ${#to_copy[@]} -gt 0 ] && ! yes_no "Copy ${#to_copy[@]} app(s), $size packed, to $host?"; then
    to_copy=(); bundle=-
  fi
  # the first page of the folder that the machine will serve
  served=$site; [ $move -eq 1 ] && served=$new_site
  if welcomes "$served" && yes_no "List the apps at $url, in place of Shiny Server's welcome page?"; then
    first=1
  fi
  if [ ${#problems[@]} -gt 0 ] &&
    yes_no "Install or reinstall ${#problems[@]} R package(s) there for all users (sudo asks for the password there)?"; then
    install=1
  fi
  if [ ${#to_copy[@]} -eq 0 ] && [ $install -eq 0 ] && [ $move -eq 0 ] && [ $first -eq 0 ]; then
    echo "Nothing was copied"; exit 0
  fi
else
  [ ${#problems[@]} -gt 0 ] && install=1
  [ -n "$new_site" ] && move=1
  welcomes "${new_site:-$site}" && first=1
fi

# the folder of the apps first: the part there copies to the one that the settings name
if [ $move -eq 1 ]; then
  run_there "$server_part" move
  code=$?
  if [ $code -eq 255 ]; then
    echo "${red}ssh could not log in to ${machine_words[*]}, or lost the connection${reset}"; exit 1
  fi
  [ $code -eq 0 ] || exit 1
  echo
fi

# then the packages, so that the apps find them when they start. The part there gets the
# packages the apps need, as for the look: it checks them again itself and installs or
# reinstalls those with a problem
packages_failed=0
if [ $install -eq 1 ]; then
  run_there "$packages_part" --yes "$packages_list"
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
run_there "$server_part" deploy "$remote_bundle" "$test" "$first" "$apps_list" "${pairs[@]}"
code=$?
if [ $code -eq 255 ]; then
  echo "${red}ssh could not log in to ${machine_words[*]}, or lost the connection${reset}"; exit 1
fi
if [ $packages_failed -eq 1 ]; then
  echo; echo "${red}Some R packages could not be installed, or still do not work (see above)${reset}"; exit 1
fi
[ $code -eq 0 ] && { echo; echo "${green}Done: ${url}<app>/${reset}"; }
exit $code
