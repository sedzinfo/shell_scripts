#!/usr/bin/env bash
# Pushes the commits of every git repository in ~/GitHub (or the folder given) that
# are not on GitHub yet, after it has prepared the R packages those commits change:
# their help pages and NAMESPACE (r_document_all.sh), their pkgdown website when the
# repository keeps it (r_pkgdown_all.sh) and the manifest.json of a Shiny app that
# has one (r_manifest_update_all.sh). It commits what these change, runs R CMD check
# (r_cmd_check_all.sh) on that commit, and pushes a repository only when its packages
# pass: no errors or warnings (with --strict, no notes either). It lists the
# repositories with commits to push and asks before it changes anything.
#   git_push_prepared_all.sh [folder] [repository ...]   every repository, or only the ones named
#   git_push_prepared_all.sh --dry-run                    only shows what it would do
#   git_push_prepared_all.sh --strict                     notes also stop a push
#   git_push_prepared_all.sh --yes                        without asking first
#   git_push_prepared_all.sh --as-is                      pushes the commits as they are, as git
#                                                         push would: nothing is prepared,
#                                                         committed or checked, and uncommitted
#                                                         changes stay here
# The folder is given as a path (~/GitHub, ., ../work): a plain word is a repository.
# The help pages, website and manifest are made from the files on disk, so a package
# with uncommitted changes is not prepared, and its repository is not pushed: commit
# or stash them first. Only what preparing makes anew (man/, NAMESPACE, the website,
# manifest.json) may be uncommitted, and the commit has these files only. Before the
# website is built, the stale caches of its articles are deleted. The check runs on a
# clean copy of that commit (a git worktree), exactly what is pushed.
# Commits that change nothing that goes into a package (only its website, or other
# files in .Rbuildignore) are pushed without a check. The PDF manual and the tarball
# are not made here: the build-tarball workflow makes them on GitHub. A repository
# behind GitHub, on a detached HEAD or without an upstream branch is skipped. The
# exit code is 1 if any repository with commits to push was not pushed.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

