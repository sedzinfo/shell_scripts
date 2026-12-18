#!/usr/bin/env bash
# Pushes the commits of every git repository in ~/GitHub (or the folder given) that are not
# on GitHub yet, as git push in each one would, without checking anything first
# (git_push_prepared_all.sh prepares the R packages and runs R CMD check before it pushes).
# Nothing is committed: uncommitted changes stay here. It lists the repositories with commits
# to push, with their commits, and asks first.
#   git_push_all.sh [folder] [repository ...]   every repository, or only the ones named
#   git_push_all.sh --dry-run                   only shows what it would push
#   git_push_all.sh --yes                       pushes without asking first
# The folder is given as a path (~/GitHub, ., ../work): a plain word is a repository. A
# repository behind GitHub (pull first, with git_pull_all.sh), on a detached HEAD or without
# an upstream branch is skipped. Only the commit that was listed is pushed, to the branch's
# upstream. The exit code is 1 if any repository with commits to push was not pushed.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

root="$HOME/GitHub"; dry_run=0; yes=0; only=(); root_given=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry_run=1 ;;
    --yes)     yes=1 ;;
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

ask_folder
root=$(cd "$root" && pwd)

# the branch a repository is on (also without commits yet), or nothing on a detached HEAD;
# without --short, which gives heads/main when a tag is named main too
branch_of() {
  local ref
  ref=$(git -C "$1" symbolic-ref -q HEAD) && printf '%s\n' "${ref#refs/heads/}"
}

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

# a row of the summary: repository, branch, number of commits, and what happened
line() { printf '%-32s %-12s %7s %s' "$1" "$2" "$3" "$4"; }

# for the table at the end: pushed counts, in a dry run, the ones that it would push, and nothing
# the ones with nothing to push or nowhere to push to
not_pushed=(); summary=(); pushed=0; nothing=0
dirs=(); repos=(); branches=(); shas=(); upstreams=(); remotes=(); merges=(); aheads=(); uncommitted=()
for dir in "${folders[@]}"; do
  repo=$(basename "$dir")
  # the branch (also in a repository without commits yet) and where it is pushed to
  branch=$(branch_of "$dir"); remote=""; merge=""
  if [ -n "$branch" ]; then
    remote=$(git -C "$dir" config "branch.$branch.remote"); merge=$(git -C "$dir" config "branch.$branch.merge")
  fi
  if [ -z "$remote" ] || [ "$remote" = . ] || [ -z "$merge" ]; then
    # without an upstream branch there is nowhere to push to
    [ -z "$branch" ] && reason="detached HEAD" || reason="no upstream branch (git push -u origin $branch the first time)"
    summary+=("$(line "$repo" "$branch" "" "skipped: $reason")"); nothing=$((nothing + 1))
    continue
  fi
  fetch_result "$dir"
  if [ "$fetched" -eq 0 ]; then
    not_pushed+=("$repo"); summary+=("$(line "$repo" "$branch" "" "skipped: fetch failed (no connection?)")")
    continue
  fi
  # after the fetch, as the branch may have been deleted on GitHub (with fetch.prune)
  upstream=$(git -C "$dir" rev-parse -q --verify --symbolic-full-name "@{u}")
  sha=$(git -C "$dir" rev-parse -q --verify HEAD)
  if [ -z "$upstream" ] || [ -z "$sha" ]; then
    [ -z "$sha" ] && reason="no commits yet" || reason="its branch is not on GitHub (deleted there?)"
    summary+=("$(line "$repo" "$branch" "" "skipped: $reason")"); nothing=$((nothing + 1))
    continue
  fi
  ahead=$(git -C "$dir" rev-list --count "$upstream..$sha")
  behind=$(git -C "$dir" rev-list --count "$sha..$upstream")
  if [ "$ahead" -eq 0 ]; then
    nothing=$((nothing + 1)); continue
  fi
  if [ "$behind" -gt 0 ]; then
    not_pushed+=("$repo")
    summary+=("$(line "$repo" "$branch" "$ahead" "not pushed: $(count "$behind" commit) on GitHub to pull first (git_pull_all.sh)")")
    continue
  fi
  # the uncommitted files, which stay here
  changed=$(git -C "$dir" status --porcelain | wc -l)
  dirs+=("$dir"); repos+=("$repo"); branches+=("$branch"); shas+=("$sha")
  upstreams+=("$upstream"); remotes+=("$remote"); merges+=("$merge"); aheads+=("$ahead")
  uncommitted+=("$((changed))") # $(( )): without the spaces that BSD wc puts before the number
