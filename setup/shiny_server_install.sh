#!/usr/bin/env bash
# Installs Shiny Server, with R and the R packages shiny and rmarkdown, on a Linux machine
# with apt (Linux Mint, Ubuntu, Debian, Raspberry Pi OS): on this computer, or on another
# one over ssh. For another machine it sends itself there and runs there, so that machine
# needs no copy of it. It first shows what the machine has and what it would install, and
# asks before installing.
#   shiny_server_install.sh                            this computer
#   shiny_server_install.sh pi@192.168.2.17            another machine, written as after ssh
#   shiny_server_install.sh dimitrios@myhost.example.com -p 5000
#   shiny_server_install.sh --check pi@192.168.2.17    only shows what it would install
#   shiny_server_install.sh --yes pi@192.168.2.17      installs without asking first
# On a PC (amd64) Shiny Server is Posit's newest version, and shiny and rmarkdown are
# installed for all users, ready built from Posit's package manager when it has them for
# that release. Posit makes Shiny Server for PCs only, so on a Raspberry Pi (arm64, armhf)
# Shiny Server, R, shiny and rmarkdown all come ready built from the apt repositories:
# Debian 12 and later have them (Raspberry Pi OS bookworm and trixie), and so do Ubuntu
# 24.04 and later. Running it again updates Shiny Server when there is a newer version.
# The options come before the machine. The exit code is 1 if Shiny Server cannot be
# installed there, or does not run at the end.

check=0; yes=0; machine_words=()
# the options come first; from the first other word on, everything is the machine
# (shiny_server_install.sh dimitrios@myhost.example.com -p 5000)
while [ $# -gt 0 ]; do
  if [ ${#machine_words[@]} -gt 0 ]; then
    machine_words+=("$1"); shift; continue
  fi
  case "$1" in
    --check)   check=1 ;;
    --yes)     yes=1 ;;
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    --)        shift; machine_words+=("$@"); break ;;
    -*)        echo "Unknown option: $1 (see --help)"; exit 1 ;;
    *)         machine_words+=("$1") ;;
  esac
  shift
done

# The machine Shiny Server goes on has no copy of lib/helpers.sh, as only this script is
# sent there, so it has its own colors, banner and question
if [ -t 1 ]; then
  red=$'\e[31m'; yellow=$'\e[33m'; green=$'\e[32m'; bold=$'\e[1m'; reset=$'\e[0m'
else
  red=''; yellow=''; green=''; bold=''; reset=''
fi
# a title with a line of # above it, as banner in lib/helpers.sh
banner() { printf '#%.0s' {1..80}; printf '\n%s\n' "$1"; }
yes_no() {
  local answer
  read -r -p "$1 [y/N]: " answer
  [[ "$answer" =~ ^[Yy]([Ee][Ss])?$ ]]
}

# the parts of the machine's words that matter for logging in (port, user, jump host,
# identity, -o settings), into login_args, and the machine, into destination; forwards
# (-L -R -D) and flags such as -N or -t are left out (the same as in ssh_run_all.sh)
parse_line() {
  local words=() word i=0
  read -r -a words <<< "$1"
  [ "${words[0]}" = ssh ] && words=("${words[@]:1}")
  login_args=(); destination=""
  while [ $i -lt ${#words[@]} ]; do
    word=${words[$i]}
    case "$word" in
      -[DLRWwOQS])           i=$((i + 2)) ;;
      -[DLRWwOQS]?*)         i=$((i + 1)) ;;
      -[BbcEeFIiJlmopP])     login_args+=("$word" "${words[$((i + 1))]}"); i=$((i + 2)) ;;
      -[BbcEeFIiJlmopP]?*)   login_args+=("$word"); i=$((i + 1)) ;;
      -4|-6)                 login_args+=("$word"); i=$((i + 1)) ;;
      -*)                    i=$((i + 1)) ;;
      *)
        [ -n "$destination" ] && break
        destination=$word; i=$((i + 1)) ;;
    esac
  done
}

