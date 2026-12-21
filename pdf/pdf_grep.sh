#!/usr/bin/env bash
# Searches for words or phrases in many PDF files at once and shows where they are: for each
# file with matches, the page and the line, with the match marked in color on a terminal. It
# ignores case and accents, Greek ones included, so Έκθεση, ΕΚΘΕΣΗ, εκθεση and έκθεσή all match
# one another, σ and ς are the same letter, and so are é, e and E, and a ligature is read as
# its letters (ﬁ as fi, and likewise ² as 2); --exact turns this off. A
# folder means all the PDFs in it and in the folders inside it, so that a file in a subfolder
# is never missed. The pattern is plain text, not a regular expression (except that | separates
# several patterns), and spaces of any kind and any number match each other. A line is searched
# on its own: a phrase that the page breaks over two lines is not found, nor is a word split
# with a hyphen. Uses pdftotext (poppler-utils) for the text of each page and perl for the
# folding; when one is missing, it offers to install it (sudo apt install poppler-utils).
#   pdf_grep.sh Έκθεση report.pdf             the lines with the word, for each page
#   pdf_grep.sh "annual report" reports/      the PDFs of a folder, and of its subfolders
#   pdf_grep.sh 'έκθεση|αναφορά' a.pdf b.pdf  several patterns, with | between: any one of them
#   pdf_grep.sh -c Έκθεση reports/            only how many matches each file has
#   pdf_grep.sh -L Έκθεση reports/            also lists the files without matches
#   pdf_grep.sh -w art reports/               whole words only: art, not part or smart
#   pdf_grep.sh --exact Έκθεση reports/       the same case and accents only
#   pdf_grep.sh 'A\|B' table.pdf              \| is a | itself: finds A|B
# The pattern is plain text, so \| stands for a | itself. With -e PATTERN, every other
# argument is a file or a folder (a pattern that starts with a dash needs it); a file that
# starts with a dash is given after -- or as ./name. A link to a PDF is searched like the
# PDF, a link to a folder is not followed. The files are
# searched in the order given, those of a folder sorted by name. A file that is not a PDF is an
# error, as is one that is missing or has a password. The exit code is 0 when something was
# found, 1 when nothing was found and 2 when a file could not be read or another error
# happened, even if something was found in the other files.

exact=0; word=0; count_only=0; missing=0; pattern=''; args=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)    sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    -x|--exact)   exact=1 ;;
    -w|--word)    word=1 ;;
    -c|--count)   count_only=1 ;;
    -L|--missing) missing=1 ;;
    -e|--pattern)
      [ $# -ge 2 ] || { echo "$1 needs the text to look for"; exit 2; }
      pattern=$2; shift ;;
    --pattern=*)  pattern=${1#--pattern=} ;;
    --)           shift; args+=("$@"); break ;;
    -?*)          echo "Unknown option: $1 (see --help)"; exit 2 ;;
    *)            args+=("$1") ;;
  esac
  shift
done

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 2

