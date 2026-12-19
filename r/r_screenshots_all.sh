#!/usr/bin/env bash
# Takes clean screenshots of your Shiny apps for their READMEs: every golem package in
# ~/GitHub (or the folder given) that has a run_app(). Each app is started from its working
# copy (never the live one) on a free port, one at a time, and opened in headless Chrome at
# 1440x1000 and at a phone size (390x844). Every tab of its navigation bar gets a PNG, taken
# when Shiny is idle, without the toolbar of plotly, the notifications and the busy
# indicators. The pictures go to one folder outside the repositories; copy the ones you
# want into man/figures. Nothing in a repository is changed.
#   r_screenshots_all.sh [folder] [app ...]   every app, or only the ones named
#   r_screenshots_all.sh --to ~/shots         the pictures in that folder
#   r_screenshots_all.sh --dark               also the dark mode pictures
#   r_screenshots_all.sh golemenviro --run-app "prometheus_url = 'http://pi:9090/api/v1/query_range'"
# The folder is given as a path (~/GitHub, ., ../work): a plain word is an app. --run-app gives
# what goes between the parentheses of run_app(), as R code, for an app that does not start
# without an argument: every app gets it, so name the app too. Without --to
# the folder is ~/Pictures/r_screenshots_all_<date and time>. The names are
# <app>_<n>_<tab>_<desktop|phone>[_dark].png. An app that does not start, or a tab that
# shows an error, makes that app failed (no picture of that tab), and the exit code 1.
# An app that has no tabs is skipped. The packages an app needs must be installed (see
# r_install_dependencies_all.sh), and an app that needs a key gets it from the environment.
# Needs R with its chromote, curl, httpuv, jsonlite, pkgload and processx packages, and
# Chrome or Chromium.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