# Another machine: this script runs itself there, over ssh
if [ ${#machine_words[@]} -gt 0 ]; then
  parse_line "${machine_words[*]}"
  if [ -z "$destination" ]; then
    echo "Which machine? For example: shiny_server_install.sh pi@192.168.2.17 (see --help)"; exit 1
  fi
  # user@host:port, as ssh_run_all.sh names the machines, is user@host -p port for ssh
  if [[ "$destination" =~ ^([^@]+@)?([^:@/]+):([0-9]+)$ ]]; then
    destination=${BASH_REMATCH[1]}${BASH_REMATCH[2]}
    login_args+=(-p "${BASH_REMATCH[3]}")
  fi
  options=()
  [ $check -eq 1 ] && options+=(--check)
  [ $yes -eq 1 ] && options+=(--yes)
  # this script, packed into one word of letters and digits that every shell passes on as
  # it is (gzip, then base64), without the \r of a copy saved with Windows line ends
  payload=$(tr -d '\r' < "${BASH_SOURCE[0]}" | gzip -9 | base64 | tr -d '\n')
  # a terminal there when there is one here, so that this script and sudo can ask there
  tty=(-T)
  [ -t 0 ] && tty=(-t)
  # bash <(...) runs it with the terminal still free for the questions; LogLevel=ERROR
  # leaves out "Connection to ... closed." at the end
  ssh "${tty[@]}" -o ConnectTimeout=10 -o LogLevel=ERROR "${login_args[@]}" "$destination" \
    "bash -c 'bash <(echo $payload | base64 -d | gunzip) ${options[*]}'"
  status=$?
  # 255 is the code of ssh when it cannot log in; this script ends with 0 or 1
  if [ $status -eq 255 ]; then
    echo "${red}ssh could not log in to ${machine_words[*]}, or lost the connection${reset}"
  fi
  exit $status
fi

# From here on, on the machine Shiny Server goes on
if [ "$(uname -s)" != Linux ] || ! command -v apt-get > /dev/null; then
  echo "Shiny Server runs on Linux with apt (Mint, Ubuntu, Debian, Raspberry Pi OS), not on $(uname -s)."
  echo "To install it on such a machine from here: shiny_server_install.sh user@host"
  exit 1
fi

posit=https://download3.rstudio.org/ubuntu-20.04/x86_64
system=$(. /etc/os-release 2> /dev/null && echo "${PRETTY_NAME:-}")
# the release whose R packages Posit builds (Mint is built on Ubuntu's: noble for Mint 22)
release=$(. /etc/os-release 2> /dev/null && echo "${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}")
arch=$(dpkg --print-architecture)
memory=$(awk '/^MemTotal:/ {print int($2 / 1024)}' /proc/meminfo)

# what an address holds, quietly; and whether it answers (curl, or wget where curl is missing)
fetch() {
  if command -v curl > /dev/null; then curl -fsSL --max-time 30 "$1"; else wget -qO- --timeout=30 "$1"; fi
}
reachable() {
  if command -v curl > /dev/null; then curl -fsIL --max-time 30 "$1" > /dev/null; else wget -q --spider --timeout=30 "$1"; fi
}
# the version apt would install, or nothing when its repositories do not have the package
apt_candidate() {
  apt-cache policy "$1" 2> /dev/null | awk '$1 == "Candidate:" && $2 != "(none)" {print $2}'
}
# the installed version of a package, or nothing
# shellcheck disable=SC2016 # ${Status} is dpkg-query's, not the shell's
installed_version() {
  dpkg-query -W -f='${Status} ${Version}\n' "$1" 2> /dev/null | awk '$3 == "installed" {print $4}'
}

echo "${bold}$(hostname)${reset}: ${system:-Linux}, $arch, $memory MB of RAM, $(df -h / | awk 'NR == 2 {print $4}') free on /"

# What is there
r_version=""
command -v R > /dev/null && r_version=$(R --version 2> /dev/null | awk 'NR == 1 {print $3}')
# the shiny and rmarkdown that Shiny Server's own user (shiny) finds: in the libraries of all
# users, not in yours (R leaves out a user library that does not exist); - when missing
shiny_version=-; rmarkdown_version=-
if [ -n "$r_version" ]; then
  read -r shiny_version rmarkdown_version < <(env -u R_LIBS R_LIBS_USER=/nonexistent Rscript --no-init-file -e \
    "cat(vapply(c('shiny', 'rmarkdown'), function(p) if (nzchar(system.file(package = p))) format(packageVersion(p)) else '-', ''))" 2> /dev/null)
  shiny_version=${shiny_version:--}; rmarkdown_version=${rmarkdown_version:--}
fi
pandoc_version=""
command -v pandoc > /dev/null && pandoc_version=$(pandoc --version 2> /dev/null | awk 'NR == 1 {print $2}')
installed=$(installed_version shiny-server)
running=0
systemctl is-active --quiet shiny-server 2> /dev/null && running=1
# a value of Shiny Server's settings, the first one: listen (3838) or site_dir
setting() {
  awk -v name="$1" '$1 == name {sub(/;.*/, "", $2); print $2; exit}' /etc/shiny-server/shiny-server.conf 2> /dev/null
}
port=$(setting listen); port=${port:-3838}
site_dir=$(setting site_dir); site_dir=${site_dir:-/srv/shiny-server}
# the address you reached this machine by (with ssh), else its first one
address=$(awk '{print $3}' <<< "${SSH_CONNECTION:-}")
[ -z "$address" ] && address=$(hostname -I 2> /dev/null | awk '{print $1}')
[[ "$address" == *:* ]] && address="[$address]"
address=${address:-localhost}

# the HTTP status of a page of Shiny Server here, without curl; nothing when it does not
# answer. An app's page comes once its R has started, which takes some seconds on a Pi
page_status() {
  timeout 120 bash -c 'exec 3<> "/dev/tcp/127.0.0.1/$1" || exit 1
    printf "GET %s HTTP/1.0\r\nHost: localhost\r\n\r\n" "$2" >&3
    read -r _ code _ <&3
    echo "$code"' _ "$port" "$1" 2> /dev/null
}
# whether Shiny Server answers, and runs an app: the sample app hello, when it is there
verify() {
  local status="" app=""
  for _ in $(seq 30); do
    status=$(page_status /)
    [ -n "$status" ] && break
    sleep 1
  done
  if [ -z "$status" ]; then
    echo "${red}Shiny Server does not answer on port $port: journalctl -u shiny-server says why${reset}"
    return 1
  fi
  [ -d "$site_dir/sample-apps/hello" ] && app=sample-apps/hello
  [ -d "$site_dir/hello" ] && app=hello
  if [ -n "$app" ]; then
    status=$(page_status "/$app/")
    if [ "$status" != 200 ]; then
      echo "${red}Shiny Server answers, but the sample app $app does not start (HTTP ${status:-no answer});" \
        "/var/log/shiny-server says why${reset}"
      return 1
    fi
  elif [ "$status" != 200 ]; then
    echo "${yellow}Its first page gives HTTP $status: $site_dir has no app or index.html${reset}"
  fi
  echo "${green}Shiny Server $(installed_version shiny-server) runs: http://$address:$port/${reset}"
  [ -n "$app" ] && echo "  The sample app runs too: http://$address:$port/$app/"
  return 0
}

# Where Shiny Server comes from: Posit, on a PC; otherwise apt, when it has it
origin=""; newest=""
if [ "$arch" = amd64 ]; then
  if ! command -v curl > /dev/null && ! command -v wget > /dev/null; then
    echo "${red}Downloading from Posit needs curl or wget: sudo apt install curl${reset}"; exit 1
  fi
  newest=$(fetch "$posit/VERSION" 2> /dev/null | tr -d '[:space:]')
  if [[ "$newest" =~ ^[0-9][0-9.]*$ ]]; then
    origin=posit
  else
    echo "${yellow}Posit's download site could not be reached ($posit)${reset}"
  fi
fi
if [ -z "$origin" ]; then
  newest=$(apt_candidate shiny-server)
  [ -n "$newest" ] && origin=apt
fi
if [ -z "$origin" ]; then
  if [ "$arch" = amd64 ]; then
    echo "${red}No Shiny Server: Posit could not be reached, and apt has no shiny-server package${reset}"
  else
    echo "${red}No Shiny Server for $arch here: Posit makes it for PCs (amd64) only, and the apt" \
      "repositories of ${system:-this system} have no shiny-server package. Debian 12 and later have" \
      "it (Raspberry Pi OS bookworm and trixie), and so do Ubuntu 24.04 and later.${reset}" |
      fold -s -w 88 | sed 's/ *$//'
  fi
  exit 1
fi

# What to install
apt_packages=()     # from apt
cran_packages=()    # with install.packages, for all users
missing_r=()
[ "$shiny_version" = - ] && missing_r+=(shiny)
[ "$rmarkdown_version" = - ] && missing_r+=(rmarkdown)
[ -z "$r_version" ] && apt_packages+=(r-base)
if [ ${#missing_r[@]} -gt 0 ]; then
  # off a PC, R from apt gets them from apt too, ready built (r-cran-shiny), as Posit has
  # no ready-built packages there and compiling them on a Pi takes long
  if [ "$arch" != amd64 ] && [ -n "$(apt_candidate r-cran-shiny)" ] &&
    { [ -z "$r_version" ] || [ -n "$(installed_version r-base-core)" ]; }; then
    for package in "${missing_r[@]}"; do apt_packages+=("r-cran-$package"); done
  else
    cran_packages=("${missing_r[@]}")
  fi
fi
[ -z "$pandoc_version" ] && apt_packages+=(pandoc)
repos=""
if [ ${#cran_packages[@]} -gt 0 ]; then
  repos="https://packagemanager.posit.co/cran/__linux__/$release/latest"
  if [ "$arch" != amd64 ] || [ -z "$release" ] || ! reachable "$repos/src/contrib/PACKAGES"; then
    # compiled from CRAN's sources, which needs the compilers and R's headers
    repos=https://cloud.r-project.org
    [ -z "$(installed_version r-base-dev)" ] && apt_packages+=(r-base-dev)
  fi
fi
server=""   # install or update
if [ -z "$installed" ]; then
  server=install
elif dpkg --compare-versions "$installed" lt "$newest"; then
  server=update
fi
[ -n "$server" ] && [ "$origin" = apt ] && apt_packages+=(shiny-server)

# What is there, and what it would do
show() { printf '  %-13s %s\n' "$1" "$2"; }
show R "${r_version:-not installed}"
show shiny "$([ "$shiny_version" = - ] && echo "not installed (for all users)" || echo "$shiny_version")"
show rmarkdown "$([ "$rmarkdown_version" = - ] && echo "not installed (for all users)" || echo "$rmarkdown_version")"
show pandoc "${pandoc_version:-not installed}"
if [ -n "$installed" ]; then
  show "Shiny Server" "$installed, $([ $running -eq 1 ] && echo "running (port $port)" || echo "not running")"
else
  show "Shiny Server" "not installed"
fi

# the folder of the apps, which Debian's package (Raspberry Pi OS) does not make
make_site=0
[ -n "$installed" ] && [ ! -d "$site_dir" ] && make_site=1

if [ ${#apt_packages[@]} -eq 0 ] && [ ${#cran_packages[@]} -eq 0 ] && [ -z "$server" ] &&
  [ $make_site -eq 0 ] && [ $running -eq 1 ]; then
  echo "Nothing to install: R, shiny, rmarkdown and Shiny Server $installed, the newest, are there"
  verify
  exit $?
fi

echo "To do:"
# Without the packages that these only recommend: Debian's R packages recommend hundreds of
# others (ggplot2, DT, testthat, ...), 1368 packages instead of 531 on a Pi
apt_options=(-y --no-install-recommends)
if [ ${#apt_packages[@]} -gt 0 ]; then
  # apt works out what they need without installing anything (-s), also without sudo
  if ! simulated=$(apt-get install -s "${apt_options[@]}" "${apt_packages[@]}" 2>&1); then
    echo "${red}apt cannot install them:${reset}"
    grep -E '^(E:| )' <<< "$simulated" | head -n 20
    exit 1
  fi
  echo "  from apt ($(grep -c '^Inst ' <<< "$simulated") packages, with what they need):"
  for package in "${apt_packages[@]}"; do
    printf '    %-18s %s\n' "$package" "$(apt_candidate "$package")"
  done
fi
if [ ${#cran_packages[@]} -gt 0 ]; then
  if [ "$repos" = https://cloud.r-project.org ]; then
    echo "  R packages ${cran_packages[*]} for all users, compiled from CRAN (this takes a while)"
  else
    echo "  R packages ${cran_packages[*]} for all users, ready built by Posit"
  fi
fi
if [ -n "$server" ] && [ "$origin" = posit ]; then
  if [ "$server" = update ]; then
    echo "  Shiny Server $newest from Posit, in place of $installed"
    echo "  (the apps in /srv/shiny-server and the settings in /etc/shiny-server stay)"
  else
    echo "  Shiny Server $newest from Posit"
  fi
elif [ -n "$server" ] && [ "$arch" != amd64 ]; then
  echo "  (Posit makes Shiny Server for PCs only; this is the one of the apt repositories, which"
  echo "  apt updates with the rest of the system)"
fi
if [ $make_site -eq 1 ]; then
  echo "  the folder of the apps, $site_dir, which is missing: with the welcome page and the"
  echo "  sample apps"
fi
if [ -n "$installed" ] && [ -z "$server" ] && [ $running -eq 0 ]; then
  echo "  start Shiny Server, now and with the computer"
fi
if [ "$memory" -lt 1024 ]; then
  echo "${yellow}  With $memory MB of RAM: each app that is open runs its own R, of 100 MB or so, so only"
  echo "  small apps, a few at a time${reset}"
fi

if [ $check -eq 1 ]; then
  echo "Nothing was changed (--check)"; exit 0
fi
if [ $yes -eq 0 ]; then
  if [ ! -t 0 ]; then
    echo "Not a terminal, so nothing can be asked: add --yes to do it"; exit 1
  fi
  yes_no "Do it?" || { echo "Nothing was changed"; exit 0; }
fi

# Installing
# sudo asks for the password here, once, where it needs one. Not sudo -v: that asks for it
# also where sudo runs commands without one (pi on Raspberry Pi OS), unless every rule of the
# user says NOPASSWD
if ! sudo true; then
  echo "${red}sudo did not run, so nothing was installed${reset}"; exit 1
fi
# sudo forgets the password after 15 minutes; this keeps it while the script runs
while kill -0 $$ 2> /dev/null; do sudo -n -v; sleep 60; done > /dev/null 2>&1 &
keep_sudo=$!
# the .deb is kept here until the end; apt reads it as its own user (_apt), so the folder is
# readable by all
tmp=$(mktemp -d)
chmod 755 "$tmp"
trap 'kill $keep_sudo 2> /dev/null; rm -rf "$tmp"' EXIT

# apt without questions; changed configuration files (your shiny-server.conf) are kept.
# It waits up to 2 minutes while another program, such as the Update Manager, uses apt
apt_get() {
  sudo env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 \
    -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold "$@"
}
failed() { echo "${red}$1 failed; the messages above say why${reset}"; exit 1; }

if [ ${#apt_packages[@]} -gt 0 ] || { [ "$origin" = posit ] && [ -n "$server" ]; }; then
  apt_get update || echo "${yellow}apt update reported errors (see above); going on${reset}"
fi
if [ ${#apt_packages[@]} -gt 0 ]; then
  echo
  banner "${bold}apt install ${apt_packages[*]}${reset}"
  apt_get install "${apt_options[@]}" "${apt_packages[@]}" || failed "apt install"
fi
if [ ${#cran_packages[@]} -gt 0 ]; then
  echo
  banner "${bold}R packages ${cran_packages[*]}, for all users${reset}"
  packages=$(printf "'%s', " "${cran_packages[@]}")
  # into the library of all users, as Shiny Server runs the apps as its own user (shiny); the
  # user agent tells Posit's package manager which ready-built packages fit this R
  sudo Rscript -e "
    options(repos = c(CRAN = '$repos'), HTTPUserAgent = sprintf('R/%s R (%s)', getRversion(),
      paste(getRversion(), R.version[['platform']], R.version[['arch']], R.version[['os']])))
    packages <- c(${packages%, })
    lib <- '/usr/local/lib/R/site-library'
    dir.create(lib, recursive = TRUE, showWarnings = FALSE)
    install.packages(packages, lib = lib)
    missing <- packages[!nzchar(vapply(packages, function(p) system.file(package = p, lib.loc = lib), ''))]
    if (length(missing)) stop('not installed: ', paste(missing, collapse = ', '))" ||
    failed "Installing the R packages"
fi
if [ "$origin" = posit ] && [ -n "$server" ]; then
  echo
  banner "${bold}Shiny Server $newest from Posit${reset}"
  deb="$tmp/shiny-server-$newest-amd64.deb"
  if command -v curl > /dev/null; then
    curl -fL --progress-bar -o "$deb" "$posit/shiny-server-$newest-amd64.deb"
  else
    wget -q --show-progress -O "$deb" "$posit/shiny-server-$newest-amd64.deb"
  fi || failed "Downloading Shiny Server"
  chmod 644 "$deb"
  apt_get install -y "$deb" || failed "Installing Shiny Server"
fi

# The folder of the apps, when the package did not make it (Debian's makes the wrong one,
# /var/lib/shiny-server, and only when that is missing): with the welcome page and the sample
# apps, as Posit's package makes it
port=$(setting listen); port=${port:-3838}
site_dir=$(setting site_dir); site_dir=${site_dir:-/srv/shiny-server}
if [ ! -d "$site_dir" ]; then
  for samples in /opt/shiny-server/samples /usr/lib/shiny-server/samples; do
    [ -d "$samples" ] && break
  done
  sudo mkdir -p "$site_dir" || failed "Making $site_dir"
  if [ -d "$samples" ]; then
    sudo ln -s "$samples/welcome.html" "$site_dir/index.html"
    sudo ln -s "$samples/sample-apps" "$site_dir/sample-apps"
  fi
  echo "Made $site_dir, the folder of the apps, with the welcome page and the sample apps"
fi

# Running: started now, and with the computer
sudo systemctl enable --now shiny-server > /dev/null 2>&1
verify || exit 1
echo "  Each app is a folder in $site_dir with its app.R, at http://$address:$port/<folder>/"
echo "  Settings: /etc/shiny-server/shiny-server.conf; logs: /var/log/shiny-server"
echo "  The apps run as the user shiny, which sees only the R packages of all users, not those"
echo "  of your own library. More packages for the apps:"
if [ "$arch" = amd64 ]; then
  echo "    sudo Rscript -e 'install.packages(\"ggplot2\", repos = \"https://cloud.r-project.org\")'"
else
  echo "    sudo apt install --no-install-recommends r-cran-ggplot2   (ready built)"
fi
if grep -qs '^ENABLED=yes' /etc/ufw/ufw.conf; then
  echo "${yellow}  The firewall (ufw) is on: sudo ufw allow $port/tcp lets other machines reach it${reset}"
fi