root="$HOME/GitHub"; dry_run=0; strict=0; yes=0; as_is=0; only=(); root_given=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry_run=1 ;;
    --strict)  strict=1 ;;
    --yes)     yes=1 ;;
    --as-is)   as_is=1 ;;
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    -*)        echo "Unknown option: $arg (see --help)"; exit 1 ;;
    *)
      # a path is the folder (a repository's name may also be a folder here)
      if [ $root_given -eq 0 ] && [[ "$arg" == */* || "$arg" == '~' || "$arg" == . || "$arg" == .. ]]; then
        root="${arg/#\~/$HOME}"; root_given=1
      else
        only+=("$arg")
      fi ;;
  esac
done
if [ $as_is -eq 1 ] && [ $strict -eq 1 ]; then
  echo "--strict is about the check, which --as-is leaves out: give one of them"; exit 1
fi

ask_folder
root=$(cd "$root" && pwd)

# the scripts that do the work, in the r folder next to this git folder
rdir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/r"
for script in r_document_all.sh r_pkgdown_all.sh r_manifest_update_all.sh r_cmd_check_all.sh; do
  if [ ! -f "$rdir/$script" ]; then
    echo "$script is needed in the r folder: $rdir/$script"; exit 1
  fi
done

# what the steps said, and the clean copies the checks run on; the checks get their own
# folder, so that they never clash with an r_cmd_check_all.sh running at the same time
out="${XDG_CACHE_HOME:-$HOME/.cache}/git_push_prepared_all"
mkdir -p "$out"

# the clean copy of a repository, removed after each repository and at the end,
# also after Ctrl+C. git removes it, and only as a worktree of that repository
worktree=""; worktree_of=""
remove_worktree() {
  if [ -n "$worktree" ]; then
    git -C "$worktree_of" worktree remove --force "$worktree" 2> /dev/null
    git -C "$worktree_of" worktree prune 2> /dev/null
  fi
  worktree=""; worktree_of=""
}
trap remove_worktree EXIT
trap 'exit 130' INT TERM

# the branch a repository is on (also without commits yet), or nothing on a detached HEAD;
# without --short, which gives heads/main when a tag is named main too
branch_of() {
  local ref
  ref=$(git -C "$1" symbolic-ref -q HEAD) && printf '%s\n' "${ref#refs/heads/}"
}

# a Perl regular expression for the lines of a .Rbuildignore (given as text):
# R CMD build leaves out every path that matches one of them, ignoring case
ignore_regex() { grep -v '^[[:space:]]*$' <<< "$1" | sed 's/.*/(?:&)/' | paste -sd '|'; }

# whether a file (relative to its package folder) goes into the built package:
# neither it nor a folder it is in matches .Rbuildignore. .Rbuildignore itself
# counts, as it changes what is built
goes_into_build() {
  local regex=$1 file=$2 path="" part
  local -a parts
  [ "$file" = .Rbuildignore ] || [ -z "$regex" ] && return 0
  IFS=/ read -r -a parts <<< "$file"
  for part in "${parts[@]}"; do
    path=${path:+$path/}$part
    grep -qiP -- "$regex" <<< "$path" && return 1
  done
  return 0
}

# the pkgdown website of the package in folder $2 of repository $1 (relative to it, as
# rwf/rwf/, or empty at its top), relative to the repository, when the repository keeps it:
# it is inside the repository and git has files in it. Nothing for a package without one,
# or whose website GitHub Actions builds (its folder is then ignored by git)
site_of() {
  local site
  site=$(pkgdown_site "$1/${2:-.}") || return 0
  site=$(realpath -m --relative-to="$1" "$site")
  case "$site" in .|..|../*) return 0 ;; esac
  [ -n "$(git -C "$1" ls-files -- "$site" | head -n 1)" ] && printf '%s\n' "$site"
  return 0
}

# the R packages of commit $3 of repository $1 that the commits after $2 change, one per
# line: its folder in the repository (as rwf/rwf/, or empty at the top), its name and its
# website (site_of), separated by | (a tab would lose the empty folder of the top). With
# build, only the packages whose built package changes: a file that .Rbuildignore leaves
# out does not count. Otherwise every file of the package counts but its website, which
# preparing makes
changed_packages() {
  local dir=$1 from=$2 to=$3 mode=$4 changed description prefix name regex site file
  changed=$(git -C "$dir" -c core.quotePath=false diff --name-only --no-renames "$from" "$to")
  while IFS= read -r description; do
    prefix=${description%DESCRIPTION}
    name=$(git -C "$dir" show "$to:$description" | awk -F': *' '$1 == "Package" { sub(/[ \t\r]+$/, "", $2); print $2; exit }')
    [ -n "$name" ] || continue
    regex=""; site=""
    if [ "$mode" = build ]; then
      regex=$(ignore_regex "$(git -C "$dir" show "$to:${prefix}.Rbuildignore" 2> /dev/null)")
    else
      site=$(site_of "$dir" "$prefix")
    fi
    while IFS= read -r file; do
      case "$file" in "$prefix"?*) ;; *) continue ;; esac
      if [ "$mode" = build ]; then
        goes_into_build "$regex" "${file#"$prefix"}" || continue
      elif [ -n "$site" ]; then
        case "$file" in "$site"/*) continue ;; esac
      fi
      printf '%s|%s|%s\n' "$prefix" "$name" "$site"
      break
    done <<< "$changed"
  done < <(git -C "$dir" -c core.quotePath=false ls-tree -r --name-only "$to" | grep -E '^([^/]+/)?DESCRIPTION$')
}

# the uncommitted files (changed, staged or new) of the packages given (as changed_packages
# gives them) in repository $1, one per line: all but what preparing makes anew, the help
# pages, NAMESPACE, website and manifest.json. These are made from the others, which must
# therefore be committed first
uncommitted_sources() {
  local prefix name site made
  while IFS='|' read -r prefix name site; do
    [ -n "$name" ] || continue
    made=(":(exclude,literal)${prefix}man" ":(exclude,literal)${prefix}NAMESPACE" ":(exclude,literal)${prefix}manifest.json")
    [ -n "$site" ] && made+=(":(exclude,literal)$site")
    git -C "$1" -c core.quotePath=false status --porcelain --no-renames --untracked-files=normal -- "${prefix:-.}" "${made[@]}" | cut -c4-
  done <<< "$2"
}

# files, one per line, on one line: the first five, and how many there are in all
on_one_line() {
  local n
  n=$(grep -c . <<< "$1")
  if [ "$n" -gt 5 ]; then
    printf '%s ... (%d in all)\n' "$(head -n 5 <<< "$1" | paste -sd ' ')" "$n"
  else
    paste -sd ' ' <<< "$1"
  fi
}

# what preparing the package in folder $2 (as changed_packages gives it) of repository $1,
# whose website is $3, makes: its help pages when it uses roxygen, its website when the
# repository keeps it, and its manifest when it is a Shiny app with a manifest.json
steps_of() {
  local folder=$1${2:+/${2%/}}
  uses_roxygen "$folder" && echo "help pages"
  [ -n "$3" ] && echo "website"
  [ -f "$folder/manifest.json" ] && [ -f "$folder/app.R" ] && echo "manifest"
  return 0
}

# runs a step of preparing a package (a script of the r folder), with its lines in a log,
# and shows what it says about the package after the step's name: what it did, and below
# what it warns about (all of its lines when it stopped before it came to the package).
# Nothing can wait for an answer: the script has no terminal to read
run_step() {  # name, log, command ...
  local name=$1 log=$2 status lines first
  shift 2
  [ -t 1 ] && printf '  %s ...' "$name"
  "$@" < /dev/null > "$log" 2>&1
  status=$?
  [ -t 1 ] && printf '\r\033[K'
  # the lines from the one under the package's title to the next line of #, the summary's;
  # the lines under the first keep their own indentation, less what they all have
  lines=$(awk '
    /^#+$/ && length($0) == 80 { if (seen) exit; seen = 1; getline; next }
    NF { if (seen) kept[++k] = $0; else early[++n] = $0 }
    END {
      if (!seen) { for (i = 1; i <= n; i++) kept[i] = early[i]; k = n }
      least = -1
      for (i = 2; i <= k; i++) { match(kept[i], /^[ \t]*/); if (least < 0 || RLENGTH < least) least = RLENGTH }
      for (i = 1; i <= k; i++) {
        text = kept[i]
        if (i == 1) sub(/^[ \t]+/, "", text); else text = substr(text, least + 1)
        sub(/[ \t]+$/, "", text)
        print text
      }
    }' "$log")
  first=$(head -n 1 <<< "$lines")
  if [ $status -eq 0 ]; then
    printf '  %s: %s\n' "$name" "${first:-done}"
  else
    printf '  %s: %s%s%s\n' "$name" "$red" "${first:-failed, see $log}" "$reset"
  fi
  tail -n +2 <<< "$lines" | sed 's/^/    /'
  return $status
}

