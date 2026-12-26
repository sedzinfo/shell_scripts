#!/usr/bin/env bash
# The part of r/r_install_dependencies_all.sh and r/r_shiny_deploy_all.sh (and their .ps1)
# that runs on the Linux machine the R packages go on: run there directly, or sent over ssh
# packed into the command line, so that machine needs no copy of it. It is not run by hand.
#   r_dependencies_server.sh [--check] [--yes] [--list] PACKAGES
# PACKAGES is a list written with commas (the command line of Windows changes words in
# quotes), or - for none. It checks them and all they need at any depth (Depends, Imports,
# LinkingTo) as Shiny Server's user (shiny) sees them: in the libraries of all users, not in
# yours. A package is to install or reinstall when it is missing, does not load (pkgload: when
# its load_all() fails) or is too old for another package, or when it is in the library of all
# users (/usr/local/lib/R/site-library) with compiled code built under another version of R.
# It installs those into that library, which you and shiny both see, with the system packages
# (apt) they need to compile and run. Those are worked out by the R package pak, which is used
# from a temporary folder when R does not have it. It shows what it would install and why,
# asks first, and checks again afterwards. A package that does not load only because one it
# needs has a problem is not installed again: the check afterwards tells whether it loads.
# --list installs nothing and asks nothing: it prints what it finds, one fact a line, for
# r_shiny_deploy_all, and its exit code is 1 only when it could not check:
#   tree N                        the number of packages checked: PACKAGES and all they need
#   problem NAME KIND USERS TEXT  one to install: KIND is missing, broken, old or stale; USERS
#                                 are those of PACKAGES that need it, and TEXT says why
#   blocked NAME USERS ROOTS      one that does not load until the problems ROOTS are fixed
# The exit code is 1 if R is missing, or a package could not be installed or still does not
# work.

check=0; yes=0; list=0
while [ $# -gt 0 ]; do
  case "$1" in
    --check) check=1 ;;
    --yes)   yes=1 ;;
    --list)  list=1 ;;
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
  # --list says that there is nothing to check as a tree of no packages
  [ $list -eq 1 ] && { echo "tree 0"; exit 0; }
  echo "No R packages were given"; exit 1
fi

lib=/usr/local/lib/R/site-library
tmp=$(mktemp -d)
chmod 755 "$tmp"
trap 'rm -rf "$tmp"' EXIT

