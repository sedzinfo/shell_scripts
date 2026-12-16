#!/usr/bin/env bash
# Puts Apache in front of a Shiny Server that is already installed, with https: a certificate
# from Let's Encrypt for the machine's name on the internet, which renews itself, and http
# redirected to https. On this computer, or on another one over ssh: it then sends itself
# there and runs there, as shiny_server_install.sh does. It first shows what it would do, and
# asks before doing it.
#   shiny_server_https.sh --name myhost.example.com                     this computer
#   shiny_server_https.sh --name myhost.example.com pi@192.168.2.17     another machine
#   shiny_server_https.sh --name myhost.example.com --https-port 5003 dimitrios@myhost.example.com -p 5000
#   shiny_server_https.sh --check --name myhost.example.com ...         only shows what it would do
#   shiny_server_https.sh --yes --name myhost.example.com ...           does it without asking first
# --name is the machine's name on the internet. Let's Encrypt checks it over port 80, so the
# router must forward its port 80 to port 80 of the machine, now and at each renewal (every two
# months or so). --https-port is the port people use from outside, when the router forwards
# another one than 443 to port 443 of the machine; http redirects there. Apache serves Shiny
# Server at https://name/, websockets too, with a site of its own
# (/etc/apache2/sites-available/shiny-server-https.conf); other sites for the same name are
# turned off (a2dissite), not deleted. Only http for the name is redirected: the machine's
# address on the local network or a tailnet is left as it was. Until there is a certificate,
# http still goes to Shiny Server, so a failed certificate breaks nothing. The options come
# before the machine. The exit code is 1 if https does not work at the end.

check=0; yes=0; name=""; https_port=443; machine_words=()
# the options come first; from the first other word on, everything is the machine
while [ $# -gt 0 ]; do
  if [ ${#machine_words[@]} -gt 0 ]; then
    machine_words+=("$1"); shift; continue
  fi
  case "$1" in
    --check)      check=1 ;;
    --yes)        yes=1 ;;
    --name)       name=${2:-}; shift ;;
    --https-port) https_port=${2:-}; shift ;;
    -h|--help)    sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    --)           shift; machine_words+=("$@"); break ;;
    -*)           echo "Unknown option: $1 (see --help)"; exit 1 ;;
    *)            machine_words+=("$1") ;;
  esac
  shift
done
if [ -z "$name" ]; then
  echo "Which name? For example: shiny_server_https.sh --name myhost.example.com (see --help)"; exit 1