# prepares the package in folder $2 (as changed_packages gives it) of repository $1, named
# $3, whose website is $4, each step by the script of the r folder that does it. Stops at the
# first step that fails, which it puts in failed_step, with 1
prepare_package() {
  local dir=$1 prefix=$2 name=$3 site=$4 folder steps=() step
  folder=$dir${prefix:+/${prefix%/}}
  mapfile -t steps < <(steps_of "$dir" "$prefix" "$site")
  if [ ${#steps[@]} -eq 0 ]; then
    echo "  $name: nothing to prepare (no roxygen, website or manifest)"
    return 0
  fi
  echo "  preparing $name: $(printf '%s, ' "${steps[@]}" | sed 's/, $//')"
  for step in "${steps[@]}"; do
    # with bash, so that a step runs also where git left out the executable bit of its script
    case "$step" in
      "help pages") run_step "$step" "$out/$name.document.log" bash "$rdir/r_document_all.sh" "$dir" "$name" --yes ;;
      website)      run_step "$step" "$out/$name.pkgdown.log" bash "$rdir/r_pkgdown_all.sh" "$dir" "$name" --yes ;;
      # written only: without --no-push it would commit and push the manifest on its own
      manifest)     run_step "$step" "$out/$name.manifest.log" env ROOT="${folder%/*}" \
                      bash "$rdir/r_manifest_update_all.sh" "${folder##*/}" --yes --no-push ;;
    esac || { failed_step="the $step of $name"; return 1; }
  done
}