# The check, in R: it writes the lines of --list to the file OUT. It runs from a file, so that
# nothing in it is changed by the shell
cat > "$tmp/check.R" << 'EOF'
  # The packages of PACKAGES and all they need, checked as R loads them. The input comes in
  # environment variables:
  #   PACKAGES  the packages, written with commas
  #   LIB       the library these scripts install into: its compiled packages must fit this R
  #   OUT       the file for the lines of --list
  #   PROGRESS  a file that names the package being loaded, which tells which one it was when
  #             R itself stops
  # Plain quotes and no colors in the messages, which become the reasons it gives
  options(useFancyQuotes = FALSE, cli.unicode = FALSE, cli.num_colors = 1L)
  wanted <- unique(trimws(strsplit(Sys.getenv("PACKAGES"), ",")[[1]]))
  wanted <- wanted[nzchar(wanted) & wanted != "-"]
  lib <- normalizePath(Sys.getenv("LIB"), winslash = "/", mustWork = FALSE)
  progress <- Sys.getenv("PROGRESS")
  # a package needs the packages these fields name: Depends and Imports to load, LinkingTo
  # only to be compiled
  fields <- c("Depends", "Imports", "LinkingTo")
  load_fields <- c("Depends", "Imports")

  # the packages R has: the first copy of each in .libPaths(), which is the one R loads
  installed <- utils::installed.packages(noCache = TRUE)
  installed <- installed[!duplicated(installed[, "Package"]), , drop = FALSE]
  rownames(installed) <- installed[, "Package"]
  names_installed <- rownames(installed)
  # R itself and the packages that come with it (Priority base) are left out
  left_out <- c("R", installed[installed[, "Priority"] %in% "base", "Package"])
  wanted <- setdiff(wanted, left_out)

  # the packages a field of a DESCRIPTION names, with the versions they need: name, op and
  # version, which are NA when any version will do
  split_field <- function(text) {
    items <- if (is.na(text)) character() else trimws(strsplit(gsub("\\s+", " ", text), ",")[[1]])
    pattern <- "^([A-Za-z0-9.]+) ?(\\( ?([<>=!]+) ?([^ )]+) ?\\))?.*$"
    items <- items[grepl(pattern, items)]
    result <- data.frame(
      name = sub(pattern, "\\1", items),
      op = sub(pattern, "\\3", items),
      version = sub(pattern, "\\4", items),
      stringsAsFactors = FALSE
    )
    result$op[!nzchar(result$op)] <- NA
    result$version[is.na(result$op)] <- NA
    return(result)
  }

  # what an installed package needs, as split_field gives it, with the field of each
  needs <- new.env()
  read_needs <- function(package) {
    if (is.null(needs[[package]])) {
      result <- do.call(rbind, lapply(fields, function(field) {
        named <- split_field(installed[package, field])
        named$field <- rep(field, nrow(named))
        return(named)
      }))
      needs[[package]] <- result[!result$name %in% left_out, , drop = FALSE]
    }
    return(needs[[package]])
  }

  # the packages a package needs through some fields, and what those need in turn, as far as
  # they are installed: a missing package has no DESCRIPTION to read
  find_needed <- function(package, through = fields) {
    found <- character()
    queue <- package
    while (length(queue) > 0) {
      current <- queue[1]
      queue <- queue[-1]
      if (!current %in% names_installed) next
      needed <- read_needs(current)
      new <- setdiff(needed$name[needed$field %in% through], c(found, package))
      found <- c(found, new)
      queue <- c(queue, new)
    }
    return(found)
  }

  # whether a version meets a requirement such as >= 1.2; it does when either cannot be read
  check_version <- function(version, op, needed) {
    version <- package_version(version, strict = FALSE)
    needed <- package_version(needed, strict = FALSE)
    if (is.na(version) || is.na(needed)) {
      return(TRUE)
    }
    result <- switch(op,
      ">=" = version >= needed,
      ">" = version > needed,
      "==" = version == needed,
      "<=" = version <= needed,
      "<" = version < needed,
      "!=" = version != needed,
      TRUE
    )
    return(isTRUE(result))
  }

  # an error message for one line of text: plain ASCII (a ? for each other character), without
  # the call of an .onLoad that failed or the path of a shared object that did not load, cut to
  # 90 characters
  tidy_reason <- function(text) {
    text <- gsub("\033\\[[0-9;]*m", "", text, useBytes = TRUE)
    for (quote in c("\u2018", "\u2019")) text <- gsub(quote, "'", text, fixed = TRUE, useBytes = TRUE)
    for (quote in c("\u201c", "\u201d")) text <- gsub(quote, "\"", text, fixed = TRUE, useBytes = TRUE)
    text <- gsub("[[:space:]]+", " ", text, useBytes = TRUE)
    if (validUTF8(text)) {
      codes <- utf8ToInt(text)
      codes[codes < 32 | codes > 126] <- utf8ToInt("?")
      text <- intToUtf8(codes)
    } else {
      text <- gsub("[^\\x20-\\x7e]", "?", text, perl = TRUE, useBytes = TRUE)
    }
    text <- trimws(text)
    text <- sub("^\\.onLoad failed in loadNamespace\\(\\) for '[^']*', details: call: .*? error: ",
      ".onLoad failed: ", text,
      perl = TRUE
    )
    parts <- regmatches(text, regexec("^(.*)unable to load shared object '([^']*)': (.*)$", text))[[1]]
    if (length(parts) == 4) {
      why <- parts[4]
      if (startsWith(why, paste0(parts[3], ": "))) why <- substring(why, nchar(parts[3]) + 3)
      text <- paste0(parts[2], why)
    }
    if (nchar(text) > 90) text <- paste0(substr(text, 1, 87), "...")
    return(text)
  }

  # the tree: the packages of PACKAGES and all they need; and for each package of it, those of
  # PACKAGES whose tree it is in
  reached <- lapply(setNames(wanted, wanted), find_needed)
  tree <- unique(c(wanted, unlist(reached, use.names = FALSE)))
  users <- setNames(rep(list(character()), length(tree)), tree)
  for (top in wanted) {
    for (package in c(top, reached[[top]])) users[[package]] <- c(users[[package]], top)
  }
  present <- tree[tree %in% names_installed]
  absent <- setdiff(tree, present)
  # the installed packages that name each missing one
  needed_by <- list()
  for (package in present) {
    for (name in intersect(read_needs(package)$name, absent)) {
      needed_by[[name]] <- c(needed_by[[name]], package)
    }
  }

  # Each package is loaded after all it needs, so that one that does not load gives its own
  # error, not that of a package it needs. NA: it loads. Messages and warnings are left out,
  # and what a package prints goes to the log of the script, not to OUT
  load_needs <- lapply(setNames(present, present), function(package) {
    needed <- read_needs(package)
    return(intersect(needed$name[needed$field %in% load_fields], present))
  })
  waiting <- present
  load_order <- character()
  while (length(waiting) > 0) {
    ready <- waiting[vapply(waiting, function(package) all(load_needs[[package]] %in% load_order), logical(1))]
    # a loop of needs, which R does not allow anyway: one of them first
    if (length(ready) == 0) ready <- waiting[1]
    ready <- sort(ready, method = "radix")
    load_order <- c(load_order, ready)
    waiting <- setdiff(waiting, ready)
  }
  reason <- setNames(rep(NA_character_, length(present)), present)
  for (package in load_order) {
    if (nzchar(progress)) writeLines(package, progress)
    reason[package] <- tryCatch(
      {
        suppressWarnings(suppressMessages(loadNamespace(package)))
        NA_character_
      },
      error = function(e) conditionMessage(e)
    )
  }
  # The golem apps start with pkgload::load_all(), which can fail although pkgload loads, as
  # pkgload 1.5.0 does next to rlang 1.3.0. It is tried on a package made for it, with one
  # function
  load_all_reason <- NA_character_
  if ("pkgload" %in% present && is.na(reason["pkgload"])) {
    if (nzchar(progress)) writeLines("pkgload", progress)
    folder <- file.path(tempdir(), "loadallcheck")
    dir.create(file.path(folder, "R"), recursive = TRUE, showWarnings = FALSE)
    writeLines(c(
      "Package: loadallcheck", "Version: 0.0.1", "Title: Checks load_all()",
      "Description: Checks that load_all() works.", "License: GPL-3"
    ), file.path(folder, "DESCRIPTION"))
    writeLines("export(check_load_all)", file.path(folder, "NAMESPACE"))
    writeLines("check_load_all <- function() TRUE", file.path(folder, "R", "check.R"))
    load_all_reason <- tryCatch(
      {
        suppressWarnings(suppressMessages(pkgload::load_all(folder,
          quiet = TRUE, export_all = FALSE, helpers = FALSE, attach_testthat = FALSE
        )))
        NA_character_
      },
      error = function(e) conditionMessage(e)
    )
  }
  if (nzchar(progress)) unlink(progress)

  # the version requirements of the installed packages of the tree that the installed
  # versions do not meet: name, the package that states it (by), op, version and field
  unmet <- data.frame(
    name = character(), by = character(), op = character(), version = character(),
    field = character(), stringsAsFactors = FALSE
  )
  for (package in sort(present, method = "radix")) {
    needed <- read_needs(package)
    needed <- needed[!is.na(needed$op) & needed$name %in% present, , drop = FALSE]
    for (i in seq_len(nrow(needed))) {
      if (!check_version(installed[needed$name[i], "Version"], needed$op[i], needed$version[i])) {
        unmet[nrow(unmet) + 1, ] <- c(needed$name[i], package, needed$op[i], needed$version[i], needed$field[i])
      }
    }
  }

  # Each package gets at most one problem, the first of these that fits it
  kind <- setNames(rep(NA_character_, length(tree)), tree)
  text <- kind
  for (package in absent) {
    kind[package] <- "missing"
    text[package] <- if (package %in% wanted) {
      "missing"
    } else {
      paste0("missing (needed by ", sort(needed_by[[package]], method = "radix")[1], ")")
    }
  }
  # one that does not load is broken when all it needs to load (at any depth) is there and
  # loads, in the versions it needs: it is a cause, not a victim
  failed <- present[!is.na(reason[present])]
  for (package in failed) {
    below <- find_needed(package, load_fields)
    if (!any(below %in% c(absent, failed)) && !any(unmet$by == package & unmet$field %in% load_fields)) {
      kind[package] <- "broken"
      text[package] <- paste("does not load:", tidy_reason(reason[package]))
    }
  }
  if (!is.na(load_all_reason)) {
    kind["pkgload"] <- "broken"
    text["pkgload"] <- paste("does not work: load_all() fails:", tidy_reason(load_all_reason))
  }
  # too old for another package of the tree (or too new, for one that needs < or <=)
  for (i in seq_len(nrow(unmet))) {
    package <- unmet$name[i]
    if (!is.na(kind[package])) next
    current <- installed[package, "Version"]
    op <- unmet$op[i]
    newer <- package_version(current) > package_version(unmet$version[i])
    word <- if (op == "!=") {
      "the wrong version"
    } else if (op %in% c("<", "<=") || (op == "==" && newer)) {
      "too new"
    } else {
      "too old"
    }
    kind[package] <- "old"
    text[package] <- paste0(word, ": ", current, ", ", unmet$by[i], " needs ", op, " ", unmet$version[i])
  }
  # compiled code built under another R x.y, in the library these scripts install into; the
  # libraries of apt are left to apt
  this_r <- paste(R.version$major, sub("\\..*$", "", R.version$minor), sep = ".")
  lib_path <- setNames(normalizePath(installed[, "LibPath"], winslash = "/", mustWork = FALSE), names_installed)
  for (package in present) {
    if (!is.na(kind[package]) || lib_path[package] != lib) next
    built <- sub("^R ([0-9]+\\.[0-9]+).*$", "\\1", installed[package, "Built"])
    compiled <- isTRUE(tolower(installed[package, "NeedsCompilation"]) == "yes") ||
      dir.exists(file.path(installed[package, "LibPath"], package, "libs"))
    if (compiled && grepl("^[0-9]+\\.[0-9]+$", built) && built != this_r) {
      kind[package] <- "stale"
      text[package] <- paste0("built under R ", built, ", this is R ", this_r, " (compiled code)")
    }
  }
  # One that does not load only because of the problems of packages it needs is blocked: it
  # is not installed again, but checked again once those are. Its roots are those problem
  # packages: missing, not loading, or too old for a package on the way
  problems <- names(kind)[!is.na(kind)]
  blocked <- setdiff(failed, problems)
  roots <- list()
  for (package in blocked) {
    below <- find_needed(package, load_fields)
    found <- below[below %in% problems & below %in% c(absent, failed)]
    on_the_way <- unmet$by %in% c(package, below) & unmet$field %in% load_fields
    found <- sort(unique(c(found, intersect(unmet$name[on_the_way], problems))), method = "radix")
    roots[[package]] <- found
    # none can only come from a loop of needs: then it is broken itself
    if (length(found) == 0) {
      kind[package] <- "broken"
      text[package] <- paste("does not load:", tidy_reason(reason[package]))
    }
  }
  problems <- names(kind)[!is.na(kind)]
  blocked <- sort(setdiff(blocked, problems), method = "radix")

  problems <- problems[order(match(kind[problems], c("missing", "broken", "old", "stale")), problems, method = "radix")]
  join <- function(packages) paste(sort(unique(packages), method = "radix"), collapse = ",")
  writeLines(c(
    paste("tree", length(tree)),
    vapply(problems, function(package) {
      paste("problem", package, kind[package], join(users[[package]]), text[package])
    }, ""),
    vapply(blocked, function(package) {
      paste("blocked", package, join(users[[package]]), join(roots[[package]]))
    }, "")
  ), Sys.getenv("OUT"))
