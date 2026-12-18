#!/usr/bin/env bash
# The part of r/r_install_dependencies_all.sh (and .ps1) that runs on the Linux machine the R
# packages go on: run there directly, or sent over ssh packed into the command line, so that
# machine needs no copy of it. It is not run by hand.
#   r_dependencies_server.sh [--check] [--yes] PACKAGES
# PACKAGES is a list written with commas (the command line of Windows changes words in
# quotes). It installs the ones that are not in the library of all users
# (/usr/local/lib/R/site-library), which you and Shiny Server's user (shiny) both see, with
# the system packages (apt) they need to compile and run. Those are worked out by the R
# package pak, which is used from a temporary folder when R does not have it. Packages that
# are installed are left as they are. It shows what is missing and asks before installing.
# The exit code is 1 if R is missing or a package could not be installed.

check=0; yes=0
while [ $# -gt 0 ]; do
  case "$1" in
    --check) check=1 ;;
    --yes)   yes=1 ;;
    *)       break ;;
  esac
  shift
done
packages=$1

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
totals() {  # packages, succeeded, failed, nothing done, [would install]
  local second=${5:-succeeded} last='nothing done'
  [ -n "${5:-}" ] && last='nothing to do'
  printf '  %s%s   %s   failed   %s%s\n' "$grey" "$1" "$second" "$last" "$reset"
  printf '  %*d   %s   %s   %*d\n' ${#1} $(($2 + $3 + $4)) \
    "$(number "$2" ${#second} "$green")" "$(number "$3" 6 "$red")" ${#last} "$4"
}
yes_no() {
  local answer
  read -r -p "$1 [y/N]: " answer
  [[ "$answer" =~ ^[Yy]([Ee][Ss])?$ ]]
}

if [ "$(uname -s)" != Linux ]; then
  echo "This installs on Linux, not on $(uname -s)"; exit 1
fi
if ! command -v Rscript > /dev/null; then
  echo "${red}R is not installed on $(hostname): setup/shiny_server_install.sh (or setup/machine_new.sh on a PC) installs it${reset}"
  exit 1
fi
if [ -z "$packages" ] || [ "$packages" = - ]; then
  echo "No R packages were given"; exit 1
fi

lib=/usr/local/lib/R/site-library
arch=$(dpkg --print-architecture 2> /dev/null || uname -m)
release=$(. /etc/os-release 2> /dev/null && echo "${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}")
system=$(. /etc/os-release 2> /dev/null && echo "${PRETTY_NAME:-}")
# the machine is the title of what follows, below what the script that sent this part showed
echo
banner "${bold}$(hostname)${reset}: ${system:-Linux}, $arch, R $(Rscript -e 'cat(format(getRversion()))' 2> /dev/null)"

# pak knows Ubuntu and Debian but not the systems built on them (Linux Mint, Pop!_OS, ...),
# so those are given as the Ubuntu version they are built on (as in r_install_dependencies.sh)
platform=""
if [ -r /etc/os-release ]; then
  platform=$(
    . /etc/os-release
    case "${UBUNTU_CODENAME:-}" in
      noble) echo ubuntu-24.04 ;;
      jammy) echo ubuntu-22.04 ;;
      focal) echo ubuntu-20.04 ;;
      *)
        if [ "$ID" = ubuntu ] || [ "$ID" = debian ]; then echo "$ID-$VERSION_ID"
        elif [ "$ID" = raspbian ]; then echo "debian-$VERSION_ID"; fi ;;
    esac
  )
fi

# ready built by Posit on a PC, for this release; compiled from CRAN's sources otherwise
# (Posit builds none for the Raspberry Pi)
repos=https://cloud.r-project.org
if [ "$arch" = amd64 ] && [ -n "$release" ] && command -v curl > /dev/null &&
  curl -fsIL --max-time 30 "https://packagemanager.posit.co/cran/__linux__/$release/latest/src/contrib/PACKAGES" > /dev/null 2>&1; then
  repos="https://packagemanager.posit.co/cran/__linux__/$release/latest"
fi

tmp=$(mktemp -d)
chmod 755 "$tmp"
trap 'rm -rf "$tmp"' EXIT