root="$HOME/GitHub"; to=""; run_app=""; dark=light; only=(); root_given=0; expect=""
for arg in "$@"; do
  case "$expect" in
    to)      to="${arg/#\~/$HOME}"; expect=""; continue ;;
    run-app) run_app=$arg; expect=""; continue ;;
  esac
  case "$arg" in
    --to)      expect=to ;;
    --run-app) expect=run-app ;;
    --dark)    dark=dark ;;
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    -*)        echo "Unknown option: $arg (see --help)"; exit 1 ;;
    *)
      # a path is the folder (an app's name may also be a folder here)
      if [ $root_given -eq 0 ] && [[ "$arg" == */* || "$arg" == '~' || "$arg" == . || "$arg" == .. ]]; then
        root="${arg/#\~/$HOME}"; root_given=1
      else
        only+=("$arg")
      fi ;;
  esac
done
[ "$expect" = to ] && { echo "--to needs a folder"; exit 1; }
[ "$expect" = run-app ] && { echo "--run-app needs the arguments of run_app()"; exit 1; }

ask_folder
root=$(cd "$root" && pwd)
[ -n "$to" ] || to="${XDG_PICTURES_DIR:-$HOME/Pictures}/r_screenshots_all_$(date +%Y-%m-%d_%H%M%S)"
# the folder is made by R when the first picture is taken, so a run that does nothing leaves none
case "$to" in /*|[A-Za-z]:[/\\]*) ;; *) to="$PWD/$to" ;; esac

# R is needed, so without it it stops
check_packages 'Rscript:r-base-core:runs R'
command -v Rscript > /dev/null || exit 1
# the R packages it needs, named when missing. Each line is a whole statement, joined with ;
# into one line: Rscript on Windows (Git Bash) runs only the first line of the code after -e
check_code='missing <- Filter(function(p) !requireNamespace(p, quietly = TRUE), commandArgs(TRUE))
if (length(missing)) { cat("The R packages", toString(missing), "are missing; in R: install.packages(", deparse(missing), ")\n"); quit(status = 1) }'
Rscript -e "${check_code//$'\n'/; }" chromote curl httpuv jsonlite pkgload processx || exit 1
# the apps need Chrome or Chromium, where chromote looks for them on Linux (on a Mac it finds
# Chrome by itself)
if [ "$(uname)" = Linux ] && [ -z "${CHROMOTE_CHROME:-}" ]; then
  found=false
  for program in google-chrome google-chrome-stable chromium chromium-browser; do
    command -v "$program" > /dev/null && found=true
  done
  $found || check_packages 'chromium:chromium:opens the apps'
fi

# the apps: the packages with a run_app(), by folder
dirs=()
while IFS= read -r description; do
  dir=$(dirname "$description")
  name=$(package_name "$description")
  [ -n "$name" ] || continue
  grep -qsE '^run_app <- function' "$dir"/R/*.R || continue
  wanted "$name" "$(basename "$dir")" || continue
  dirs+=("$dir")
done < <(package_files "$root" | LC_ALL=C sort)
if [ ${#dirs[@]} -eq 0 ]; then
  echo "No Shiny apps (packages with a run_app())${only[*]:+ named ${only[*]}} in $root"; exit 1
fi

code=$(mktemp); counts=$(mktemp)
trap 'rm -f "$code" "$counts"' EXIT
# Ctrl+C stops the app that is running (R does that) and the script, not just that app
trap 'exit 130' INT
cat > "$code" << 'EOR'
# The screenshots of one app, the same in r_screenshots_all.sh and r_screenshots_all.ps1.
# Arguments: the folder of the app's package, its name, the folder for the pictures, "dark"
# or "light" (dark: the dark pictures too), a file to write the number of pictures in, and the
# arguments of run_app(), as R code (or none).
# Exit status: 0 done, 1 failed (an app that does not start, a tab with an error), 3 nothing
# done (the app has no tabs in a navigation bar)
args <- commandArgs(trailingOnly = TRUE)
dir <- args[1]
name <- args[2]
out <- args[3]
with_dark <- identical(args[4], "dark")
count_file <- args[5]
run_app_args <- if (is.na(args[6])) "" else args[6]
sizes <- list(desktop = c(1440, 1000, 1, 0), phone = c(390, 844, 2, 1))  # width, height, scale, mobile
start_timeout <- 180  # seconds the app has to start: it loads the package and its data
page_timeout <- 240   # seconds a page has to be drawn after it is opened, or after a tab is
busy_timeout <- 60    # seconds, once a page has stayed busy for all that time
settle <- 2           # seconds Shiny has to be idle before the picture
line <- function(verdict, what, detail = "") cat(sprintf("  %-12s %-14s %s\n", verdict, what, detail))
slug <- function(x) {
  x <- tolower(iconv(x, to = "ASCII//TRANSLIT"))
  x <- gsub("^_+|_+$", "", gsub("[^a-z0-9]+", "_", x))
  return(if (nzchar(x)) x else "tab")
}

# what is hidden before each picture: the toolbar of plotly, notifications, busy indicators
# and the scroll bars
hide_css <- paste(
  ".modebar-container, .modebar, .shiny-notification-panel, shiny-busy-indicator,",
  ".shiny-spinner-output-container .load-container { display: none !important; }",
  "* { caret-color: transparent !important; scrollbar-width: none !important; }",
  "*::-webkit-scrollbar { display: none !important; }"
)
hide_js <- sprintf(
  "(function() {
    if (!document.getElementById('r_screenshots_hide')) {
      var style = document.createElement('style');
      style.id = 'r_screenshots_hide';
      style.textContent = %s;
      document.head.appendChild(style);
    }
    // a menu of the navigation bar that stays open after its item was clicked
    document.querySelectorAll('.dropdown-menu.show, .dropdown-toggle.show, .dropdown.show').forEach(function(e) {
      e.classList.remove('show');
    });
    document.querySelectorAll('.dropdown-toggle[aria-expanded]').forEach(function(e) {
      e.setAttribute('aria-expanded', 'false');
    });
    if (document.activeElement) document.activeElement.blur();
    window.scrollTo(0, 0);
  })()", jsonlite::toJSON(hide_css, auto_unbox = TRUE)
)
# the state of the page: starting, busy, ready, or disconnected (the gray screen of a crash),
# and the errors of its outputs and the error notifications. The outputs of the tabs not shown
# stay marked as recalculating, and keep their error, until their tab is opened, so only the
# visible ones count
state_js <- "(function() {
  var w = window;
  if (!w.Shiny || !w.Shiny.shinyapp) return JSON.stringify({state: 'starting'});
  var d = w.document;
  var visible = function(selector) {
    return Array.prototype.filter.call(d.querySelectorAll(selector), function(e) { return e.getClientRects().length > 0; });
  };
  var texts = function(elements) {
    return Array.prototype.map.call(elements, function(e) {
      return (e.id ? e.id + ': ' : '') + e.textContent.trim().replace(/\\s+/g, ' ').slice(0, 150);
    });
  };
  var state = d.getElementById('shiny-disconnected-overlay') ? 'disconnected' : !w.Shiny.shinyapp.isConnected() ? 'starting' :
    (d.documentElement.classList.contains('shiny-busy') || visible('.recalculating').length) ? 'busy' : 'ready';
  return JSON.stringify({
    state: state,
    errors: texts(visible('.shiny-output-error:not(.shiny-output-error-validation)')).concat(texts(d.querySelectorAll('.shiny-notification-error')))
  });
})()"
tab_selector <- ".navbar a[data-bs-toggle=\"tab\"], .navbar a[data-toggle=\"tab\"]"
tabs_js <- sprintf(
  "JSON.stringify(Array.prototype.map.call(document.querySelectorAll('%s'), function(a) {
    return a.textContent.trim().replace(/\\s+/g, ' ');
  }))", gsub("'", "\\\\'", tab_selector)
)
dark_js <- "document.documentElement.getAttribute('data-bs-theme') === 'dark' || document.documentElement.classList.contains('dark-mode')"

# waits until Shiny has connected and has been idle for `settle` seconds; gives the state it ended in
wait_idle <- function(b, timeout) {
  started <- Sys.time()
  ready_since <- NA_real_
  info <- list(state = "starting")
  repeat {
    value <- tryCatch(b$Runtime$evaluate(state_js, timeout_ = 10)$result$value, error = function(e) NULL)
    if (is.character(value)) info <- jsonlite::fromJSON(value)
    now <- as.numeric(difftime(Sys.time(), started, units = "secs"))
    if (identical(info$state, "ready")) {
      if (is.na(ready_since)) ready_since <- now
      if (now - ready_since >= settle) break
    } else {
      ready_since <- NA_real_
      if (identical(info$state, "disconnected") || now > timeout) break
    }
    Sys.sleep(0.5)
  }
  return(info)
}
# the verdict for a page that is not ready, or has errors; "ok" otherwise
verdict_of <- function(info) {
  return(switch(info$state,
    ready = if (length(info$errors)) "ERRORS" else "ok",
    busy = "STILL BUSY",
    disconnected = "CRASHED",
    "NOT STARTED"
  ))
}

main <- function() {
  if (!requireNamespace("chromote", quietly = TRUE)) {
    line("FAILED", "chromote", "the R package chromote is missing")
    return(1)
  }
  # a Chrome that was named and is not there
  named <- Sys.getenv("CHROMOTE_CHROME")
  if (nzchar(named) && !file.exists(named)) {
    line("FAILED", "chrome", paste0(named, " (CHROMOTE_CHROME) does not exist"))
    return(1)
  }
  # Edge, which every Windows has, does when Chrome is not installed
  chrome <- suppressMessages(tryCatch(chromote::find_chrome(), error = function(e) NULL))
  edge <- file.path(Sys.getenv("ProgramFiles(x86)"), "Microsoft", "Edge", "Application", "msedge.exe")
  if (is.null(chrome) && .Platform$OS.type == "windows" && file.exists(edge)) {
    Sys.setenv(CHROMOTE_CHROME = edge)
    chrome <- edge
  }
  if (is.null(chrome)) {
    line("FAILED", "chrome", "Chrome or Chromium is needed to open the app")
    return(1)
  }

  # the app, started from the working copy on a free port; its output goes to a log
  port <- httpuv::randomPort()
  url <- paste0("http://127.0.0.1:", port, "/")
  log <- tempfile("r_screenshots_app_", fileext = ".log")
  # the app's own temporary folder is inside ours, which R removes when it quits
  app_tmp <- tempfile("r_screenshots_tmp_")
  dir.create(app_tmp)
  code <- sprintf(
    "pkgload::load_all(%s, quiet = TRUE); shiny::runApp(run_app(%s), port = %d, host = '127.0.0.1', launch.browser = FALSE)",
    deparse(normalizePath(dir, winslash = "/")), run_app_args, port
  )
  proc <- processx::process$new(
    file.path(R.home("bin"), "Rscript"), c("-e", code),
    stdout = log, stderr = "2>&1", supervise = TRUE,
    env = c("current", TMPDIR = app_tmp, TMP = app_tmp, TEMP = app_tmp)
  )
  on.exit(try(proc$kill_tree(), silent = TRUE), add = TRUE)
  app_failed <- function(what) {
    line("FAILED", "app", what)
    lines <- if (file.exists(log)) readLines(log, warn = FALSE) else character()
    lines <- utils::tail(lines[nzchar(trimws(lines))], 10)
    cat(paste0("                 ", lines, "\n"), sep = "")
    return(1)
  }
  started <- Sys.time()
  repeat {
    if (!proc$is_alive()) return(app_failed("did not start"))
    answer <- tryCatch(
      curl::curl_fetch_memory(url, handle = curl::new_handle(timeout = 30)),
      error = function(e) NULL
    )
    if (!is.null(answer) && answer$status_code == 200) break
    if (as.numeric(difftime(Sys.time(), started, units = "secs")) > start_timeout) {
      return(app_failed(sprintf("not answering after %d s", start_timeout)))
    }
    Sys.sleep(1)
  }

  modes <- if (with_dark) c("light", "dark") else "light"
  shots <- 0
  on.exit(writeLines(as.character(shots), count_file), add = TRUE)
  problems <- 0
  busy_seen <- FALSE  # a page that was busy for the whole time will be so again: wait less
  no_tabs <- FALSE
  for (mode in modes) {
    for (size in names(sizes)) {
      spec <- sizes[[size]]
      b <- NULL
      result <- tryCatch({
        b <- chromote::ChromoteSession$new(width = spec[1], height = spec[2])
        b$Emulation$setDeviceMetricsOverride(
          width = spec[1], height = spec[2], deviceScaleFactor = spec[3], mobile = spec[4] == 1
        )
        b$Emulation$setTouchEmulationEnabled(enabled = spec[4] == 1)
        # the apps follow the setting of the system, which is what the dark mode switch of
        # bslib and of dark_mode.js do until it is clicked
        b$Emulation$setEmulatedMedia(features = list(list(name = "prefers-color-scheme", value = mode)))
        promises::catch(b$Page$navigate(url, wait_ = FALSE, timeout_ = page_timeout), function(e) NULL)
        info <- wait_idle(b, timeout = if (busy_seen) busy_timeout else page_timeout)
        what <- paste(size, mode)
        if (!info$state %in% "ready") {
          line(verdict_of(info), what, "the page did not get ready")
          problems <- problems + 1
        } else {
          if (mode == "dark" && !isTRUE(b$Runtime$evaluate(dark_js)$result$value)) {
            line("skipped", what, "the app has no dark mode that follows the system")
          } else {
            labels <- unlist(jsonlite::fromJSON(b$Runtime$evaluate(tabs_js)$result$value))
            if (length(labels) == 0) {
              if (!no_tabs) line("no tabs", "app", "the navigation bar has none")
              no_tabs <- TRUE
            }
            for (i in seq_along(labels)) {
              # the first tab is open already; a click on it does nothing
              if (i > 1) {
                b$Runtime$evaluate(sprintf("document.querySelectorAll('%s')[%d].click()", gsub("'", "\\\\'", tab_selector), i - 1))
                Sys.sleep(1)
                info <- wait_idle(b, timeout = if (busy_seen) busy_timeout else page_timeout)
              }
              file <- sprintf("%s_%d_%s_%s%s.png", name, i, slug(labels[i]), size, if (mode == "dark") "_dark" else "")
              verdict <- verdict_of(info)
              if (verdict == "ok") {
                b$Runtime$evaluate(hide_js)
                Sys.sleep(0.5)
                shot <- b$Page$captureScreenshot(format = "png")
                dir.create(out, recursive = TRUE, showWarnings = FALSE)
                writeBin(jsonlite::base64_dec(shot$data), file.path(out, file))
                shots <- shots + 1
                line("ok", what, sprintf("%-22s %s", labels[i], file))
              } else {
                line(verdict, what, labels[i])
                if (verdict == "STILL BUSY") busy_seen <- TRUE
                for (e in info$errors) cat("                 error: ", e, "\n", sep = "")
                problems <- problems + 1
              }
            }
          }
        }
        "done"
      }, error = function(e) {
        line("FAILED", paste(size, mode), sub("\n.*", "", conditionMessage(e)))
        problems <<- problems + 1
        "error"
      })
      if (!is.null(b)) try(b$close(), silent = TRUE)
    }
  }
  if (problems > 0) return(1)
  if (shots == 0 && no_tabs) return(3)
  return(0)
}
quit(status = main())
EOR

echo "Taking the pictures of ${#dirs[@]} app(s) of $root in $to"
failed=(); done_apps=(); summary=(); nothing=0
declare -A made_from=()
for dir in "${dirs[@]}"; do
  label=$(relative "$dir")
  name=$(package_name "$dir/DESCRIPTION")
  # a mirror repository of an app already done has the same pictures
  if [ -n "${made_from[$name]:-}" ]; then
    summary+=("$(printf '%-32s %s' "$label" "skipped, the same app as ${made_from[$name]}")")
    nothing=$((nothing + 1))
    continue
  fi
  made_from[$name]=$label
  echo
  banner "${bold}$name${reset}$([ "$label" = "$name" ] || echo "  ($label)")"
  echo 0 > "$counts"
  Rscript "$code" "$dir" "$name" "$to" "$dark" "$counts" "$run_app"
  status=$?
  pictures=$(cat "$counts")
  case $status in
    0) done_apps+=("$name")
       summary+=("$(printf '%-32s %s' "$label" "$(count "$pictures" picture)")") ;;
    3) nothing=$((nothing + 1))
       summary+=("$(printf '%-32s %s' "$label" "no tabs, nothing done")") ;;
    *) failed+=("$name$([ "$label" = "$name" ] || echo " ($label)")")
       summary+=("$(printf '%-32s %s' "$label" "failed, $(count "$pictures" picture)")") ;;
  esac
done

echo
banner "${bold}Summary${reset}"
printf '  %s\n' "${summary[@]}"
echo
if [ ${#failed[@]} -gt 0 ]; then
  echo "${red}Failed in ${#failed[@]}:${reset}"
  printf '  %s\n' "${failed[@]}"
fi
if [ -d "$to" ]; then echo "${green}Pictures in $to${reset}"; else echo "No pictures were made"; fi
echo
totals apps ${#done_apps[@]} ${#failed[@]} $nothing
[ ${#failed[@]} -eq 0 ]
