#!/usr/bin/env bash
# Finds the email addresses in the tracked files of every git repository in ~/GitHub (or the
# folder given), so that none of your own addresses is in a public repository by mistake.
# Nothing is changed. It looks in every file that git tracks (git ls-files):
#   - text files, line by line
#   - PDF files: the text of each page, the targets of links (mailto:), the text of comments,
#     and the metadata (Author, Creator ...). Their text is compressed, so mutool (MuPDF)
#     reads them; it offers to install it (sudo apt install mupdf-tools), and unzip too
#   - Office and OpenDocument files (docx, xlsx, pptx, odt, ods, odp), part by part
# It skips other binary files and Git LFS pointer files, and says how many. An address is
# something like name@example.com: after the @ comes a domain with a dot and a top-level domain
# of letters, so ssh logins such as pi@192.168.2.17 or user@host are not addresses. Not
# addresses either: git@github.com (ssh), and what ends like a file, such as logo@2x.png.
# Each repository shows:
#   - Must not appear: your addresses that are in a tracked file (the problems), with the file
#     and line, the page of a PDF, or the part of an Office file
#   - Other addresses in files, with where they are (the addresses of others, noreply
#     addresses and the like): for information
#   - Commit addresses: the addresses of the authors and committers of git log --all, with
#     counts, and the effective user.email: for information. Changing them means rewriting the
#     history, which is your decision, so they are never problems
# Only repositories whose origin is on your own GitHub account are looked at; the others, such
# as those of an organization, are listed as skipped.
# Your addresses are never in this script: they are in a file outside the repositories,
# ~/.config/shell_scripts/emails.txt, one entry on a line, # starts a comment:
#   ok anna@example.com       the one address that may appear in a repository
#   anna@example.org          any other address of yours: it must not appear
#   skip some_repository      a repository that is not looked at
#   owner anna                the GitHub account (default sedzinfo)
# Without that file every address found is listed, and nothing is a problem.
#   git_emails_all.sh [folder] [repository ...]   every repository, or only the ones named
# The exit code is 1 if one of the addresses that must not appear is in a tracked file, or a
# file could not be read (or not searched, as mutool or unzip is missing).

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