EOF

# runs the check as Shiny Server's user (shiny) sees the packages: without R_LIBS, your own
# library (R_LIBS_USER) and your ~/.Renviron, which could name another, and in English, as its
# reasons are shown. Its lines go to the file $1. When it fails, it prints one line that says
# why and returns 1. TMPDIR: R's temporary folder is in $tmp, so it is deleted at the end too
run_check() {
  local last
  rm -f "$tmp/loading"
  if env -u R_LIBS R_LIBS_USER=/nonexistent R_ENVIRON_USER=/nonexistent LANGUAGE=en NO_COLOR=1 \
    PACKAGES="$packages" LIB="$lib" OUT="$1" PROGRESS="$tmp/loading" TMPDIR="$tmp" \
    Rscript --no-init-file "$tmp/check.R" > "$tmp/check.log" 2>&1 && [ -s "$1" ]; then
    return 0
  fi
  last=$(grep -v '^Execution halted' "$tmp/check.log" | sed 's/^[[:space:]]*//' | grep . | tail -n 1)
  if [ -s "$tmp/loading" ]; then
    echo "R stopped on $(hostname) while it loaded the R package $(cat "$tmp/loading")${last:+: $last}"
  else
    echo "R could not check the R packages on $(hostname)${last:+: $last}"
  fi
  return 1
}