fi
# a name on the internet, and a port: also so that nothing else reaches the command line
# that runs this script on another machine
if ! [[ "$name" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] || [[ "$name" != *.* ]]; then
  echo "--name takes a name such as myhost.example.com, not: $name"; exit 1
fi
if ! [[ "$https_port" =~ ^[0-9]+$ ]] || [ "$https_port" -lt 1 ] || [ "$https_port" -gt 65535 ]; then
  echo "--https-port takes a port number, not: $https_port"; exit 1
fi

# The machine with Shiny Server has no copy of lib/helpers.sh, as only this script is sent
# there, so it has its own colors, banner and question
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
    echo "Which machine? For example: shiny_server_https.sh --name myhost.example.com pi@192.168.2.17"; exit 1
  fi
  # user@host:port, as ssh_run_all.sh names the machines, is user@host -p port for ssh
  if [[ "$destination" =~ ^([^@]+@)?([^:@/]+):([0-9]+)$ ]]; then
    destination=${BASH_REMATCH[1]}${BASH_REMATCH[2]}
    login_args+=(-p "${BASH_REMATCH[3]}")
  fi
  options=(--name "$name" --https-port "$https_port")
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

# From here on, on the machine with Shiny Server
if [ "$(uname -s)" != Linux ] || ! command -v apt-get > /dev/null; then
  echo "This is for Linux with apt (Mint, Ubuntu, Debian, Raspberry Pi OS), not $(uname -s)."
  echo "To set it up on such a machine from here: shiny_server_https.sh --name NAME user@host"
  exit 1
fi

site=shiny-server-https
site_file=/etc/apache2/sites-available/$site.conf
webroot=/var/www/letsencrypt
live=/etc/letsencrypt/live/$name
modules=(proxy proxy_http headers rewrite ssl)
# the address people use: the name, with the port when it is not https's own
public="https://$name"
[ "$https_port" != 443 ] && public="$public:$https_port"

# the installed version of a package, or nothing
# shellcheck disable=SC2016 # ${Status} is dpkg-query's, not the shell's
installed_version() {
  dpkg-query -W -f='${Status} ${Version}\n' "$1" 2> /dev/null | awk '$3 == "installed" {print $4}'
}
# the version apt would install, or nothing when its repositories do not have the package
apt_candidate() {
  apt-cache policy "$1" 2> /dev/null | awk '$1 == "Candidate:" && $2 != "(none)" {print $2}'
}
# a value of Shiny Server's settings, the first one, such as listen (3838)
setting() {
  awk -v name="$1" '$1 == name {sub(/;.*/, "", $2); print $2; exit}' /etc/shiny-server/shiny-server.conf 2> /dev/null
}

# Apache's site for Shiny Server. With 1 (once there is a certificate): http for the name
# redirects to https, and https goes to Shiny Server. With 0: http still goes to Shiny Server.
# Either way Let's Encrypt's checks, under /.well-known/acme-challenge/, are answered over http,
# and http for other names and addresses that reach this site (the machine's address on the
# local network or a tailnet, when it is Apache's only site) goes to Shiny Server, as before
site_text() {
  cat << EOF
# Made by shiny_server_https.sh: Shiny Server behind Apache, over https.
# Running the script again writes this file anew.
<VirtualHost *:80>
    ServerName $name
    # Let's Encrypt's checks, for the certificate and its renewals
    Alias /.well-known/acme-challenge/ $webroot/.well-known/acme-challenge/
    <Directory $webroot>
        Require all granted
    </Directory>
EOF
  if [ "$1" = 1 ]; then
    cat << EOF
    # http for the name goes to https; a temporary redirect, which browsers do not keep, so
    # that another port, or this site turned off, works at once
    RewriteEngine On
    RewriteCond %{SERVER_NAME} =$name [NC]
    RewriteCond %{REQUEST_URI} !^/\.well-known/acme-challenge/
    RewriteRule ^ $public%{REQUEST_URI} [R=302,L]
EOF
  fi
  cat << EOF
    # the rest goes to Shiny Server, websockets too: until there is a certificate, everything;
    # then other names and addresses of the machine, such as on the local network
    ProxyPreserveHost On
    ProxyRequests Off
    ProxyPass /.well-known/acme-challenge/ !
    ProxyPass / http://127.0.0.1:$shiny_port/ upgrade=websocket
    ProxyPassReverse / http://127.0.0.1:$shiny_port/
</VirtualHost>
EOF
  if [ "$1" = 1 ]; then
    cat << EOF

<VirtualHost *:443>
    ServerName $name
    SSLEngine on
    SSLCertificateFile $live/fullchain.pem
    SSLCertificateKeyFile $live/privkey.pem
    # Shiny Server, websockets too
    ProxyPreserveHost On
    ProxyRequests Off
    RequestHeader set X-Forwarded-Proto "https"
    ProxyPass / http://127.0.0.1:$shiny_port/ upgrade=websocket
    ProxyPassReverse / http://127.0.0.1:$shiny_port/
</VirtualHost>
EOF
  fi
}

system=$(. /etc/os-release 2> /dev/null && echo "${PRETTY_NAME:-}")
echo "${bold}$(hostname)${reset}: ${system:-Linux}; $public"

# What is there
shiny_version=$(installed_version shiny-server)
if [ -z "$shiny_version" ]; then
  echo "${red}Shiny Server is not installed here: setup/shiny_server_install.sh installs it${reset}"; exit 1
fi
shiny_port=$(setting listen); shiny_port=${shiny_port:-3838}
apache_version=$(installed_version apache2)
certbot_version=$(installed_version certbot)
# the certificate, as certbot keeps it (its renewal settings can be read without sudo)
certificate=0
[ -f "/etc/letsencrypt/renewal/$name.conf" ] && certificate=1
# the other sites that serve the same name: two would clash, and the first one would win
conflicts=()
for file in /etc/apache2/sites-enabled/*.conf; do
  [ -e "$file" ] || continue
  [ "$(basename "$file" .conf)" = "$site" ] && continue
  # a ServerName or ServerAlias line with the name, also written with a scheme or a port
  if awk -v name="$name" 'tolower($1) ~ /^server(name|alias)$/ {
      for (i = 2; i <= NF; i++) { host = tolower($i); sub(/^[a-z]+:\/\//, "", host); sub(/:.*/, "", host)
        if (host == tolower(name)) found = 1 } }
    END { exit !found }' "$file"; then
    conflicts+=("$(basename "$file" .conf)")
  fi