done

# what is pushed, and the question before anything is
if [ ${#dirs[@]} -gt 0 ]; then
  banner "Repositories"
  echo "Commits to push in $root:"
  # the titles of the columns, in grey; "uncommitted" (the files that stay here) only when
  # there are some
  titles=$(printf '%-32s %-12s %7s' repository branch commits)
  for n in "${uncommitted[@]}"; do
    [ "$n" -gt 0 ] && { titles+=$(printf ' %11s' uncommitted); break; }
  done
  echo "  ${grey}${titles}${reset}"
  for i in "${!dirs[@]}"; do
    # the name in bold: padded first, as printf would count the bold
    printf -v name '%-32s' "${repos[$i]}"
    printf '  %s %-12s %7s' "${bold}${name}${reset}" "${branches[$i]}" "${aheads[$i]}"
    [ "${uncommitted[$i]}" -gt 0 ] && printf ' %s%11s%s' "$grey" "${uncommitted[$i]}" "$reset"
    echo
    git -C "${dirs[$i]}" log --format='    %h %s' "${upstreams[$i]}..${shas[$i]}" | head -n 5
    [ "${aheads[$i]}" -gt 5 ] && echo "    ..."
  done
  if [ $dry_run -eq 0 ] && [ $yes -eq 0 ]; then
    if [ ! -t 0 ]; then
      echo "Not a terminal, so nothing can be asked: add --yes to push"; exit 1
    fi
    yes_no "Push them?" || { echo "Nothing was pushed"; exit 0; }
  fi
fi

for i in "${!dirs[@]}"; do
  dir=${dirs[$i]}; repo=${repos[$i]}; sha=${shas[$i]}
  target="${remotes[$i]}/${merges[$i]#refs/heads/}"
  if [ $dry_run -eq 1 ]; then
    summary+=("$(line "$repo" "${branches[$i]}" "${aheads[$i]}" "would push to $target")")
    pushed=$((pushed + 1)); continue
  fi
  # the commit that was listed, to the branch on GitHub; git prints why when it fails
  if output=$(git -C "$dir" push -q "${remotes[$i]}" "$sha:${merges[$i]}" 2>&1); then
    summary+=("$(line "$repo" "${branches[$i]}" "${aheads[$i]}" "${green}pushed${reset} to $target")")
    pushed=$((pushed + 1))
  else
    not_pushed+=("$repo")
    # why, without git's lines that say only that it failed (To ..., hints)
    why=$(grep -v -e '^To ' -e '^hint:' -e 'failed to push some refs' <<< "$output" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | paste -sd '|' | sed 's/|/; /g')
    summary+=("$(line "$repo" "${branches[$i]}" "${aheads[$i]}" "${red}push failed:${reset} ${why:-$(tail -n 1 <<< "$output")}")")
  fi
done

echo
banner "${bold}Summary${reset}"
if [ ${#summary[@]} -gt 0 ]; then
  printf '  %s%-32s %-12s %7s %s%s\n' "$grey" repository branch commits result "$reset"
  printf '  %s\n' "${summary[@]}"
  [ $dry_run -eq 1 ] && echo "Dry run: nothing was pushed"
  [ ${#not_pushed[@]} -gt 0 ] && echo "${red}Not pushed: ${not_pushed[*]}${reset}"
  echo
fi
would=""; [ $dry_run -eq 1 ] && would="would push"
totals repositories "$pushed" ${#not_pushed[@]} "$nothing" "$would"
[ ${#not_pushed[@]} -eq 0 ]
