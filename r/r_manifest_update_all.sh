#!/usr/bin/env bash
# Regenerates manifest.json, the file Posit Connect (Cloud) deploys a Shiny app
# from, in every app of ~/GitHub that already has one, so that it lists the
# package versions installed now. It lists the apps and asks first. Files that
# git ignores (such as .Renviron) are left out of the manifest, and an app that
# uses a package not installed here fails, as the manifest would leave the
# package out. Each manifest that changed is committed on its own and pushed,
# only when that pushes nothing else: the branch must track a branch on GitHub
# and have no commits that are not pushed yet (they would go with it). A branch
# behind (such as after the commits of GitHub Actions) first catches up, fast-
# forward only. Other changes, staged or not, are left as they are.
#   r_manifest_update_all.sh              all apps with a manifest.json
#   r_manifest_update_all.sh golemirt     only these apps (also a first manifest)
#   r_manifest_update_all.sh --yes        without asking first
#   r_manifest_update_all.sh --no-push    write them only, no commit or push
#   r_manifest_update_all.sh --check      only checks the manifests: nothing is changed
# With --check it says for each app whether its manifest lists every file the app
# needs, and only files that are on GitHub (the exit code is 1 if any does not):
#   missing        files git tracks in R/ and inst/, and app.R, DESCRIPTION and NAMESPACE,
#                  that the manifest does not list (and .rscignore does not leave out): the
#                  deployed app would not have them
#   not on GitHub  files the manifest lists that git does not track: a deploy from GitHub
#                  does not find them
#   deleted        files the manifest lists that no longer exist
# Another folder than ~/GitHub: ROOT=~/Projects r_manifest_update_all.sh
# Needs R and its rsconnect package, and git; --check needs only git and jq.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

root="${ROOT:-$HOME/GitHub}"; yes=0; push=1; check=0; names=()
for arg in "$@"; do
  case "$arg" in
    --yes)     yes=1 ;;
    --no-push) push=0 ;;
    --check)   check=1 ;;
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    -*)        echo "Unknown option: $arg (see --help)"; exit 1 ;;
    *)         names+=("$arg") ;;
  esac
done

ask_folder