done
missing_modules=()
for module in "${modules[@]}"; do
  [ -e "/etc/apache2/mods-enabled/$module.load" ] || missing_modules+=("$module")
done
apt_packages=()
[ -z "$apache_version" ] && apt_packages+=(apache2)
[ -z "$certbot_version" ] && apt_packages+=(certbot)
# for the checks of http and https here
command -v curl > /dev/null || apt_packages+=(curl)
# ProxyPass ... upgrade=websocket needs Apache 2.4.47 or later
version=${apache_version:-$(apt_candidate apache2)}
if [ -z "$version" ] || ! dpkg --compare-versions "$version" ge 2.4.47; then
  echo "${red}Needs Apache 2.4.47 or later, for Shiny's websockets; this system has ${version:-none}${reset}"; exit 1
fi
# whether the site file is enabled and as this run would write it
site_ok=0
if [ -e "/etc/apache2/sites-enabled/$site.conf" ] && [ "$(cat "$site_file" 2> /dev/null)" = "$(site_text "$certificate")" ]; then
  site_ok=1
fi
# whether port 80 of the name reaches a web server from here (through the router, which
# may not loop back to its own address; Let's Encrypt asks from the internet)
port80=""
if command -v curl > /dev/null; then
  port80=$(curl -s -o /dev/null -w '%{http_code}' --max-time 8 "http://$name/" 2> /dev/null)
  [ "$port80" = 000 ] && port80=""
fi