# without -e the first argument is the pattern
if [ -z "$pattern" ] && [ ${#args[@]} -gt 0 ]; then
  pattern=${args[0]}; args=("${args[@]:1}")
fi
if [ -z "$pattern" ] || [ ${#args[@]} -eq 0 ]; then
  echo "Usage: pdf_grep.sh [-x] [-w] [-c] [-L] [-e PATTERN] [PATTERN] <pdf-file or folder> ..."
  exit 2
fi
# the patterns: the parts of the text between |; a \| is a | itself, kept aside as \001
# while the text is split
pattern=${pattern//\\|/$'\001'}
[[ $pattern == *'|' ]] && { echo "Error: a pattern is empty."; exit 2; }
IFS='|' read -r -a patterns <<< "$pattern"
patterns=("${patterns[@]//$'\001'/|}")
for part in "${patterns[@]}"; do
  [ -n "${part//[[:space:]]/}" ] || { echo "Error: a pattern is empty."; exit 2; }
done

check_packages 'pdftotext:poppler-utils:reads PDF files'
command -v pdftotext > /dev/null || { echo "pdftotext is missing: see above"; exit 2; }
if ! perl -MUnicode::Normalize -e 1 2> /dev/null; then
  echo "perl, with its module Unicode::Normalize, is missing: sudo apt install perl"; exit 2
fi

tmp_root=$(mktemp -d) || exit 2
trap 'rm -rf "$tmp_root"' EXIT

# The program that searches the text of one file, the same matches as pdf_grep.ps1 finds. It
# folds each character of a line on its own (letters with accents lose them, capitals become
# small, the final sigma becomes sigma, a ligature becomes its letters: NFKD), so that the
# match is found in the folded line and marked in the line as it is. Arguments: exact, word, the
# codes for color (grey, match, end), the file with the text, then the patterns. It prints the
# number of matches, then a line for each line that has some.
code="$tmp_root/grep.pl"
cat > "$code" << 'EOF'
use strict;
use warnings;
use Encode qw(decode);
use Unicode::Normalize qw(NFKD);

binmode(STDOUT, ':encoding(UTF-8)');
my ($exact, $word, $grey, $mark, $reset, $file, @raw) = map { decode('UTF-8', $_) } @ARGV;

my %cache;
sub fold_char {
  my $c = shift;
  return $c if $exact;
  return $cache{$c} //= do {
    my $f = NFKD($c);
    $f =~ s/\p{Mn}//g;
    $f = lc $f;
    $f =~ s/\x{3C2}/\x{3C3}/g;
    # an accent written on its own (΄ ´ ¨) is left as a space: it goes, as the other accents do
    $f = '' if $c ne ' ' && $f ne '' && $f !~ /[^ ]/;
    $f;
  };
}

# the line with its spaces of any kind squeezed, as one space
sub squeeze {
  my $s = shift;
  $s =~ s/[\t\r\p{Zs}]+/ /g;
  $s =~ s/^ //;
  $s =~ s/ $//;
  return $s;
}

# the folded line, the place in the original of each character of it, and which characters
# of the original disappeared (the accents)
sub fold {
  my $s = shift;
  my ($folded, @where, @gone) = ('');
  for my $i (0 .. length($s) - 1) {
    my $f = fold_char(substr($s, $i, 1));
    if ($f eq '') { $gone[$i] = 1; next }
    push @where, ($i) x length($f);
    $folded .= $f;
  }
  return ($folded, \@where, \@gone);
}

my @patterns = map { my ($f) = fold(squeeze($_)); $f } @raw;
if (grep { $_ eq '' } @patterns) { print STDERR "empty pattern\n"; exit 2 }

sub letter { return $_[0] ne '' && $_[0] =~ /^[\p{L}\p{N}\p{M}]/ }

open(my $in, '<:encoding(UTF-8)', $file) or exit 2;
local $/;
my $text = <$in>;
close($in);
my @pages = split /\f/, $text, -1;
pop @pages if @pages && $pages[-1] eq '';
my $width = length(scalar @pages);

my ($total, @out) = (0);
for my $n (1 .. @pages) {
  for my $line (split /\n/, $pages[$n - 1]) {
    my $s = squeeze($line);
    next if $s eq '';
    my ($folded, $where, $gone) = fold($s);
    my @found;
    for my $p (@patterns) {
      my $at = 0;
      while ((my $i = index($folded, $p, $at)) >= 0) {
        $at = $i + 1;
        my $start = $where->[$i];
        my $end = $where->[$i + length($p) - 1] + 1;
        $end++ while $end < length($s) && $gone->[$end];
        if ($word) {
          next if $start > 0 && letter(substr($s, $start - 1, 1));
          next if $end < length($s) && letter(substr($s, $end, 1));
          # a match inside a character that folds to several letters (the f of ﬁ) is no word
          next if $i > 0 && letter(substr($folded, $i - 1, 1));
          next if $i + length($p) < length($folded) && letter(substr($folded, $i + length($p), 1));
        }
        push @found, [$start, $end];
      }
    }
    next unless @found;
    # from the left, the longest first; one that overlaps the one before is left out
    my ($shown, $last, $matches) = ('', 0, 0);
    for my $m (sort { $a->[0] <=> $b->[0] or $b->[1] <=> $a->[1] } @found) {
      next if $m->[0] < $last;
      $shown .= substr($s, $last, $m->[0] - $last)
        . $mark . substr($s, $m->[0], $m->[1] - $m->[0]) . $reset;
      $last = $m->[1];
      $matches++;
    }
    next unless $matches;
    $shown .= substr($s, $last);
    $total += $matches;
    my $label = sprintf('Page %*d:', $width, $n);
    push @out, "  $grey$label$reset  $shown";
  }
}
print "$total\n";
print "$_\n" for @out;
EOF

# a pattern that folds to nothing (only accents) is empty too: say so once, before any file
perl "$code" "$exact" 0 '' '' '' /dev/null "${patterns[@]}" > /dev/null 2>&1 || {
  echo "Error: a pattern is empty."; exit 2; }

# the numbers of the colors: only on a terminal (helpers.sh leaves them empty otherwise)
mark="$bold$red"

failed_names=(); without=(); searched=0; with_matches=0; matches=0; printed=0
number_width=5

# a file that could not be read: its message, or its line in the counts
cannot() {  # file, message, reason
  failed_names+=("$1 ($3)")
  if [ "$count_only" -eq 1 ]; then
    printf '  %s%*s%s  %s\n' "$red" "$number_width" error "$reset" "$1"
  else
    [ $printed -eq 1 ] && echo
    banner "${bold}$1${reset}"
    echo "${red}$2${reset}"
    printed=1
  fi
}

# the files to search, in the order they are shown: those given, and for a folder the PDFs in it,
# sorted by name: the folder as it was given, then the path inside it. no_pdfs has the numbers of
# the folders that have none, which are in the list themselves
files=(); no_pdfs=()
list_files() {
  local arg dir file before
  for arg in "${args[@]}"; do
    if [ ! -d "$arg" ]; then files+=("$arg"); continue; fi
    dir=$arg
    [ "${#dir}" -gt 1 ] && dir=${dir%/}
    before=${#files[@]}
    while IFS= read -r -d '' file; do
      files+=("$file")
    done < <(find "$dir" \( -type f -o -type l \) -iname '*.pdf' -print0 | LC_ALL=C sort -z)
    if [ ${#files[@]} -eq "$before" ]; then no_pdfs[before]=1; files+=("$dir"); fi
  done
}

# searches the file with this number in files, in the background for in_order. What the program
# above prints goes into a file for show_file; when the file cannot be read, NUMBER.cannot has
# the reason and the message
search_file() {
  local file=${files[$1]} path=${files[$1]} out="$tmp_root/$1" reason='' message=''
  [ "${path:0:1}" = - ] && path=./$path
  if [ -n "${no_pdfs[$1]:-}" ]; then
    reason="no PDF files"; message="Error: '$file' has no PDF files."
  elif [ ! -f "$file" ]; then
    reason="not found"; message="Error: File '$file' not found."
  elif ! pdftotext -layout -enc UTF-8 "$path" "$out.txt" 2> /dev/null; then
    reason="not a PDF, or it has a password"; message="Error: '$file' cannot be read as a PDF."
  elif ! perl "$code" "$exact" "$word" "$grey" "$mark" "$reset" "$out.txt" "${patterns[@]}" > "$out"; then
    reason="could not be searched"; message="Error: the text of '$file' could not be searched."
  fi
  [ -n "$reason" ] && printf '%s\n' "$reason" "$message" > "$out.cannot"
  rm -f "$out.txt"
}

# shows what search_file found in the file with this number, and adds it to the totals
show_file() {
  local file=${files[$1]} out="$tmp_root/$1" said found
  if [ -f "$out.cannot" ]; then
    said=$(< "$out.cannot")
    cannot "$file" "${said#*$'\n'}" "${said%%$'\n'*}"
    return
  fi
  said=$(< "$out")
  found=${said%%$'\n'*}
  searched=$((searched + 1))
  if [ "$found" -eq 0 ]; then
    without+=("$file")
    [ "$count_only" -eq 1 ] && printf '  %*d  %s\n' "$number_width" 0 "$file"
    return
  fi
  with_matches=$((with_matches + 1)); matches=$((matches + found))
  if [ "$count_only" -eq 1 ]; then
    printf '  %s  %s\n' "$(number "$found" "$number_width" "$green")" "$file"
  else
    [ $printed -eq 1 ] && echo
    banner "${bold}$file${reset}"
    printf '%s\n' "${said#*$'\n'}"
    printed=1
  fi
}

if [ "$count_only" -eq 1 ]; then
  banner "${bold}Matches in each file${reset}"
  printed=1
fi
list_files
in_order search_file show_file "${!files[@]}"

if [ "$missing" -eq 1 ] && [ "$count_only" -eq 0 ]; then
  [ $printed -eq 1 ] && echo
  banner "${bold}Files without matches${reset}"
  [ ${#without[@]} -gt 0 ] && printf '  %s\n' "${without[@]}"
  [ ${#without[@]} -eq 0 ] && echo "  none"
  printed=1
fi

plural() { [ "$1" -eq 1 ] && echo "$1 $2" || echo "$1 ${2}es"; }
[ $printed -eq 1 ] && echo
banner "${bold}Summary${reset}"
printf '  %-17s%s\n' "Searched:" "$(count "$searched" file)"
printf '  %-17s%s\n' "With matches:" "$(count "$with_matches" file) ($(plural "$matches" match))"
printf '  %-17s%s\n' "Without matches:" "$(count "${#without[@]}" file)"
if [ ${#failed_names[@]} -gt 0 ]; then
  echo "  ${red}$(printf '%-17s%s' 'Could not read:' "$(printf '%s, ' "${failed_names[@]}" | sed 's/, $//')")${reset}"
  exit 2
fi
[ "$matches" -gt 0 ]