# the result of the check of a package just run: the Status line of its log.
# r_cmd_check_all.sh makes the package's folder anew for each check, so an older
# folder means that this run did not check it
status_of() {
  local work="$out/cache/r_cmd_check_all/$1"
  if [ ! "$work" -nt "$out/.start" ]; then
    echo "not checked"
  elif [ ! -f "$work/$1.Rcheck/00check.log" ]; then
    echo "build failed"
  else
    sed -n 's/^Status: //p' "$work/$1.Rcheck/00check.log" | tail -n 1 | grep . || echo "check did not finish"
  fi
}

# whether a check result lets the push through
passes() {
  case "$1" in
    OK)                return 0 ;;
    *ERROR*|*WARNING*) return 1 ;;
    *NOTE*)            [ $strict -eq 0 ] ;;
    *)                 return 1 ;;
  esac
}

# a row of the summary: repository, branch, number of commits, the time its preparing, check
# and push took, and what happened
line() { pad "$1" 32; echo -n ' '; pad "$2" 12; printf ' %7s %7s %s' "$3" "$4" "$5"; }

banner "Repositories"
echo "Looking for commits not on GitHub yet in $root"
[ $strict -eq 1 ] && echo "Strict: notes also stop a push"
[ $as_is -eq 1 ] && echo "As they are: no R package is prepared or checked"
[ $dry_run -eq 1 ] && echo "Dry run: nothing is changed or pushed"