if [ $list -eq 1 ]; then
  run_check "$tmp/check" || exit 1
  cat "$tmp/check"
  exit 0
fi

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

echo "Checking the R packages and all they need, as Shiny Server's user (shiny) loads them (this takes a minute) ..."
if ! why=$(run_check "$tmp/check"); then
  echo "${red}${why}${reset}"; exit 1
fi
tree=$(awk '$1 == "tree" {print $2; exit}' "$tmp/check")
mapfile -t to_install < <(awk '$1 == "problem" {print $2}' "$tmp/check")
mapfile -t blocked < <(awk '$1 == "blocked" {print $2}' "$tmp/check")
echo "$(tr ',' '\n' <<< "$packages" | grep -c .) R packages needed, $tree with what they need: ${#to_install[@]} to install or reinstall"
while read -r tag name _ _ text; do
  [ "$tag" = problem ] && printf '  %-20s %s\n' "$name" "$text"
done < "$tmp/check"
if [ ${#blocked[@]} -gt 0 ]; then
  printf -v names '%s, ' "${blocked[@]}"
  echo "${#blocked[@]} more do not load until these are fixed: ${names%, }"
fi

would=""; [ $check -eq 1 ] && would="would install"
if [ ${#to_install[@]} -eq 0 ]; then
  echo "${green}Nothing to install: every R package is there and works${reset}"
  echo
  banner "${bold}Summary${reset}"
  totals packages 0 0 "$tree" "$would"
  exit 0
fi

echo "Working out the system packages they need ..."
# writes lines to $tmp/plan:
#   APT <package>    a system package that the packages to install need
#   POST <command>   a command to run after the system packages (R CMD javareconf)
#   UNKNOWN <why>    the system packages could not be worked out
# TMPDIR: pak leaves about 80 MB in R's temporary folder, which is in $tmp and so deleted too
env -u R_LIBS PACKAGES="$(IFS=,; echo "${to_install[*]}")" PLATFORM="$platform" OUT="$tmp/plan" TMP_LIB="$tmp/pak" TMPDIR="$tmp" R_LIBS_USER=/nonexistent \
  Rscript --no-init-file -e '
  packages <- strsplit(Sys.getenv("PACKAGES"), ",")[[1]]
  out <- character()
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
    found <- list(sysreqs(packages))
    if (inherits(found[[1]], "error")) {
      found <- lapply(packages, sysreqs)
      failed <- vapply(found, inherits, logical(1), "error")
      if (all(failed)) {
        out <- c(out, paste("UNKNOWN", gsub("\\s+", " ", conditionMessage(found[[1]]))))
      } else if (any(failed)) {
        cat("Not found by pak, so their system packages are not known:", packages[failed], "\n")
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
  writeLines(out, Sys.getenv("OUT"))
' || { echo "${red}R could not work out the system packages they need${reset}"; exit 1; }

missing_apt=()
while read -r kind name; do
  [ "$kind" = APT ] && [ -n "$name" ] || continue
  dpkg-query -W -f='${Status}' "$name" 2> /dev/null | grep -q "install ok installed" && continue
  # pandoc and Java are often there without these packages, which is just as good
  [ "$name" = pandoc ] && command -v pandoc > /dev/null && continue
  [ "$name" = default-jdk ] && command -v javac > /dev/null && continue
  missing_apt+=("$name")
done < "$tmp/plan"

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
  totals packages ${#to_install[@]} 0 $((tree - ${#to_install[@]})) "$would"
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

status=0; apt_failed=0; r_failed=0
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
# this R. A package that fails does not stop the others; the check afterwards finds those.
# One that is only in a library of apt gets a copy here, which R loads first
if ! printf '%s\n' "${to_install[@]}" | sudo env -u R_LIBS R_LIBS_USER=/nonexistent Rscript --no-init-file -e "
  options(repos = c(CRAN = '$repos'), HTTPUserAgent = sprintf('R/%s R (%s)', getRversion(),
    paste(getRversion(), R.version[['platform']], R.version[['arch']], R.version[['os']])))
  packages <- readLines(file('stdin'))
  lib <- '$lib'
  dir.create(lib, recursive = TRUE, showWarnings = FALSE)
  install.packages(packages, lib = lib, Ncpus = max(1L, parallel::detectCores() - 1L))"; then
  status=1; r_failed=1
fi

# The check again: a package to install that still has a problem, or a blocked one that
# still does not load, failed. Problems that are new since the install are listed too, as
# another run fixes them
echo
echo "Checking the R packages again ..."
declare -A after=()
checked=1
if why=$(run_check "$tmp/after"); then
  while read -r tag name _; do
    case "$tag" in problem|blocked) after[$name]=1 ;; esac
  done < "$tmp/after"
  [ ${#after[@]} -gt 0 ] && status=1
else
  echo "${red}${why}${reset}"
  checked=0; status=1
  # nothing is known about them, so they count as failed
  for name in "${to_install[@]}" "${blocked[@]}"; do after[$name]=1; done
fi
succeeded=0; failed=0
for name in "${to_install[@]}"; do
  if [ -n "${after[$name]:-}" ]; then failed=$((failed + 1)); else succeeded=$((succeeded + 1)); fi
done
for name in "${blocked[@]}"; do
  [ -n "${after[$name]:-}" ] && failed=$((failed + 1))
done

echo
banner "${bold}Summary${reset}"
if [ $checked -eq 0 ]; then
  echo "${red}The R packages could not be checked after the install (see above), so they count as failed${reset}"
elif [ ${#after[@]} -gt 0 ]; then
  echo "${red}Not installed, or still not working: $(awk '$1 == "problem" || $1 == "blocked" {printf "%s%s", sep, $2; sep = ", "}' "$tmp/after")${reset}"
  while read -r tag name _ fourth text; do
    case "$tag" in
      problem) printf '  %-20s %s\n' "$name" "$text" ;;
      blocked) printf '  %-20s %s\n' "$name" "does not load because of ${fourth//,/, }" ;;
    esac
  done < "$tmp/after"
fi
[ $apt_failed -eq 1 ] && echo "${red}System packages could not be installed${reset}"
[ $r_failed -eq 1 ] && echo "${red}R ended with an error while it installed the R packages (see above)${reset}"
[ $status -ne 0 ] && echo
totals packages $succeeded $failed $((tree - succeeded - failed))
exit $status
