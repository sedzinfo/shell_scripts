#!/usr/bin/env bash
# Pulls every git repository in ~/GitHub (or the folder given).
# --ff-only: a repository is only moved forward; if it has diverged from GitHub,
# it shows what a reset to GitHub's version would delete and asks; otherwise it
# is skipped (and listed at the end), never merged or rebased.
#   git_pull_all.sh [folder]

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

case "${1:-}" in
  -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
esac
root="${1:-$HOME/GitHub}"

ask_folder
pulled=(); current=0; failed=()

# the branch a repository is on (also without commits yet), or nothing on a detached HEAD;
# without --short, which gives heads/main when a tag is named main too
branch_of() {
  local ref
  ref=$(git -C "$1" symbolic-ref -q HEAD) && printf '%s\n' "${ref#refs/heads/}"
}

shopt -s dotglob
# fetch first, all at once (8 at a time), the repositories the loop below would fetch: so
# that a reset is offered only when GitHub could be reached
to_fetch=()
# * and not */: the / would put sedzinfo after sedzinfo.github.io in the C locale
for dir in "$root"/*; do
  [ -e "$dir/.git" ] || continue
  branch=$(branch_of "$dir") || continue
  [ -n "$(git -C "$dir" config "branch.$branch.merge")" ] && to_fetch+=("$dir")
done
fetch_all "${to_fetch[@]}"

for dir in "$root"/*; do
  [ -e "$dir/.git" ] || continue
  name=$(basename "$dir")
  # the branch, also in a repository without commits yet
  branch=$(branch_of "$dir") || branch=HEAD
  echo
  banner "${bold}$name${reset}  ($branch)"

  if [ "$branch" = "HEAD" ]; then
    echo "    detached HEAD, skipped"
    failed+=("$name: detached HEAD")
    continue
  fi
  if [ -z "$(git -C "$dir" config "branch.$branch.merge")" ]; then
    echo "    no upstream branch, skipped"
    failed+=("$name: no upstream branch")
    continue
  fi
  # fetched above: what git said, and whether it could
  fetch_result "$dir"
  [ -n "$fetch_said" ] && printf '%s\n' "$fetch_said" >&2
  if [ "$fetched" -eq 0 ]; then
    failed+=("$name: fetch failed (no connection?)")
    continue
  fi
  if ! git -C "$dir" rev-parse -q --verify "@{u}" > /dev/null; then
    echo "    its branch is not on GitHub (deleted there?), skipped"
    failed+=("$name: its branch is not on GitHub")
    continue
  fi

  before=$(git -C "$dir" rev-parse -q --verify HEAD)
  if git -C "$dir" -c advice.diverging=false merge --ff-only "@{u}"; then
    if [ "$(git -C "$dir" rev-parse -q --verify HEAD)" = "$before" ]; then
      current=$((current + 1))
    else
      pulled+=("$name")
    fi
  else
    # show what a reset would throw away, then ask (anything but y/yes means no)
    # (each heading only when there are any)
    if [ -n "$(git -C "$dir" log --oneline "@{u}..HEAD")" ]; then
      echo "    --- local commits that are not on GitHub:"
      git -C "$dir" log --oneline "@{u}..HEAD" | sed 's/^/    /'
    fi
    if [ -n "$(git -C "$dir" status -s --untracked-files=no)" ]; then
      echo "    --- uncommitted changes:"
      git -C "$dir" status -s --untracked-files=no | sed 's/^/    /'
    fi
    # files git does not track here that GitHub's version has: the reset replaces
    # them with GitHub's. The other untracked files are kept
    replaced=$(comm -13 <(git -C "$dir" -c core.quotePath=false ls-tree -r --name-only HEAD 2> /dev/null | sort) \
      <(git -C "$dir" -c core.quotePath=false ls-tree -r --name-only "@{u}" | sort) |
      while IFS= read -r file; do [ -e "$dir/$file" ] && printf '%s\n' "$file"; done)
    if [ -n "$replaced" ]; then
      echo "    --- files git does not track here, which the GitHub version replaces:"
      sed 's/^/    /' <<< "$replaced"
    fi
    read -r -p "    git reset --hard $(git -C "$dir" rev-parse --abbrev-ref "@{u}")? This DELETES the above [y/N]: " answer
    if [[ "$answer" =~ ^[Yy]([Ee][Ss])?$ ]]; then
      git -C "$dir" reset --hard "@{u}" && pulled+=("$name (reset --hard)") || failed+=("$name")
    else
      failed+=("$name")
    fi
  fi
done

echo
banner "${bold}Summary${reset}"
[ ${#pulled[@]} -gt 0 ] && { echo "Pulled:"; printf '  %s\n' "${pulled[@]}"; echo; }
[ ${#failed[@]} -gt 0 ] && { echo "Not pulled:"; printf '  %s\n' "${failed[@]}"; echo; }
# nothing was done for the ones that were already up to date
totals repositories ${#pulled[@]} ${#failed[@]} "$current"
[ ${#failed[@]} -eq 0 ]