show() { printf '  %-14s %s\n' "$1" "$2"; }
show "Shiny Server" "$shiny_version, $(systemctl is-active --quiet shiny-server && echo running || echo "not running"), on port $shiny_port"
show Apache "${apache_version:-not installed}"
show certbot "${certbot_version:-not installed}"
show certificate "$([ $certificate -eq 1 ] && echo "there, for $name" || echo "none for $name")"
[ ${#conflicts[@]} -gt 0 ] && show "other sites" "${conflicts[*]}, for $name too"
if ! command -v curl > /dev/null; then
  show "port 80" "not checked, as curl is not installed yet"
elif [ -n "$port80" ]; then
  show "port 80" "http://$name/ answers from here"
else
  show "port 80" "http://$name/ does not answer from here: is port 80 forwarded?"
fi

# the address of https, tried here: the name sent to this machine itself, so that it does not
# depend on the router
https_status() {
  curl -s -o /dev/null -w '%{http_code}' --max-time 30 --resolve "$name:443:127.0.0.1" "https://$name/" 2> /dev/null
}
# whether https works: Shiny Server's first page, with a certificate that curl trusts, gives
# the same answer as from Shiny Server itself (404 too, where Shiny Server has no first page)
verify() {
  local direct status
  direct=$(curl -s -o /dev/null -w '%{http_code}' --max-time 30 "http://127.0.0.1:$shiny_port/" 2> /dev/null)
  if [ "${direct:-000}" = 000 ]; then
    echo "${red}Shiny Server does not answer on port $shiny_port: sudo systemctl status shiny-server says why${reset}"
    return 1
  fi
  # Apache may take a moment to load its new settings
  for _ in {1..15}; do
    status=$(https_status)
    [ "$status" = "$direct" ] && break
    sleep 1
  done
  if [ "$status" != "$direct" ]; then
    [ "${status:-000}" = 000 ] && status="no answer, or a certificate that curl does not trust"
    echo "${red}https://$name/ does not work here ($status; Shiny Server itself answers $direct):" \
      "sudo apache2ctl configtest, and /var/log/apache2/error.log, say why${reset}"
    return 1
  fi
  echo "${green}Shiny Server over https: $public/${reset}"
  echo "  http://$name/ redirects there, as does every port the router forwards to port 80"
  return 0
}

if [ ${#apt_packages[@]} -eq 0 ] && [ ${#missing_modules[@]} -eq 0 ] && [ ${#conflicts[@]} -eq 0 ] &&
  [ $certificate -eq 1 ] && [ $site_ok -eq 1 ]; then
  echo "Nothing to do: the site $site and the certificate for $name are there"
  verify
  exit $?
fi

echo "To do:"
[ ${#apt_packages[@]} -gt 0 ] && echo "  apt install ${apt_packages[*]}"
[ ${#missing_modules[@]} -gt 0 ] && echo "  Apache modules on: ${missing_modules[*]}"
for conflict in "${conflicts[@]}"; do
  echo "  turn off the site $conflict, which serves $name too"
  echo "    (sudo a2ensite $conflict turns it on again)"
done
if [ $site_ok -eq 0 ]; then
  echo "  the site $site, in $site_file:"
  echo "    https (port 443): to Shiny Server (port $shiny_port), websockets too"
  echo "    http (port 80): http://$name/ to $public/,"
  echo "      except Let's Encrypt's checks"
fi
if [ $certificate -eq 0 ]; then
  echo "  a certificate for $name from Let's Encrypt (certbot), which renews itself"
  echo "${yellow}  Let's Encrypt checks http://$name/ from the internet, so the router must"
  echo "  forward its port 80 to port 80 of this machine, now and at each renewal${reset}"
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

# Doing it
# sudo asks for the password here, once, where it needs one. Not sudo -v: that asks for it
# also where sudo runs commands without one (pi on Raspberry Pi OS)
if ! sudo true; then
  echo "${red}sudo did not run, so nothing was changed${reset}"; exit 1
fi
# sudo forgets the password after 15 minutes; this keeps it while the script runs
while kill -0 $$ 2> /dev/null; do sudo -n -v; sleep 60; done > /dev/null 2>&1 &
keep_sudo=$!
trap 'kill $keep_sudo 2> /dev/null' EXIT
failed() { echo "${red}$1 failed; the messages above say why${reset}"; exit 1; }

if [ ${#apt_packages[@]} -gt 0 ]; then
  sudo env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 update
  sudo env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 install -y "${apt_packages[@]}" ||
    failed "apt install"
fi
[ ${#missing_modules[@]} -gt 0 ] && { sudo a2enmod -q "${missing_modules[@]}" || failed "Turning on the Apache modules"; }

# writes the site, turns off the ones that clash, and has Apache read it; when Apache finds an
# error in it, the other sites are turned on again and the site off, so Apache stays as it was
write_site() {
  site_text "$1" | sudo tee "$site_file" > /dev/null || failed "Writing $site_file"
  for conflict in "${conflicts[@]}"; do sudo a2dissite -q "$conflict" > /dev/null; done
  sudo a2ensite -q "$site" > /dev/null
  if ! sudo apache2ctl configtest; then
    sudo a2dissite -q "$site" > /dev/null
    for conflict in "${conflicts[@]}"; do sudo a2ensite -q "$conflict" > /dev/null; done
    failed "Apache's check of its settings"
  fi
  sudo systemctl enable --now apache2 > /dev/null 2>&1
  sudo systemctl reload apache2 || failed "Reloading Apache"
}

sudo mkdir -p "$webroot/.well-known/acme-challenge"
if [ $certificate -eq 0 ]; then
  write_site 0
  echo
  banner "${bold}The certificate for $name, from Let's Encrypt${reset}"
  # a file of its own, fetched through the name first, as Let's Encrypt will; a failed check
  # there counts towards its limits (5 an hour)
  token=check-$$-$RANDOM
  echo ok | sudo tee "$webroot/.well-known/acme-challenge/$token" > /dev/null
  if [ "$(curl -s --max-time 10 "http://$name/.well-known/acme-challenge/$token" 2> /dev/null)" != ok ]; then
    echo "${yellow}http://$name/ does not reach this machine from here; Let's Encrypt may not reach it either" \
      "(unless the router only does not loop back). Trying anyway.${reset}"
  fi
  sudo rm -f "$webroot/.well-known/acme-challenge/$token"
  # named after the name, so that it is in $live; renewals reload Apache, so that it uses the
  # new certificate
  if ! sudo certbot certonly --webroot -w "$webroot" -d "$name" --cert-name "$name" --non-interactive \
    --agree-tos --register-unsafely-without-email --deploy-hook "systemctl reload apache2"; then
    echo "${red}No certificate. Let's Encrypt has to reach http://$name/ from the internet: the router"
    echo "must forward its port 80 to port 80 of this machine. Until then, http still goes to Shiny"
    echo "Server, as before. Run this again once it does.${reset}"
    exit 1
  fi
  certificate=1
fi
write_site 1
verify || exit 1
until=$(sudo openssl x509 -enddate -noout -in "$live/cert.pem" 2> /dev/null | sed 's/^notAfter=//')
echo "  The certificate${until:+ is valid until $until; it} renews itself (certbot.timer), while port 80" \
  "stays forwarded"