root="$HOME/GitHub"; only=(); root_given=0
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    -*)        echo "Unknown option: $1 (see --help)"; exit 1 ;;
    *)
      # a path is the folder (a repository's name may also be a folder here)
      if [ $root_given -eq 0 ] && [[ "$1" == */* || "$1" == '~' || "$1" == . || "$1" == .. ]]; then
        root="${1/#\~/$HOME}"; root_given=1
      else
        only+=("$1")
      fi ;;
  esac
  shift
done

ask_folder
root=$(cd "$root" && pwd)

# your addresses, from the private file
emails_file="$HOME/.config/shell_scripts/emails.txt"
owner=sedzinfo; have_config=0
declare -A skip_repo=()
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
: > "$tmp/bad"; : > "$tmp/ok"
if [ -f "$emails_file" ]; then
  have_config=1; number=0
  while IFS= read -r line || [ -n "$line" ]; do
    number=$((number + 1))
    [ $number -eq 1 ] && line=${line#$'\xef\xbb\xbf'}   # the BOM that Notepad adds
    line=${line%$'\r'}; line=${line%%#*}
    read -r word rest <<< "$line"
    [ -z "$word" ] && continue
    rest=${rest%"${rest##*[![:space:]]}"}
    case "${word,,}" in
      ok)    [[ "$rest" == *@* ]] || { echo "$emails_file, line $number: ok needs an address"; exit 1; }
             printf '%s\n' "${rest,,}" >> "$tmp/ok" ;;
      skip)  [ -n "$rest" ] || { echo "$emails_file, line $number: skip needs a repository"; exit 1; }
             skip_repo[$rest]=1 ;;
      owner) [ -n "$rest" ] || { echo "$emails_file, line $number: owner needs a name"; exit 1; }
             owner=$rest ;;
      *@*)   [ -z "$rest" ] || { echo "$emails_file, line $number: one address on a line, not: $line"; exit 1; }
             printf '%s\n' "${word,,}" >> "$tmp/bad" ;;
      *)     echo "$emails_file, line $number: not an address, ok, skip or owner: $word"; exit 1 ;;
    esac
  done < "$emails_file"
fi

# the repositories to look at: those named, whose origin is on the owner's GitHub account
repos=(); skipped=(); checked=0
for dir in "$root"/*; do
  [ -e "$dir/.git" ] || continue
  repo=$(basename "$dir")
  wanted "$repo" || continue
  checked=$((checked + 1))
  if [ -n "${skip_repo[$repo]:-}" ]; then
    skipped+=("$repo|named in emails.txt"); continue
  fi
  if ! url=$(git -C "$dir" remote get-url origin 2> /dev/null); then
    skipped+=("$repo|no origin"); continue
  fi
  # the account after the host (a login, a port or a www. may come first), never a credential
  account=$(sed -nE 's#^([a-z][a-z0-9+.-]*://)?([^/@]*@)?(www\.)?github\.com(:[0-9]+)?[:/]+([^/@:]+)/.*$#\5#Ip' <<< "$url")
  if [ -z "$account" ]; then
    skipped+=("$repo|origin is not on GitHub")
  elif [ "${account,,}" != "${owner,,}" ]; then
    skipped+=("$repo|origin is $account's")
  else
    repos+=("$dir")
  fi
done
if [ $checked -eq 0 ]; then
  echo "No git repositories${only[*]:+ named ${only[*]}} in $root"; exit 1
fi

# mutool reads the PDF files, and unzip the Office files, so without them those are skipped
need_pdf=0; need_office=0
for dir in "${repos[@]}"; do
  [ -n "$(git -C "$dir" ls-files -- '*.[pP][dD][fF]' | head -n 1)" ] && need_pdf=1
  [ -n "$(git -C "$dir" ls-files -- '*.[dD][oO][cC][xX]' '*.[xX][lL][sS][xX]' '*.[pP][pP][tT][xX]' \
    '*.[oO][dD][tTsSpP]' | head -n 1)" ] && need_office=1
done
packages=()
[ $need_pdf -eq 1 ] && packages+=('mutool:mupdf-tools:reads PDF files')
[ $need_office -eq 1 ] && packages+=('unzip:unzip:reads Office files')
[ ${#packages[@]} -gt 0 ] && check_packages "${packages[@]}"
have_mutool=0; have_unzip=0
command -v mutool > /dev/null && have_mutool=1
command -v unzip > /dev/null && have_unzip=1

# The program that mutool runs, the same in git_emails_all.sh and git_emails_all.ps1, so that
# both find the same on Linux and Windows. It prints where, a tab and an address for each
# address in a PDF file: its pages, links, comments and metadata
js="$tmp/emails.js"
cat > "$js" << 'JS'
// The reader of the addresses, the same in git_emails_all.sh and git_emails_all.ps1.
// Argument: the file.
var pattern = /[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}/g;

function scan(where, text) {
  var found = (text || "").match(pattern);
  if (found) found.forEach(function (address) { print(where + "\t" + address); });
}

var doc;
try {
  doc = Document.openDocument(scriptArgs[0]);
} catch (e) {
  print("Error: it cannot be read as a PDF.");
  quit(1);
}
if (!doc.isPDF()) { print("Error: it is not a PDF."); quit(1); }
if (doc.needsPassword()) { print("Error: it is protected by a password."); quit(1); }

// the metadata: every text of the Info dictionary
try {
  doc.getTrailer().get("Info").forEach(function (value, key) {
    if (value.isString()) scan("metadata " + key, value.asString());
  });
} catch (e) { /* no Info dictionary */ }

for (var p = 0; p < doc.countPages(); p++) {
  var page = doc.loadPage(p);
  var where = "page " + (p + 1);
  var text = "";
  page.toStructuredText().walk({
    endLine: function () { text += "\n"; },
    onChar: function (c) { text += c; }
  });
  scan(where, text);
  page.getLinks().forEach(function (link) { scan(where + ", link", link.getURI()); });
  page.getAnnotations().forEach(function (annot) {
    scan(where + ", comment", annot.getContents());
    scan(where + ", comment", annot.getAuthor());
  });
}
JS

# the files that have their own reader below, so that git grep leaves them out (otherwise an
# uncompressed PDF is found twice, and a pointer with such a name is counted twice)
special=(); for e in pdf docx xlsx pptx odt ods odp; do special+=(":(exclude,icase)*.$e"); done

# whether a file is a Git LFS pointer, the few lines that stand for a file kept in LFS
is_pointer() { [ "$(head -c 23 "$1" 2> /dev/null | tr -d '\0')" = 'version https://git-lfs' ]; }

# the addresses of a PDF or Office file, as where<TAB>address, appended to $records. The
# unreadable ones are listed in unreadable
records="$tmp/records"
unreadable=()
read_pdf() {  # file path, name
  local output
  if ! output=$(mutool run "$js" "$1" 2> /dev/null); then
    unreadable+=("$2: ${output#Error: }"); return
  fi
  [ -n "$output" ] && awk -F'\t' -v name="$2" '{ print name ", " $1 "\t" $2 }' <<< "$output" >> "$records"
  # the metadata that XMP keeps (no such object in many files: no error then)
  mutool show -b "$1" trailer/Root/Metadata 2> /dev/null |
    LC_ALL=C grep -aoE "$email" | awk -v name="$2" '{ print name ", XMP metadata\t" $0 }' >> "$records"
  return 0
}
read_office() {  # file path, name
  local part
  local -a parts
  if ! mapfile -t parts < <(unzip -Z1 "$1" 2> /dev/null | grep -E '\.(xml|rels)$') || [ ${#parts[@]} -eq 0 ]; then
    unreadable+=("$2: it is not a zip archive of XML parts"); return
  fi
  # one look at all the parts, as most files have no address
  unzip -p "$1" '*.xml' '*.rels' 2> /dev/null | LC_ALL=C grep -aqE "$email" || return 0
  for part in "${parts[@]}"; do
    unzip -p "$1" "$part" 2> /dev/null | LC_ALL=C grep -aoE "$email" |
      awk -v name="$2" -v part="$part" '{ print name ", " part "\t" $0 }' >> "$records"
  done
  return 0
}

email='[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}'

# what is not searched, such as 2 binary files, 1 Git LFS pointer file (binary files, pointers)
not_searched() {
  local parts=()
  [ "$1" -gt 0 ] && parts+=("$(count "$1" "binary file")")
  [ "$2" -gt 0 ] && parts+=("$(count "$2" "Git LFS pointer file")")
  local IFS=','; local joined="${parts[*]}"
  echo "${joined//,/, }"
}

# an address padded to a width, for a table: the text first, then the color
pad() { local n=$(($2 - ${#1})); printf '%s%*s' "$1" $((n > 0 ? n : 0)) ''; }

# the length of the longest of the lines (up to the tab) in $1
widest() {
  local line w=0
  while IFS= read -r line; do line=${line%%$'\t'*}; [ ${#line} -gt "$w" ] && w=${#line}; done <<< "$1"
  echo "$w"
}

problem_repos=(); problem_count=0; read_failed=0
total_binary=0; total_pointers=0; tool_missing=0
for dir in "${repos[@]}"; do
  repo=$(basename "$dir")
  : > "$records"; unreadable=(); binary=0; pointers=0

  # the text files: git grep reads the files of the working tree that git tracks, and not the
  # binary ones. With -z a line is the file, the line number and the match, each ended by NUL
  LC_ALL=C git -C "$dir" grep -I -n -o -z -E "$email" -- . "${special[@]}" 2> /dev/null | tr '\0' '\t' |
    awk -F'\t' '{ print $1 ":" $2 "\t" $3 }' >> "$records"
  pointers=$(git -C "$dir" grep -I -l -e '^version https://git-lfs.github.com/spec/v1$' -- . "${special[@]}" 2> /dev/null | wc -l)
  declare -A is_text=()
  while IFS= read -r -d '' file; do is_text[$file]=1; done < <(git -C "$dir" grep -I -l -z -e '' 2> /dev/null)

  # the PDF and Office files, and a count of the binary files that are skipped
  while IFS= read -r -d '' file; do
    path="$dir/$file"
    [ -f "$path" ] || continue
    [ -L "$path" ] && continue
    ext=""; [[ "$file" == *.* ]] && ext=${file##*.}
    case "${ext,,}" in
      pdf|docx|xlsx|pptx|odt|ods|odp)
        if is_pointer "$path"; then pointers=$((pointers + 1)); continue; fi
        if [ "${ext,,}" = pdf ]; then
          if [ $have_mutool -eq 1 ]; then read_pdf "$path" "$file"; else tool_missing=$((tool_missing + 1)); fi
        else
          if [ $have_unzip -eq 1 ]; then read_office "$path" "$file"; else tool_missing=$((tool_missing + 1)); fi
        fi ;;
      *)
        [ -n "${is_text[$file]:-}" ] || { [ -s "$path" ] && binary=$((binary + 1)); } ;;
    esac
  done < <(git -C "$dir" ls-files -z)
  unset is_text

  # one line for each address and place, the addresses that are no addresses left out, the
  # allowed one too: kind (bad or other), address, where
  awk -F'\t' -v badfile="$tmp/bad" -v okfile="$tmp/ok" '
    BEGIN {
      while ((getline a < badfile) > 0) bad[a] = 1
      while ((getline a < okfile) > 0) ok[a] = 1
      n = split("png jpg jpeg gif svg webp ico bmp css js json map ts md txt html htm xml yml yaml rds rda csv pdf", t, " ")
      for (i = 1; i <= n; i++) file[t[i]] = 1
      n = split("github.com gitlab.com bitbucket.org", h, " ")
      for (i = 1; i <= n; i++) host[h[i]] = 1
    }
    {
      address = tolower($2); sub(/^[._%+-]+/, "", address)
      split(address, part, "@"); domain = part[2]; tld = domain; sub(/.*\./, "", tld)
      if (tld in file) next
      if (part[1] == "git" && domain in host) next
      if (address in ok) next
      line = ((address in bad) ? "bad" : "other") "\t" address "\t" $1
      if (!(line in seen)) { seen[line] = 1; print line }
    }' "$records" > "$tmp/found"

  mapfile -t problems < <(awk -F'\t' '$1 == "bad" { print $3 "\t" $2 }' "$tmp/found")
  # the other addresses, once each, with the number of places and the first three
  mapfile -t others < <(awk -F'\t' '
    $1 == "other" {
      if (!($2 in count)) order[++n] = $2
      count[$2]++
      if (count[$2] <= 3) where[$2] = where[$2] (count[$2] > 1 ? "; " : "") $3
    }
    END { for (i = 1; i <= n; i++) { a = order[i]; print count[a] "\t" a "\t" where[a] (count[a] > 3 ? " and " count[a] - 3 " more" : "") } }' "$tmp/found" |
    LC_ALL=C sort -t $'\t' -k1,1nr -k2,2)

  echo
  banner "${bold}$repo${reset}"
  if [ ${#problems[@]} -gt 0 ]; then
    problem_repos+=("$repo"); problem_count=$((problem_count + ${#problems[@]}))
    width=$(widest "$(printf '%s\n' "${problems[@]}")"); [ "$width" -lt 5 ] && width=5
    echo "  Must not appear:"
    echo "    $grey$(pad Where "$width")  Address$reset"
    for line in "${problems[@]}"; do
      IFS=$'\t' read -r where address <<< "$line"
      echo "    $(pad "$where" "$width")  $red$address$reset"
    done
  fi
  if [ ${#others[@]} -gt 0 ]; then
    [ $have_config -eq 1 ] && echo "  Other addresses in files:" || echo "  Addresses in files:"
    width=0
    for line in "${others[@]}"; do a=${line#*$'\t'}; a=${a%%$'\t'*}; [ ${#a} -gt "$width" ] && width=${#a}; done
    [ "$width" -lt 7 ] && width=7
    echo "    ${grey}Places  $(pad Address "$width")  Where$reset"
    for line in "${others[@]}"; do
      IFS=$'\t' read -r n address where <<< "$line"
      printf '    %6d  %s  %s\n' "$n" "$(pad "$address" "$width")" "$where"
    done
  fi
  if [ ${#problems[@]} -eq 0 ] && [ ${#others[@]} -eq 0 ]; then
    echo "  No addresses in files"
  fi

  # the addresses of the commits: authors and committers of every branch and tag
  mapfile -t commits < <(git -C "$dir" log --all --format='%ae%x09%ce' 2> /dev/null | awk -F'\t' '
    { a = tolower($1); c = tolower($2); if (a == "") a = "(empty)"; if (c == "") c = "(empty)"
      authored[a]++; committed[c]++; seen[a] = 1; seen[c] = 1 }
    END { for (x in seen) print authored[x] + committed[x] "\t" authored[x] + 0 "\t" committed[x] + 0 "\t" x }' |
    LC_ALL=C sort -t $'\t' -k1,1nr -k4,4 | cut -f 2-)
  email_now=$(git -C "$dir" config user.email 2> /dev/null)
  if [ ${#commits[@]} -gt 0 ]; then
    width=7
    for line in "${commits[@]}"; do a=${line##*$'\t'}; [ ${#a} -gt "$width" ] && width=${#a}; done
    echo "  Commit addresses (git log --all):"
    echo "    ${grey}Authored  Committed  Address$reset"
    for line in "${commits[@]}"; do
      IFS=$'\t' read -r authored committed address <<< "$line"
      note=""
      if grep -qxF -- "$address" "$tmp/bad"; then note="${grey}(on your list: must not appear)${reset}"
      elif grep -qxF -- "$address" "$tmp/ok"; then note="${grey}(your allowed address)${reset}"; fi
      [ -n "$note" ] && address="$(pad "$address" "$width")  $note"; note=""
      printf '    %8d  %9d  %s%s\n' "$authored" "$committed" "$address" "$note"
    done
  else
    echo "  No commits"
  fi
  echo "  user.email for new commits: ${email_now:-not set}"

  if [ "$binary" -gt 0 ] || [ "$pointers" -gt 0 ]; then
    echo "  Not searched: $(not_searched "$binary" "$pointers")"
  fi
  for line in "${unreadable[@]}"; do
    echo "  ${yellow}Could not be read: $line${reset}"
    read_failed=$((read_failed + 1))
  done
  total_binary=$((total_binary + binary)); total_pointers=$((total_pointers + pointers))
done

echo
banner "${bold}Summary${reset}"
echo "Looked at $(count "${#repos[@]}" repository) of $root"
if [ ${#skipped[@]} -gt 0 ]; then
  echo "Skipped $(count "${#skipped[@]}" repository), as only the GitHub account $owner is looked at:"
  for entry in "${skipped[@]}"; do
    printf '  %s  %s(%s)%s\n' "${entry%%|*}" "$grey" "${entry#*|}" "$reset"
  done
fi
if [ $total_binary -gt 0 ] || [ $total_pointers -gt 0 ]; then
  echo "Not searched: $(not_searched "$total_binary" "$total_pointers")"
fi
[ $have_mutool -eq 0 ] && [ $need_pdf -eq 1 ] && echo "${yellow}mutool is missing: PDF files were not searched${reset}"
[ $have_unzip -eq 0 ] && [ $need_office -eq 1 ] && echo "${yellow}unzip is missing: Office files were not searched${reset}"
[ $tool_missing -gt 0 ] && echo "${yellow}Incomplete: $(count "$tool_missing" "PDF or Office file") not searched${reset}"
if [ $have_config -eq 0 ]; then
  echo "No list of your addresses, so every address found is shown, and none is a problem."
  echo "To have your own reported, make ${emails_file/#$HOME/\~}, outside any repository:"
  echo "  ok anna@example.com       the one address that may appear in a repository"
  echo "  anna@example.org          another address of yours: it must not appear"
elif [ $problem_count -gt 0 ]; then
  names=$(printf '%s, ' "${problem_repos[@]}"); names=${names%, }
  echo "${red}Addresses that must not appear: $(count "$problem_count" place) in $names${reset}"
elif [ ${#repos[@]} -eq 0 ]; then
  echo "No repository was looked at, so nothing was checked"
elif [ ! -s "$tmp/bad" ]; then
  echo "emails.txt lists no address that must not appear, so nothing was checked"
elif [ $tool_missing -gt 0 ]; then
  echo "${yellow}Not complete: no address that must not appear was found, but some files were not searched${reset}"
else
  echo "${green}None of your addresses that must not appear is in a tracked file${reset}"
fi
[ $read_failed -gt 0 ] && echo "${yellow}$(count "$read_failed" file) could not be read${reset}"
[ $problem_count -eq 0 ] && [ $read_failed -eq 0 ] && [ $tool_missing -eq 0 ]
