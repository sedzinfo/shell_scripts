#!/usr/bin/env bash
# One line per git repository in ~/GitHub (or the folder given): its branch, how many
# files are uncommitted, what is not yet on GitHub, and the date and time of the newest
# uncommitted change. Nothing is changed; the remote branches are fetched first so the
# counts are up to date (add --no-fetch to skip that, e.g. without internet).
#   git_status_all.sh [folder] [--no-fetch]

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

root="$HOME/GitHub"; fetch=1
for arg in "$@"; do
  case "$arg" in
    --no-fetch) fetch=0 ;;
    -h|--help)  sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    *)          root="$arg" ;;
  esac
done

ask_folder

attention=0

shopt -s dotglob
banner "Repositories"
# the repositories; unless --no-fetch, all fetched first, 8 at a time
repos=()
# * and not */: the / would put sedzinfo after sedzinfo.github.io in the C locale
for dir in "$root"/*; do [ -e "$dir/.git" ] && repos+=("$dir"); done
[ $fetch -eq 1 ] && fetch_all "${repos[@]}"

# a note about a repository: its color, then its text
note() { colors+=("$1"); notes+=("$2"); }

# the columns of each repository, printed once all are known, so that the dates and times
# line up after the notes, the longest of which sets their width
names=(); branches=(); numbers=(); texts=(); plains=(); days=(); clocks=()
for dir in "${repos[@]}"; do
  # with as few git commands as possible, as starting git takes time on Windows: the branch,
  # also in a repository without commits yet; the commits to push and to pull, when it has an
  # upstream branch; and the number of uncommitted files
  branch=HEAD; ahead=""; behind=""; changed=0
  while read -r kind key value other; do
    case "$kind $key" in
      "# branch.head") [ "$value" = "(detached)" ] || branch=$value ;;
      "# branch.ab")   ahead=${value#+}; behind=${other#-} ;;
      "# "*)           ;;
      *)               changed=$((changed + 1)) ;;
    esac
  done < <(git -C "$dir" status --porcelain=v2 --branch)

  colors=(); notes=()
  # the uncommitted files: their number, "uncommitted" first among the notes, and the date and
  # time of the file changed last: the files inside new folders too, not deleted files (they
  # have no date), and the new name of a renamed file. All empty when everything is committed
  number=""; day=""; clock=""
  if [ $changed -gt 0 ]; then
    number=$changed
    note "$red" uncommitted
    latest=0
    while IFS= read -r -d '' entry; do
      state=${entry:0:2}
      path=${entry:3}
      [[ $state == R* || $state == C* ]] && IFS= read -r -d '' _ # the old name of a rename
      [ -e "$dir/$path" ] || continue
      t=$(stat -c %Y "$dir/$path" 2> /dev/null || stat -f %m "$dir/$path" 2> /dev/null) || continue
      [ "$t" -gt "$latest" ] && latest=$t
    done < <(git -C "$dir" status --porcelain -z --untracked-files=all)
    if [ "$latest" -gt 0 ]; then
      stamp=$(date -d "@$latest" '+%d/%m/%Y %H:%M' 2> /dev/null || date -r "$latest" '+%d/%m/%Y %H:%M')
      day=${stamp% *}; clock=${stamp#* }
    fi
  fi
  if [ $fetch -eq 1 ]; then
    fetch_result "$dir"
    [ "$fetched" -eq 1 ] || note "$yellow" "not fetched"
  fi
  # on a detached HEAD git can count the commits of the branch it was on, so that comes first
  if [ "$branch" = "HEAD" ]; then
    note "$yellow" "detached HEAD"
  elif [ -n "$ahead" ]; then
    [ "$ahead" -gt 0 ] && note "$red" "$ahead to push"
    [ "$behind" -gt 0 ] && note "$yellow" "$behind to pull"
  else
    note "$yellow" "no upstream branch"
  fi
  # the other branches with commits that are on no branch of GitHub, and the stashes
  others=0; stashes=0
  while IFS= read -r ref; do
    [ "$ref" = "refs/heads/$branch" ] && continue
    [ "$ref" = refs/stash ] && { stashes=$(git -C "$dir" stash list | wc -l); continue; }
    [ "$(git -C "$dir" rev-list --count "$ref" --not --remotes)" -gt 0 ] && others=$((others + 1))
  done < <(git -C "$dir" for-each-ref --format='%(refname)' refs/heads refs/stash)
  [ $others -eq 1 ] && note "$red" "1 other branch not on GitHub"
  [ $others -gt 1 ] && note "$red" "$others other branches not on GitHub"
  [ "$stashes" -gt 0 ] && note "$red" "$stashes stashed"

  if [ ${#notes[@]} -eq 0 ]; then
    note "$green" clean
  else
    attention=$((attention + 1))
  fi
  # the notes joined by commas, in their colors, and without the colors, for their width
  text=""; plain=""
  for i in "${!notes[@]}"; do
    [ "$i" -gt 0 ] && { text+=", "; plain+=", "; }
    text+="${colors[$i]}${notes[$i]}${reset}"
    plain+="${notes[$i]}"
  done
  names+=("$(basename "$dir")"); branches+=("$branch"); numbers+=("$number")
  texts+=("$text"); plains+=("$plain"); days+=("$day"); clocks+=("$clock")
done

# the notes are as wide as the longest of those followed by a date (the others end the line)
width=0
for i in "${!names[@]}"; do
  [ -n "${days[$i]}" ] && [ ${#plains[$i]} -gt $width ] && width=${#plains[$i]}
done
# the titles of the columns, in grey; "last change" only when there are dates under it
if [ ${#names[@]} -gt 0 ]; then
  if [ $width -gt 0 ]; then
    printf '%s%-32s %-12s %5s %-*s  %s%s\n' "$grey" repository branch files "$width" status "last change" "$reset"
  else
    printf '%s%-32s %-12s %5s %s%s\n' "$grey" repository branch files status "$reset"
  fi
fi
for i in "${!names[@]}"; do
  # the number right-aligned and red: colored after the padding, which would count the colors
  printf -v number '%5s' "${numbers[$i]}"
  [ -n "${numbers[$i]}" ] && number="${red}${number}${reset}"
  pad "${names[$i]}" 32; echo -n ' '; pad "${branches[$i]}" 12
  echo -n " $number ${texts[$i]}"
  [ -n "${days[$i]}" ] && printf '%*s  %s  %s' $((width - ${#plains[$i]})) '' "${days[$i]}" "${clocks[$i]}"
  echo
done

echo
banner "${bold}Summary${reset}"
if [ $attention -eq 0 ]; then
  echo "${green}Everything is on GitHub${reset}"
elif [ $attention -eq 1 ]; then
  echo "1 repository needs attention"
else
  echo "$attention repositories need attention"
fi