# the repositories, and a misspelled name, which would otherwise push nothing, quietly
folders=(); found=()
shopt -s dotglob
# * and not */: the / would put sedzinfo after sedzinfo.github.io in the C locale
for dir in "$root"/*; do
  [ -e "$dir/.git" ] || continue
  wanted "$(basename "$dir")" || continue
  folders+=("$dir"); found+=("$(basename "$dir")")
done
missing=()
for want in "${only[@]}"; do
  printf '%s\n' "${found[@]}" | grep -qxF -- "$want" || missing+=("$want")
done
if [ ${#missing[@]} -gt 0 ]; then
  echo "${red}No repository named ${missing[*]} in $root${reset}"; exit 1
fi
if [ ${#folders[@]} -eq 0 ]; then
  echo "No git repositories in $root"; exit 1
fi

# the repositories that have a branch on GitHub to push to, fetched first, 8 at a time, so
# that a repository behind GitHub is seen
to_fetch=()
for dir in "${folders[@]}"; do
  branch=$(branch_of "$dir")
  [ -n "$branch" ] && [ -n "$(git -C "$dir" config "branch.$branch.merge")" ] && to_fetch+=("$dir")
done
fetch_all "${to_fetch[@]}"

# for the table at the end: pushed counts, in a dry run, the ones that it would push, and nothing
# the ones with nothing to push or nowhere to push to
not_pushed=(); summary=(); pushed=0; nothing=0; blocked=()
# the repositories with commits to push, each with its last commit, which is what is prepared,
# checked and pushed, the branch on GitHub it goes to, and the packages to prepare
dirs=(); repos=(); branches=(); shas=(); upstreams=(); remotes=(); merges=(); aheads=(); uncommitted=(); preps=()
for dir in "${folders[@]}"; do
  repo=$(basename "$dir")
  # the branch and where it is pushed to
  branch=$(branch_of "$dir"); remote=""; merge=""
  if [ -n "$branch" ]; then
    remote=$(git -C "$dir" config "branch.$branch.remote"); merge=$(git -C "$dir" config "branch.$branch.merge")
  fi
  if [ -z "$remote" ] || [ "$remote" = . ] || [ -z "$merge" ]; then
    # without an upstream branch there is nowhere to push to
    [ -z "$branch" ] && reason="detached HEAD" || reason="no upstream branch (git push -u origin $branch the first time)"
    summary+=("$(line "$repo" "$branch" "" "" "skipped: $reason")"); nothing=$((nothing + 1))
    continue
  fi
  fetch_result "$dir"
  if [ "$fetched" -eq 0 ]; then
    not_pushed+=("$repo"); summary+=("$(line "$repo" "$branch" "" "" "skipped: fetch failed (no connection?)")")
    continue
  fi
  # after the fetch, as the branch may have been deleted on GitHub (with fetch.prune)
  upstream=$(git -C "$dir" rev-parse -q --verify --symbolic-full-name "@{u}")
  sha=$(git -C "$dir" rev-parse -q --verify HEAD)
  if [ -z "$upstream" ] || [ -z "$sha" ]; then
    [ -z "$sha" ] && reason="no commits yet" || reason="its branch is not on GitHub (deleted there?)"
    summary+=("$(line "$repo" "$branch" "" "" "skipped: $reason")"); nothing=$((nothing + 1))
    continue
  fi
  ahead=$(git -C "$dir" rev-list --count "$upstream..$sha")
  behind=$(git -C "$dir" rev-list --count "$sha..$upstream")
  if [ "$ahead" -eq 0 ]; then
    nothing=$((nothing + 1)); continue
  fi
  if [ "$behind" -gt 0 ]; then
    not_pushed+=("$repo")
    summary+=("$(line "$repo" "$branch" "$ahead" "" "not pushed: $(count "$behind" commit) on GitHub to pull first (git_pull_all.sh)")")
    continue
  fi
  # the packages to prepare (none with --as-is); uncommitted files they are made from stop it here
  prep=""
  [ $as_is -eq 0 ] && prep=$(changed_packages "$dir" "$upstream" "$sha" prepare)
  sources=$(uncommitted_sources "$dir" "$prep")
  if [ -n "$sources" ]; then
    not_pushed+=("$repo"); blocked+=("$(pad "$repo" 32) $(on_one_line "$sources")")
    summary+=("$(line "$repo" "$branch" "$ahead" "" "not pushed: uncommitted in its package: $(on_one_line "$sources")")")
    continue
  fi
  # the uncommitted files, which stay here
  left=$(git -C "$dir" status --porcelain | wc -l)
  dirs+=("$dir"); repos+=("$repo"); branches+=("$branch"); shas+=("$sha")
  upstreams+=("$upstream"); remotes+=("$remote"); merges+=("$merge"); aheads+=("$ahead")
  uncommitted+=("$((left))") # $(( )): without the spaces that BSD wc puts before the number
  preps+=("$prep")
done

# the repositories that cannot be pushed as they are, and why
if [ ${#blocked[@]} -gt 0 ]; then
  echo
  echo "Not pushed: their help pages, website or manifest would be made from uncommitted files"
  echo "(commit or stash them, then run it again):"
  printf '  %s\n' "${blocked[@]}"
fi

# what is pushed, and the question before anything is changed
if [ ${#dirs[@]} -gt 0 ]; then
  echo
  if [ $as_is -eq 1 ]; then
    echo "Commits to push:"; question="Push them?"
  else
    echo "Commits to push, once the R packages they change are prepared and pass the check:"
    question="Prepare and check them, and push the ones that pass?"
  fi
  # the titles of the columns, in grey; "uncommitted" (the files that stay here) only when
  # there are some
  titles=$(printf '%-32s %-12s %7s' repository branch commits)
  for n in "${uncommitted[@]}"; do
    [ "$n" -gt 0 ] && { titles+=$(printf ' %11s' uncommitted); break; }
  done
  echo "  ${grey}${titles}${reset}"
  for i in "${!dirs[@]}"; do
    echo -n '  '; pad "${repos[$i]}" 32; echo -n ' '; pad "${branches[$i]}" 12
    printf ' %7s' "${aheads[$i]}"
    [ "${uncommitted[$i]}" -gt 0 ] && printf ' %s%11s%s' "$grey" "${uncommitted[$i]}" "$reset"
    echo
    # the commits are shown here with --as-is, as no part for each repository follows
    if [ $as_is -eq 1 ]; then
      git -C "${dirs[$i]}" log --format='    %h %s' "${upstreams[$i]}..${shas[$i]}" | head -n 5
      [ "${aheads[$i]}" -gt 5 ] && echo "    ..."
    fi
  done
  if [ $dry_run -eq 0 ] && [ $yes -eq 0 ]; then
    if [ ! -t 0 ]; then
      echo "Not a terminal, so nothing can be asked: add --yes to push"; exit 1
    fi
    yes_no "$question" || { echo "Nothing was changed or pushed"; exit 0; }
  fi
fi

for i in "${!dirs[@]}"; do
  dir=${dirs[$i]}; repo=${repos[$i]}; sha=${shas[$i]}; upstream=${upstreams[$i]}; ahead=${aheads[$i]}
  # with --as-is, the commit that was listed goes to the branch on GitHub, and that is all
  if [ $as_is -eq 1 ]; then
    target="${remotes[$i]}/${merges[$i]#refs/heads/}"; start=$SECONDS
    if [ $dry_run -eq 1 ]; then
      pushed=$((pushed + 1)); summary+=("$(line "$repo" "${branches[$i]}" "$ahead" "" "would push to $target")")
      continue
    fi
    if output=$(git -C "$dir" push -q "${remotes[$i]}" "$sha:${merges[$i]}" 2>&1); then
      result="pushed to $target"; pushed=$((pushed + 1))
    else
      # why, without git's lines that say only that it failed (To ..., hints)
      why=$(grep -v -e '^To ' -e '^hint:' -e 'failed to push some refs' <<< "$output" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | paste -sd '|' | sed 's/|/; /g')
      result="push failed: ${why:-$(tail -n 1 <<< "$output")}"; not_pushed+=("$repo")
    fi
    summary+=("$(line "$repo" "${branches[$i]}" "$ahead" "$(duration $((SECONDS - start)))" "$result")")
    continue
  fi
  echo
  banner "${bold}$repo${reset}  (${branches[$i]}, $(count "$ahead" commit) to push)"
  git -C "$dir" log --format='  %h %s' "$upstream..$sha" | head -n 5
  [ "$ahead" -gt 5 ] && echo "  ..."
  start=$SECONDS

  # what came while the list waited for an answer, or while other repositories were pushed:
  # commits that were not listed, another branch, uncommitted changes in a package
  result=""
  if [ "$(branch_of "$dir")" != "${branches[$i]}" ] || [ "$(git -C "$dir" rev-parse -q --verify HEAD)" != "$sha" ]; then
    result="not pushed: new commits or another branch since the list (run it again)"
  else
    sources=$(uncommitted_sources "$dir" "${preps[$i]}")
    [ -n "$sources" ] && result="not pushed: uncommitted in its package: $(on_one_line "$sources")"
  fi
  if [ -n "$result" ]; then
    echo "  ${red}$result${reset}"
    not_pushed+=("$repo"); summary+=("$(line "$repo" "${branches[$i]}" "$ahead" "$(duration $((SECONDS - start)))" "$result")")
    continue
  fi

  # the packages to prepare, each with its folder (as rwf/rwf/, or empty at the top) and website
  mapfile -t packages < <(grep . <<< "${preps[$i]}")
  if [ $dry_run -eq 1 ]; then
    if [ ${#packages[@]} -eq 0 ]; then
      result="would push (no R package changed)"
    else
      result="would prepare"
      for entry in "${packages[@]}"; do
        IFS='|' read -r prefix name site <<< "$entry"
        what=$(steps_of "$dir" "$prefix" "$site" | paste -sd ',' | sed 's/,/, /g')
        result+=" $name (${what:-nothing to prepare})"
      done
      result+=", check and push"
    fi
    echo "  ${green}$result${reset}"
    pushed=$((pushed + 1)); summary+=("$(line "$repo" "${branches[$i]}" "$ahead" "" "$result")")
    continue
  fi

  # each package prepared, and then the files that preparing writes, of all of them
  failed_step=""; help=(); website=(); manifest=()
  for entry in "${packages[@]}"; do
    IFS='|' read -r prefix name site <<< "$entry"
    prepare_package "$dir" "$prefix" "$name" "$site" || break
    help+=("${prefix}man" "${prefix}NAMESPACE" "${prefix}DESCRIPTION")
    [ -n "$site" ] && website+=("$site")
    manifest+=("${prefix}manifest.json")
  done
  if [ -n "$failed_step" ]; then
    result="not pushed: $failed_step failed (its files are left as they are)"
  elif [ "$(branch_of "$dir")" != "${branches[$i]}" ] || [ "$(git -C "$dir" rev-parse -q --verify HEAD)" != "$sha" ]; then
    # commits made (in RStudio, say) or another branch taken while it prepared: the commit
    # below would come after them, and push them too, though they were not listed
    result="not pushed: new commits or another branch while it prepared (what it made is left uncommitted)"
  fi
  if [ -n "$result" ]; then
    echo "  ${red}$result${reset}"
    not_pushed+=("$repo"); summary+=("$(line "$repo" "${branches[$i]}" "$ahead" "$(duration $((SECONDS - start)))" "$result")")
    continue
  fi

  # what preparing changed is committed, those files only, whatever else is staged
  paths=(); committed=0
  for path in "${help[@]}" "${website[@]}" "${manifest[@]}"; do
    if [ -e "$dir/$path" ] || [ -n "$(git -C "$dir" ls-files -- "$path" | head -n 1)" ]; then
      paths+=("$path")
    fi
  done
  if [ ${#paths[@]} -gt 0 ] && ! output=$(git -C "$dir" add -A -- "${paths[@]}" 2>&1); then
    result="not pushed: could not stage what preparing changed: $(head -n 1 <<< "$output")"
  elif [ ${#paths[@]} -gt 0 ] && ! git -C "$dir" diff --cached --quiet -- "${paths[@]}"; then
    parts=()
    git -C "$dir" diff --cached --quiet -- "${help[@]}" || parts+=("the help pages")
    [ ${#website[@]} -gt 0 ] && ! git -C "$dir" diff --cached --quiet -- "${website[@]}" && parts+=("the pkgdown website")
    git -C "$dir" diff --cached --quiet -- "${manifest[@]}" || parts+=("manifest.json")
    case ${#parts[@]} in
      1) message="Update ${parts[0]}" ;;
      2) message="Update ${parts[0]} and ${parts[1]}" ;;
      *) message="Update ${parts[0]}, ${parts[1]} and ${parts[2]}" ;;
    esac
    files=$(git -C "$dir" diff --cached --name-only --no-renames -- "${paths[@]}" | wc -l)
    # with the paths, the commit has these files only, and other staged changes stay staged
    if output=$(git -C "$dir" commit -q -m "$message" -- "${paths[@]}" 2>&1); then
      sha=$(git -C "$dir" rev-parse HEAD); committed=1
      echo "  committed $(count "$((files))" file) as ${sha:0:7}: $message"
    else
      result="not pushed: the commit failed: $(grep . <<< "$output" | head -n 1)"
    fi
  fi
  if [ -n "$result" ]; then
    echo "  ${red}$result${reset}"
    not_pushed+=("$repo"); summary+=("$(line "$repo" "${branches[$i]}" "$ahead" "$(duration $((SECONDS - start)))" "$result")")
    continue
  fi
  left=$(git -C "$dir" status --porcelain | wc -l)
  [ "$left" -gt 0 ] && echo "  $(count "$left" "uncommitted file") left here, neither checked nor pushed"
  # what is pushed: the commits listed, and the one made here
  ahead=$((ahead + committed))

  # the R packages whose built package the commits change, checked on a clean copy
  mapfile -t names < <(changed_packages "$dir" "$upstream" "$sha" build | cut -d'|' -f2)
  checked=""
  if [ ${#names[@]} -gt 0 ]; then
    echo "  checking ${names[*]} on a clean copy of the last commit"
    worktree=$(mktemp -d "$out/$repo.XXXXXX"); worktree_of=$dir
    if ! git -C "$dir" worktree add --detach -q "$worktree" "$sha" 2> "$out/$repo.worktree.log"; then
      result="not pushed: could not make a clean copy ($out/$repo.worktree.log)"
      echo "  ${red}$result${reset}"
      remove_worktree
      not_pushed+=("$repo"); summary+=("$(line "$repo" "${branches[$i]}" "$ahead" "$(duration $((SECONDS - start)))" "$result")")
      continue
    fi
    # the copy has a .git file where a repository has a .git folder. R CMD build
    # always leaves the folder out, but not the file, which R CMD check then notes
    # as a hidden file; the copy's .Rbuildignore leaves it out
    ignore="$worktree/.Rbuildignore"
    [ -s "$ignore" ] && [ -n "$(tail -c 1 "$ignore")" ] && echo >> "$ignore"
    echo '^\.git$' >> "$ignore"
    # r_cmd_check_all.sh's lines for each package, without its summary, with the clean copy
    # shown as the repository: its path, and the name of its folder, which is what
    # r_cmd_check_all.sh shows for a package at the top of the repository
    touch "$out/.start"
    copy=${worktree##*/}
    # with bash, so that it runs also where git left out the executable bit of the script
    XDG_CACHE_HOME="$out/cache" bash "$rdir/r_cmd_check_all.sh" "$worktree" "${names[@]}" < /dev/null 2>&1 |
      tee "$out/$repo.check.log" | {
        skip=0
        while IFS= read -r text; do
          case "$text" in
            *Summary*) skip=1 ;;
            Checking*|'#'*|"") ;;
            *)
              text=${text//"$worktree"/$repo}
              [ $skip -eq 0 ] && printf '  %s\n' "${text//"$copy"/$repo}" ;;
          esac
        done; }
    remove_worktree
    failing=()
    for name in "${names[@]}"; do
      status=$(status_of "$name")
      checked="$checked, $name $status"
      passes "$status" || failing+=("$name $status")
    done
    checked=${checked#, }
    if [ ${#failing[@]} -gt 0 ]; then
      result="not pushed: $(printf '%s, ' "${failing[@]}" | sed 's/, $//')"
      [ $committed -eq 1 ] && result+=" (what preparing changed stays committed here)"
      echo "  ${red}$result${reset}"
      not_pushed+=("$repo"); summary+=("$(line "$repo" "${branches[$i]}" "$ahead" "$(duration $((SECONDS - start)))" "$result")")
      continue
    fi
  fi

  # what the result says: the commit made here, and the check
  details=()
  [ $committed -eq 1 ] && details+=("committed $(count "$((files))" file)")
  if [ -n "$checked" ]; then
    details+=("checked: $checked")
  elif [ ${#packages[@]} -eq 0 ]; then
    details+=("no R package changed")
  fi
  extra=""; [ ${#details[@]} -gt 0 ] && extra=" ($(printf '%s; ' "${details[@]}" | sed 's/; $//'))"
  if git -C "$dir" push -q "${remotes[$i]}" "$sha:${merges[$i]}" > "$out/$repo.push.log" 2>&1; then
    result="pushed$extra"; pushed=$((pushed + 1))
    echo "  ${green}$result${reset}"
  else
    result="push failed (see $out/$repo.push.log)"
    echo "  ${red}$result${reset}"
    tail -n 5 "$out/$repo.push.log" | sed 's/^/    /'
    not_pushed+=("$repo")
  fi
  summary+=("$(line "$repo" "${branches[$i]}" "$ahead" "$(duration $((SECONDS - start)))" "$result")")
done

echo
banner "${bold}Summary${reset}"
if [ ${#summary[@]} -gt 0 ]; then
  printf '  %s%-32s %-12s %7s %7s %s%s\n' "$grey" repository branch commits time result "$reset"
  printf '  %s\n' "${summary[@]}"
  [ ${#not_pushed[@]} -gt 0 ] && echo "${red}Not pushed: ${not_pushed[*]}${reset}"
  echo
fi
would=""; [ $dry_run -eq 1 ] && would="would push"
totals repositories "$pushed" ${#not_pushed[@]} "$nothing" "$would"
[ ${#not_pushed[@]} -eq 0 ]