echo "Working out what is missing and what it needs (this takes a minute) ..."
# writes lines to $tmp/plan:
#   R <package>      an R package that the library of all users does not have
#   APT <package>    a system package that those need
#   POST <command>   a command to run after the system packages (R CMD javareconf)
#   UNKNOWN <why>    the system packages could not be worked out
# Missing means: not in the libraries Shiny Server's user sees (yours is left out).
# TMPDIR: pak leaves about 80 MB in R's temporary folder, which is in $tmp and so deleted too
env -u R_LIBS PACKAGES="$packages" PLATFORM="$platform" OUT="$tmp/plan" TMP_LIB="$tmp/pak" TMPDIR="$tmp" R_LIBS_USER=/nonexistent \
  Rscript --no-init-file -e '
  wanted <- strsplit(Sys.getenv("PACKAGES"), ",")[[1]]
  missing <- wanted[!nzchar(vapply(wanted, function(p) system.file(package = p), ""))]
  out <- if (length(missing)) paste("R", missing) else character()
  cat(length(wanted), "R packages needed,", length(missing), "not installed for all users\n")
  if (length(missing)) {
    # pak: the one R has (also in your library), or a ready-built copy in a temporary folder.
    # Your library only of this version of R: an older R has its own (~/R/*-library/4.4),
    # whose pak was built for that R and may not load in this one
    yours <- Sys.glob(file.path("~/R", "*-library", sub("^([0-9]+\\.[0-9]+).*", "\\1", getRversion())))
    has_pak <- requireNamespace("pak", quietly = TRUE, lib.loc = c(.libPaths(), yours))
    if (!has_pak) {
      dir.create(Sys.getenv("TMP_LIB"), showWarnings = FALSE)
      try(suppressWarnings(utils::install.packages("pak", lib = Sys.getenv("TMP_LIB"), quiet = TRUE,
        repos = sprintf("https://r-lib.github.io/p/pak/stable/%s/%s/%s", .Platform$pkgType, R.Version()$os, R.Version()$arch))),
        silent = TRUE)
      has_pak <- requireNamespace("pak", quietly = TRUE, lib.loc = Sys.getenv("TMP_LIB"))
      if (has_pak) .libPaths(c(Sys.getenv("TMP_LIB"), .libPaths()))
    } else {
      .libPaths(c(.libPaths(), yours))
    }
    if (!has_pak) {
      out <- c(out, "UNKNOWN pak could not be installed for this machine")
    } else {
      options(repos = c(CRAN = "https://cloud.r-project.org"))
      platform <- Sys.getenv("PLATFORM")
      # without the messages of pak about its metadata
      sysreqs <- function(p) tryCatch(suppressMessages(
        if (nzchar(platform)) pak::pkg_sysreqs(p, dependencies = NA, sysreqs_platform = platform)
        else pak::pkg_sysreqs(p, dependencies = NA)),
        error = function(e) e)
      # all at once; when that fails (one package that is not on CRAN is enough), one by one
      found <- list(sysreqs(missing))
      if (inherits(found[[1]], "error")) {
        found <- lapply(missing, sysreqs)
        failed <- vapply(found, inherits, logical(1), "error")
        if (all(failed)) {
          out <- c(out, paste("UNKNOWN", gsub("\\s+", " ", conditionMessage(found[[1]]))))
        } else if (any(failed)) {
          cat("Not found by pak, so their system packages are not known:", missing[failed], "\n")
        }
        found <- found[!failed]
      }
      for (s in found) {
        # as.character: with no system packages, unlist gives NULL, which startsWith refuses
        apt <- as.character(unlist(strsplit(sub(".*install\\s+", "", grep("install", s$install_scripts, value = TRUE)), "\\s+")))
        apt <- apt[nzchar(apt) & !startsWith(apt, "-")]
        out <- c(out, if (length(apt)) paste("APT", unique(apt)), if (length(s$post_install)) paste("POST", s$post_install))
      }
      out <- unique(out)
    }
  }
  writeLines(out, Sys.getenv("OUT"))
' || { echo "${red}R could not work out what is missing${reset}"; exit 1; }

mapfile -t missing_r < <(awk '$1 == "R" {print $2}' "$tmp/plan")
missing_apt=()
while read -r kind name; do
  [ "$kind" = APT ] && [ -n "$name" ] || continue
  dpkg-query -W -f='${Status}' "$name" 2> /dev/null | grep -q "install ok installed" && continue
  # pandoc and Java are often there without these packages, which is just as good
  [ "$name" = pandoc ] && command -v pandoc > /dev/null && continue
  [ "$name" = default-jdk ] && command -v javac > /dev/null && continue
  missing_apt+=("$name")
done < "$tmp/plan"