# --check: whether each manifest lists what its app needs, for every app with a manifest.json or
# only the ones named. Ends the script with 1 when a manifest has a problem
check_manifests() {
  local only=("${names[@]}") problems=0 checked=0 dir app listed needed ignore tracked missing untracked deleted file
  # jq reads the manifest; it is offered when missing, as the other scripts do
  if ! command -v jq > /dev/null; then
    echo "Missing: jq (reads manifest.json), package jq"
    if command -v apt-get > /dev/null && [ -t 0 ]; then
      read -r -p "Install it now with sudo apt install jq? [y/N]: " answer
      [[ "$answer" =~ ^[Yy]([Ee][Ss])?$ ]] && sudo apt install -y jq
    fi
    command -v jq > /dev/null || exit 1
  fi

  # * and not */: the / would put sedzinfo after sedzinfo.github.io in the C locale
  for dir in "$root"/*; do
    app=$(basename "$dir")
    [ -f "$dir/manifest.json" ] || continue
    wanted "$app" || continue
    checked=$((checked + 1))
    # the title once, above the first app: none when no app is found
    [ $checked -eq 1 ] && banner "Apps"
    # without the \r that jq for Windows (in Git Bash) puts at the end of each line
    listed=$(jq -r '.files | keys[]' "$dir/manifest.json" | tr -d '\r' | sort)
    # what the app needs: tracked files of R/ and inst/, and the files at the top a golem app runs from
    needed=$(git -C "$dir" ls-files -- R inst app.R DESCRIPTION NAMESPACE 2> /dev/null | sort)
    # .rscignore leaves files or folders out of a deploy on purpose (one name per line)
    if [ -f "$dir/.rscignore" ]; then
      while IFS= read -r ignore; do
        ignore=${ignore%$'\r'}; [ -z "$ignore" ] && continue
        needed=$(printf '%s\n' "$needed" | grep -v -e "^${ignore}\$" -e "^${ignore}/" || true)
      done < "$dir/.rscignore"
    fi
    tracked=$(git -C "$dir" ls-files 2> /dev/null | sort)
    missing=$(comm -23 <(printf '%s\n' "$needed" | sed '/^$/d') <(printf '%s\n' "$listed"))
    untracked=$(comm -23 <(printf '%s\n' "$listed") <(printf '%s\n' "$tracked"))
    deleted=""
    while IFS= read -r file; do
      [ -n "$file" ] && [ ! -e "$dir/$file" ] && deleted+="$file"$'\n'
    done <<< "$listed"
    # a deleted file is also untracked: say it once
    untracked=$(comm -23 <(printf '%s\n' "$untracked") <(printf '%s' "$deleted" | sort))

    if [ -z "$missing" ] && [ -z "$untracked" ] && [ -z "$deleted" ]; then
      printf '%-24s %s\n' "$app" "${green}ok${reset} ($(printf '%s\n' "$listed" | wc -l) files)"
      continue
    fi
    problems=$((problems + 1))
    printf '%-24s %s\n' "$app" "${red}problem${reset}"
    [ -n "$missing" ] && printf '%s\n' "$missing" | sed "s/^/    ${red}missing${reset}        /"
    [ -n "$untracked" ] && printf '%s\n' "$untracked" | sed '/^$/d' | sed "s/^/    ${yellow}not on GitHub${reset}  /"
    [ -n "$deleted" ] && printf '%s' "$deleted" | sed "s/^/    ${yellow}deleted${reset}        /"
  done

  echo
  banner "${bold}Summary${reset}"
  if [ $checked -eq 0 ]; then
    echo "No apps with a manifest.json${only[*]:+ named ${only[*]}} in $root"; exit 1
  elif [ $problems -eq 0 ]; then
    echo "${green}All $checked manifest(s) list what their app needs${reset}"
  else
    echo "$problems of $checked manifest(s) need attention: r_manifest_update_all.sh <app> writes one anew"
    exit 1
  fi
}
if [ $check -eq 1 ]; then check_manifests; exit 0; fi

# R is needed, so without it it stops
check_packages 'Rscript:r-base-core:runs R'
command -v Rscript > /dev/null || exit 1
if ! Rscript -e 'quit(status = !requireNamespace("rsconnect", quietly = TRUE))' 2> /dev/null; then
  echo "The R package rsconnect is missing; in R: install.packages(\"rsconnect\")"
  exit 1
fi

# the apps: the ones named, or every folder with both app.R and manifest.json
apps=(); not_deployed=()
if [ ${#names[@]} -gt 0 ]; then
  apps=("${names[@]}")
else
  # * and not */: the / would put sedzinfo after sedzinfo.github.io in the C locale
  for dir in "$root"/*; do
    [ -f "$dir/app.R" ] || continue
    if [ -f "$dir/manifest.json" ]; then
      apps+=("$(basename "$dir")")
    else
      not_deployed+=("$(basename "$dir")")
    fi
  done
fi

# what is rewritten, and the question before anything is
if [ ${#apps[@]} -gt 0 ] && [ $yes -eq 0 ]; then
  echo "manifest.json is written anew in: ${apps[*]}"
  [ $push -eq 1 ] && echo "and each one that changes is committed and pushed (manifest.json only)"
  if [ ! -t 0 ]; then
    echo "Not a terminal, so nothing can be asked: add --yes to write them"; exit 1
  fi
  yes_no "Write them?" || { echo "Nothing was changed"; exit 0; }
fi

# the files of the app as rsconnect lists them, without the ones git ignores (such
# as .Renviron, which would be deployed with its secrets); and a stop when a
# package they use is not installed, which writeManifest would quietly leave out.
# One statement per line, joined with ; into one line: Rscript on Windows (Git Bash)
# runs only the first line of the code after -e, and crashes when that line is empty
manifest_code='files <- rsconnect::listDeploymentFiles(".")
git <- suppressWarnings(system2("git", c("ls-files", "-co", "--exclude-standard"), stdout = TRUE, stderr = FALSE))
if (is.null(attr(git, "status"))) files <- intersect(files, git)
used <- unique(renv::dependencies(files, quiet = TRUE, progress = FALSE)$Package)
missing <- setdiff(used, rownames(installed.packages()))
if (length(missing)) stop("not installed here, so the manifest would leave them out: ", toString(missing), call. = FALSE)
rsconnect::writeManifest(appDir = ".", appFiles = files, appPrimaryDoc = "app.R")'
manifest_code=${manifest_code//$'\n'/; }

# commits manifest.json alone and pushes it, when that pushes nothing else; says
# why not otherwise. The manifest stays written either way
push_manifest() {
  local dir="$1" branch remote merge ahead behind
  # without --short, which gives heads/main when a tag is named main too
  if ! branch=$(git -C "$dir" symbolic-ref -q HEAD); then
    echo "    not pushed: not on a branch"; return 1
  fi
  branch=${branch#refs/heads/}
  remote=$(git -C "$dir" config "branch.$branch.remote"); merge=$(git -C "$dir" config "branch.$branch.merge")
  if [ -z "$remote" ] || [ -z "$merge" ]; then
    echo "    not pushed: $branch does not track a branch on GitHub"; return 1
  fi
  if ! git -C "$dir" fetch -q "$remote"; then
    echo "    not pushed: could not reach $remote"; return 1
  fi
  read -r ahead behind < <(git -C "$dir" rev-list --left-right --count 'HEAD...@{u}')
  if [ "$ahead" -gt 0 ]; then
    echo "    not pushed: $branch has $ahead commit(s) not pushed yet, which would go with it"; return 1
  fi
  # the commits of GitHub Actions (or of another computer) first
  if [ "$behind" -gt 0 ] && ! git -C "$dir" merge -q --ff-only '@{u}' > /dev/null 2>&1; then
    echo "    not pushed: $branch is $behind commit(s) behind GitHub and could not catch up (changes here in the way)"; return 1
  fi
  if git -C "$dir" ls-files --error-unmatch manifest.json > /dev/null 2>&1 && git -C "$dir" diff --quiet HEAD -- manifest.json; then
    echo "    already on GitHub"; return 0
  fi
  # with the path, the commit takes manifest.json only, whatever else is staged
  if ! { git -C "$dir" add -- manifest.json && git -C "$dir" commit -q -m "Update manifest.json" -- manifest.json; } > /dev/null; then
    echo "    not pushed: the commit failed"; return 1
  fi
  if ! git -C "$dir" push -q "$remote" "HEAD:$merge"; then
    echo "    committed, but the push failed: git -C $dir push"; return 1
  fi
  echo "    committed and pushed"
}

updated=(); unchanged=(); failed=(); not_pushed=()
log=$(mktemp)
trap 'rm -f "$log"' EXIT

for name in "${apps[@]}"; do
  dir="$root/$name"
  echo
  banner "${bold}$name${reset}"
  if [ ! -f "$dir/app.R" ]; then
    echo "    no app.R, skipped"
    failed+=("$name: no app.R")
    continue
  fi
  if (cd "$dir" && Rscript -e "$manifest_code") > "$log" 2>&1; then
    # against the last commit, so that a manifest written before and not committed counts too
    if git -C "$dir" ls-files --error-unmatch manifest.json > /dev/null 2>&1 && git -C "$dir" diff --quiet HEAD -- manifest.json; then
      echo "    unchanged"
      unchanged+=("$name")
    else
      echo "    updated"
      updated+=("$name")
      if [ $push -eq 1 ] && ! push_manifest "$dir"; then
        not_pushed+=("$name")
      fi
    fi
  else
    # the end of R's message says what went wrong (usually a missing package)
    tail -n 8 "$log" | sed 's/^/    /'
    failed+=("$name")
  fi
done

echo
banner "${bold}Summary${reset}"
[ ${#updated[@]} -gt 0 ] && { echo "Updated:"; printf '  %s\n' "${updated[@]}"; echo; }
if [ ${#not_deployed[@]} -gt 0 ]; then
  echo "Apps without a manifest.json, not touched (to make one: r_manifest_update_all.sh NAME):"
  printf '  %s\n' "${not_deployed[@]}"
  echo
fi
if [ $push -eq 0 ] && [ ${#updated[@]} -gt 0 ]; then
  echo "Commit and push each updated manifest.json for Posit Connect to use it."
  echo
elif [ ${#not_pushed[@]} -gt 0 ]; then
  echo "Updated but not pushed (the reason is above), to commit and push yourself:"
  printf '  %s\n' "${not_pushed[@]}"
  echo
fi
[ ${#failed[@]} -gt 0 ] && { echo "Failed:"; printf '  %s\n' "${failed[@]}"; echo; }
# an app failed, too, when its manifest could not be pushed; nothing was done for the ones whose
# manifest did not change or that have none
totals apps $((${#updated[@]} - ${#not_pushed[@]})) $((${#failed[@]} + ${#not_pushed[@]})) $((${#unchanged[@]} + ${#not_deployed[@]}))
[ ${#failed[@]} -eq 0 ] && [ ${#not_pushed[@]} -eq 0 ]
