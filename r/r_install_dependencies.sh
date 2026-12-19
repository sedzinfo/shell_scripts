#!/usr/bin/env bash
# Installs everything the R code of a repository needs: first the system
# packages (apt) that the R packages need to compile, then the R packages.
# On Windows (Git Bash) and macOS, R packages come ready built from CRAN, so
# there it installs only those.
# For an R package (a DESCRIPTION file) these are its Depends, Imports,
# LinkingTo and Suggests; for other repositories (analyses, Quarto sites) the
# packages that the .R/.Rmd/.qmd files load. It shows what is missing and asks
# before installing anything; what is already installed is left as it is.
# The repository's own package is not installed: r_install_all.sh installs it.
# The exit code is 1 if a package could not be installed.
#   r_install_dependencies.sh ~/GitHub/rwf
#   r_install_dependencies.sh                the repository of the current folder

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

case "${1:-}" in
  -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
esac

repo="${1:-.}"
repo="${repo/#\~/$HOME}"

# ask for the repository until one that exists is given (Tab completes paths, ~ works)
while [ ! -d "$repo" ]; do
  echo "Folder not found: $repo"
  read -e -r -p "Repository (empty to quit): " repo || exit 1
  [ -z "$repo" ] && exit 1
  repo="${repo/#\~/$HOME}"
done
repo=$(cd "$repo" && pwd)

# R itself, with the compilers that R packages need on Linux; without R it stops. Elsewhere
# only R: there R finds its compilers itself (Rtools on Windows), if it needs them at all
linux=0; [ "$(uname)" = Linux ] && linux=1
if [ $linux -eq 1 ]; then
  check_packages 'Rscript:r-base-dev:runs R and compiles packages' 'gcc:build-essential:C and C++ compiler' 'gfortran:gfortran:Fortran compiler'
else
  check_packages 'Rscript:r-base-dev:runs R'
fi
command -v Rscript > /dev/null || exit 1

# R's own library in the home folder, so no sudo is needed for R packages
Rscript -e 'dir.create(Sys.getenv("R_LIBS_USER"), recursive = TRUE, showWarnings = FALSE)'
export R_LIBS_USER
R_LIBS_USER=$(Rscript -e 'cat(Sys.getenv("R_LIBS_USER"))')

# pak works out the system packages and installs the R ones
if ! Rscript -e 'quit(status = !requireNamespace("pak", quietly = TRUE))' 2> /dev/null; then
  echo "The R package pak is needed to work out what to install."
  yes_no "Install pak now?" || exit 1
  Rscript -e 'install.packages("pak", lib = Sys.getenv("R_LIBS_USER"), repos = sprintf("https://r-lib.github.io/p/pak/stable/%s/%s/%s", .Platform$pkgType, R.Version()$os, R.Version()$arch))' || exit 1
fi

# the R package of the repository: a DESCRIPTION at its top, or else one folder down (rwf/rwf)
if [ -f "$repo/DESCRIPTION" ]; then
  description="$repo/DESCRIPTION"
else
  description=$(find "$repo" -mindepth 2 -maxdepth 2 -name DESCRIPTION -not -path "*/.git/*" -not -path "*.Rcheck/*" -not -path "*/renv/*" | sort | head -1)
fi

# pak knows Ubuntu and Debian but not the systems built on them (Linux Mint,
# Pop!_OS, ...), so those are given as the Ubuntu version they are built on
platform=""
if [ -r /etc/os-release ]; then
  . /etc/os-release
  case "${UBUNTU_CODENAME:-}" in
    noble) platform=ubuntu-24.04 ;;
    jammy) platform=ubuntu-22.04 ;;
    focal) platform=ubuntu-20.04 ;;
    *)     [ "$ID" = "ubuntu" ] || [ "$ID" = "debian" ] && platform="$ID-$VERSION_ID" ;;
  esac
  # Raspberry Pi OS calls itself raspbian on older versions
  [ -z "$platform" ] && [ "$ID" = "raspbian" ] && platform="debian-$VERSION_ID"
fi