# for the table at the end: the packages that are there already, for which nothing is done
present=$(($(tr ',' '\n' <<< "$packages" | grep -c .) - ${#missing_r[@]}))
would=""; [ $check -eq 1 ] && would="would install"
if [ ${#missing_r[@]} -eq 0 ]; then
  echo "${green}Nothing to install: every R package is in the library of all users${reset}"
  echo
  banner "${bold}Summary${reset}"
  totals packages 0 0 $present "$would"
  exit 0
fi
echo "R packages to install into $lib (${#missing_r[@]}):"
printf '  %s\n' "${missing_r[@]}" | column -c 88
if grep -q '^UNKNOWN ' "$tmp/plan"; then
  echo "${yellow}System packages: not known ($(awk '$1 == "UNKNOWN" {sub(/^UNKNOWN /, ""); print; exit}' "$tmp/plan")),"
  echo "so none are installed; a package that needs one fails, and its message names it${reset}"
elif [ ${#missing_apt[@]} -gt 0 ]; then
  echo "System packages they need, with apt (${#missing_apt[@]}):"
  printf '  %s\n' "${missing_apt[@]}" | column -c 88
fi
if [ "$repos" = https://cloud.r-project.org ]; then
  echo "  compiled from CRAN's sources: this takes a while$([ "$arch" != amd64 ] && echo ", hours for many packages on a Raspberry Pi")"
else
  echo "  ready built by Posit for $release"
fi

if [ $check -eq 1 ]; then
  echo "Nothing was installed (--check)"
  echo
  banner "${bold}Summary${reset}"
  totals packages ${#missing_r[@]} 0 $present "$would"
  exit 0
fi
if [ $yes -eq 0 ]; then
  if [ ! -t 0 ]; then
    echo "Not a terminal, so nothing can be asked: add --yes to install"; exit 1
  fi
  yes_no "Install?" || { echo "Nothing was installed"; exit 0; }
fi

# sudo asks for the password here, once, where it needs one, and keeps it while this runs
if ! sudo true; then
  echo "${red}sudo did not run, so nothing was installed${reset}"; exit 1
fi
while kill -0 $$ 2> /dev/null; do sudo -n -v; sleep 60; done > /dev/null 2>&1 &
keep_sudo=$!
trap 'kill $keep_sudo 2> /dev/null; rm -rf "$tmp"' EXIT

status=0; apt_failed=0
if [ ${#missing_apt[@]} -gt 0 ] && ! grep -q '^UNKNOWN ' "$tmp/plan"; then
  echo
  banner "${bold}apt install ${missing_apt[*]}${reset}"
  # without questions, waiting up to 2 minutes while another program uses apt
  sudo env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 update ||
    echo "${yellow}apt update reported errors (see above); going on${reset}"
  if sudo env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 install -y \
    --no-install-recommends "${missing_apt[@]}"; then
    # such as R CMD javareconf, so that R finds the Java just installed (rJava)
    grep '^POST ' "$tmp/plan" | cut -d' ' -f2- | while read -r command; do
      # shellcheck disable=SC2086 # the command is split into its words on purpose
      sudo $command
    done
  else
    echo "${red}apt install failed; the R packages that need these will fail too${reset}"; status=1; apt_failed=1
  fi
fi

echo
banner "${bold}R packages, into $lib${reset}"
# for all users; the user agent tells Posit's package manager which ready-built packages fit
# this R. A package that fails does not stop the others; those that did are in $tmp/failed
if ! printf '%s\n' "${missing_r[@]}" | sudo env -u R_LIBS R_LIBS_USER=/nonexistent Rscript --no-init-file -e "
  options(repos = c(CRAN = '$repos'), HTTPUserAgent = sprintf('R/%s R (%s)', getRversion(),
    paste(getRversion(), R.version[['platform']], R.version[['arch']], R.version[['os']])))
  packages <- readLines(file('stdin'))
  lib <- '$lib'
  dir.create(lib, recursive = TRUE, showWarnings = FALSE)
  install.packages(packages, lib = lib, Ncpus = max(1L, parallel::detectCores() - 1L))
  missing <- packages[!nzchar(vapply(packages, function(p) system.file(package = p), ''))]
  writeLines(missing, '$tmp/failed')
  if (length(missing)) {
    message('Not installed: ', paste(missing, collapse = ', '), ' (the messages above say why)')
    quit(status = 1)
  }"; then
  status=1
fi
# all of them, when R ended before it could tell
failed=("${missing_r[@]}")
[ -f "$tmp/failed" ] && mapfile -t failed < "$tmp/failed"

echo
banner "${bold}Summary${reset}"
[ ${#failed[@]} -gt 0 ] && echo "${red}Not installed: ${failed[*]}${reset}"
[ $apt_failed -eq 1 ] && echo "${red}System packages could not be installed${reset}"
[ $status -ne 0 ] && echo
totals packages $((${#missing_r[@]} - ${#failed[@]})) ${#failed[@]} $present
exit $status