banner "Working out what $(basename "$repo") needs (this takes a minute)"
# R's temporary files go in a folder that is deleted at the end: pak leaves about 80 MB there
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
export TMPDIR="$tmp"
list="$tmp/list"
# writes three kinds of lines to $list:
#   R <package>                an R package that is not installed
#   APT <package>              a system package the R packages need
#   POST <command>             a command to run after the system packages (e.g. R CMD javareconf)
# The code runs from a file: Rscript on Windows (Git Bash) runs only the first line of the code
# after -e
cat > "$tmp/needs.R" << 'EOF'
  repo <- Sys.getenv("REPO"); description <- Sys.getenv("DESCRIPTION_FILE"); platform <- Sys.getenv("PLATFORM")
  if (nzchar(description)) {
    fields <- c("Depends", "Imports", "LinkingTo", "Suggests")
    d <- read.dcf(description, fields = fields)
    wanted <- unlist(lapply(d[!is.na(d)], function(x) trimws(sub("\\(.*", "", strsplit(x, ",")[[1]]))))
    cat("From", sub(paste0(dirname(repo), "/"), "", description), "\n")
  } else {
    # pak reads the library() and :: calls itself, so nothing is installed for it
    if ("scan_deps" %in% getNamespaceExports("pak")) {
      wanted <- unique(pak::scan_deps(repo, root = repo)$package)
    } else if (requireNamespace("renv", quietly = TRUE)) {
      wanted <- unique(renv::dependencies(repo, progress = FALSE, quiet = TRUE)$Package)
    } else {
      stop("this pak is too old to read the files: pak::pak_update() updates it", call. = FALSE)
    }
    cat("From the library() and :: calls of the .R/.Rmd/.qmd files\n")
  }
  base <- rownames(installed.packages(priority = "base"))
  own <- if (nzchar(description)) read.dcf(description, fields = "Package")[1] else character()
  wanted <- setdiff(unique(wanted[nzchar(wanted)]), c("R", base, own))
  missing <- wanted[!vapply(wanted, function(p) nzchar(system.file(package = p)), logical(1))]
  cat(length(wanted), "R packages needed,", length(missing), "not installed\n")
  out <- if (length(missing)) paste("R", missing) else character()
  # the system packages, for all wanted packages and what they depend on: only on Linux, the
  # only system pak knows them for (R packages for Windows and macOS come ready built); pak
  # refuses an empty list
  if (Sys.info()[["sysname"]] == "Linux" && length(wanted)) {
    s <- tryCatch(
      if (nzchar(platform)) pak::pkg_sysreqs(wanted, dependencies = NA, sysreqs_platform = platform)
      else pak::pkg_sysreqs(wanted, dependencies = NA),
      error = function(e) { cat("Could not work out the system packages for this system:", conditionMessage(e), "\n"); NULL })
    if (is.null(s)) out <- c(out, "UNKNOWN system packages")
    if (!is.null(s)) {
      apt <- unlist(strsplit(sub(".*install\\s+", "", grep("install", s$install_scripts, value = TRUE)), "\\s+"))
      # paste() of nothing would still give "APT ", a line without a package
      apt <- apt[nzchar(apt)]
      out <- c(out, if (length(apt)) paste("APT", apt), if (length(s$post_install)) paste("POST", s$post_install))
    }
  }
  writeLines(out, Sys.getenv("OUT"))
EOF
REPO="$repo" DESCRIPTION_FILE="$description" OUT="$list" PLATFORM="$platform" Rscript "$tmp/needs.R" || exit 1

# 1. system packages: only the ones not installed yet, and only on Linux (see above)
missing_apt=()
while read -r kind name; do
  [ "$kind" = "APT" ] && [ -n "$name" ] || continue
  dpkg-query -W -f='${Status}' "$name" 2> /dev/null | grep -q "install ok installed" && continue
  # pandoc and Java are often there without these packages (pandoc from
  # RStudio or a download, Java as openjdk-21-jdk), which is just as good
  [ "$name" = "pandoc" ] && command -v pandoc > /dev/null && continue
  [ "$name" = "default-jdk" ] && command -v javac > /dev/null && continue
  missing_apt+=("$name")
done < "$list"
if [ $linux -eq 0 ]; then
  # none on Windows and macOS, and nothing said about them, as in r_install_dependencies.ps1
  :
elif grep -q '^UNKNOWN ' "$list"; then
  echo "System packages: not known (see above), so none are installed"
elif [ ${#missing_apt[@]} -eq 0 ]; then
  echo "System packages: all installed"
elif command -v apt-get > /dev/null; then
  echo "System packages not installed (${#missing_apt[@]}):"
  printf '  %s\n' "${missing_apt[@]}"
  if yes_no "Install them with sudo apt install?"; then
    sudo apt update && sudo apt install -y "${missing_apt[@]}"
    # e.g. R CMD javareconf, so that R finds the Java just installed (rJava)
    grep '^POST ' "$list" | cut -d' ' -f2- | while read -r command; do sudo $command; done
  fi
else
  echo "Install these system packages with the package manager of this system:"
  printf '  %s\n' "${missing_apt[@]}"
fi

# 2. R packages
mapfile -t missing_r < <(awk '$1 == "R" && $2 != "" {print $2}' "$list")
if [ ${#missing_r[@]} -eq 0 ]; then
  echo "R packages: all installed"
else
  echo "R packages not installed (${#missing_r[@]}):"
  printf '  %s\n' "${missing_r[@]}" | column -c 80
  if yes_no "Install them (into $R_LIBS_USER)?"; then
    # system packages are handled above, so pak does not try to run sudo itself
    if ! Rscript -e 'options(pkg.sysreqs = FALSE); pak::pkg_install(commandArgs(TRUE), ask = FALSE, lib = Sys.getenv("R_LIBS_USER"))' "${missing_r[@]}"; then
      echo "${red}Installing the R packages failed; the messages above say why${reset}"
      exit 1
    fi
  fi
fi

# the repository's own package is for r_install_all.sh, which installs it again after
# each change; with the folder when the repository is not in ~/GitHub
if [ -n "$description" ]; then
  own=$(package_name "$description")
  folder=""
  [ "$(dirname "$repo")" = "$HOME/GitHub" ] || folder="$(dirname "$repo") "
  echo "Next: r_install_all.sh $folder$own installs $own itself"
fi
