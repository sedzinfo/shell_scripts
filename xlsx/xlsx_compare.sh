#!/usr/bin/env bash
# Compares two Excel workbooks cell by cell, or the workbooks of two folders that have the same
# name, and says what is different: the sheets that are in one of them only; for each sheet the
# cells that changed, as Sheet!B7: old -> new in reading order (up to 20 for each kind of
# difference in each sheet, and how many more); and the cells that are filled in one of them
# only. All the differences go to a report, an .xlsx file with a row for each (sheet, cell,
# before, after, kind), up to the 1048575 rows of an Excel sheet.
#   xlsx_compare.sh before.xlsx after.xlsx            report: after_compare.xlsx, next to after.xlsx
#   xlsx_compare.sh before.xlsx after.xlsx diff.xlsx  into diff.xlsx (a folder gets NAME_compare.xlsx)
#   xlsx_compare.sh before after                      two folders: reports into after/compare/
#   xlsx_compare.sh before after out                  ... or into the folder out
#   xlsx_compare.sh --tolerance 1e-9 before.xlsx after.xlsx   numbers this close are the same
#   xlsx_compare.sh --formulas before.xlsx after.xlsx         compare formulas, not their values
#   xlsx_compare.sh --limit 50 before.xlsx after.xlsx         list 50 cells a sheet, not 20
#   xlsx_compare.sh --no-report before.xlsx after.xlsx        only say it, write no report
#   xlsx_compare.sh --yes before.xlsx after.xlsx              replaces a report without asking
# Cells are read as they are stored: a number is a number and a text is a text, so the text "1"
# is not the number 1. Numbers are compared exactly unless --tolerance is given (the most they
# may be apart). A date or a time is what its format shows. An empty cell, a cell with an empty
# text and a cell that is not there are the same. Text is compared exactly, with its spaces and
# capitals. A formula has the value that Excel saved with it (a file made by a program that did
# not calculate has none: use --formulas then). Formats and colors are not compared. Sheets are
# matched by name, not by place.
# The report of two files is next to the second one, as NAME_compare.xlsx (NAME is its name
# without .xlsx), or the output.xlsx given (a folder there gets NAME_compare.xlsx). Two folders
# are paired by file name (the .xlsx files of the folders, not of the folders inside them): the
# reports go to the folder "compare" in the second folder, or to the output folder given, and
# the files found on one side only are listed. A pair without differences gets no report (one
# of an earlier run stays, and the line says so). Reports that exist are replaced only after a
# y: for two folders it lists them and asks once, before it compares anything; for two files it
# asks after comparing, and only when they differ. Without a terminal nothing is replaced unless
# --yes is given, and two folders with a report that exists are then not compared. Two folders
# end with a Summary and a table of the pairs; two files do not. Needs R with its openxlsx2
# package: it offers to install it.
# The exit code is 1 for a file that could not be read, a report that could not be made or that
# exists without --yes and without a terminal, and a wrong option or argument; differences
# are not an error.

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

yes=0; formulas=values; report=1; tolerance=0; limit=20; paths=()
while [ $# -gt 0 ]; do
  case "$1" in
    --yes)          yes=1 ;;
    --formulas)     formulas=formulas ;;
    --no-report)    report=0 ;;
    --tolerance)
      [ $# -ge 2 ] || { echo "--tolerance needs a number, such as --tolerance 1e-9"; exit 1; }
      tolerance=$2; shift ;;
    --tolerance=*)  tolerance=${1#--tolerance=} ;;
    --limit)
      [ $# -ge 2 ] || { echo "--limit needs a number, such as --limit 50"; exit 1; }
      limit=$2; shift ;;
    --limit=*)      limit=${1#--limit=} ;;
    -h|--help)      sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    -?*)            echo "Unknown option: $1 (see --help)"; exit 1 ;;
    *)              paths+=("$1") ;;
  esac
  shift
done

if [ ${#paths[@]} -lt 2 ] || [ ${#paths[@]} -gt 3 ]; then
  echo "Usage: xlsx_compare.sh [--tolerance N] [--formulas] [--limit N] [--no-report] [--yes] before after [output]"
  exit 1
fi
if [[ ! "$tolerance" =~ ^([0-9]+\.?[0-9]*|\.[0-9]+)([eE][-+]?[0-9]+)?$ ]]; then
  echo "The tolerance must be a number that is not negative: $tolerance"; exit 1
fi
if [[ ! "$limit" =~ ^[0-9]{1,9}$ ]]; then
  echo "The limit must be a whole number: $limit"; exit 1
fi
before_arg=${paths[0]}; after_arg=${paths[1]}; output_arg=${paths[2]:-}
for arg in "$before_arg" "$after_arg"; do
  if [ ! -e "$arg" ]; then echo "Error: '$arg' not found."; exit 1; fi
done
if [ -d "$before_arg" ] && [ -d "$after_arg" ]; then
  folders=1
elif [ -f "$before_arg" ] && [ -f "$after_arg" ]; then
  folders=0
else
  echo "Error: give two .xlsx files or two folders."; exit 1
fi

# R runs the comparison, with the code in lib/xlsx_compare.R, the same as for the .ps1
r_code="$(dirname "${BASH_SOURCE[0]}")/../lib/xlsx_compare.R"
[ -f "$r_code" ] || { echo "lib/xlsx_compare.R is not there: the script needs all of its folder"; exit 1; }
check_packages 'Rscript:r-base-core:runs R'
command -v Rscript > /dev/null || { echo "Rscript is missing: see above"; exit 1; }
if ! Rscript -e 'quit(status = !requireNamespace("openxlsx2", quietly = TRUE))' 2> /dev/null; then
  echo "Missing:"
  printf '  %-14s %-26s %s\n' openxlsx2 '(reads Excel files)' 'R package'
  if [ $yes -eq 1 ] || { [ -t 0 ] && yes_no "Install it into your R library?"; }; then
    Rscript -e 'lib <- Sys.getenv("R_LIBS_USER"); dir.create(lib, recursive = TRUE, showWarnings = FALSE); install.packages("openxlsx2", lib = lib, repos = "https://cloud.r-project.org")'
  fi
  Rscript -e 'quit(status = !requireNamespace("openxlsx2", quietly = TRUE))' 2> /dev/null ||
    { echo "The R package openxlsx2 is missing; in R: install.packages(\"openxlsx2\")"; exit 1; }
fi

tmp_root=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp_root"' EXIT

# compares two workbooks and writes the report. It runs in a folder of its own (a subshell, so
# it leaves no trace in the script), and puts what happened in $result: 0 for the same, 10
# for differences and whether a report was made. Returns 1 when it failed
result="$tmp_root/result"
compare_pair() (  # before, after, output
  before=$1; after=$2; output=$3
  echo "0 0" > "$result"
  work=$(mktemp -d "$tmp_root/pair.XXXXXX") || exit 1
  # the files are copied under names of ASCII letters: R reads them whatever their names are
  cp -- "$before" "$work/before.xlsx" && cp -- "$after" "$work/after.xlsx" || {
    echo "${red}Error: cannot copy the files to $work${reset}"; exit 1; }
  cd "$work" || exit 1
  report_file=-
  [ $report -eq 1 ] && report_file=report.xlsx
  Rscript "$r_code" before.xlsx after.xlsx "$report_file" text.txt "$tolerance" "$limit" "$formulas" 2> error.log
  status=$?
  if [ $status -ne 0 ] && [ $status -ne 10 ]; then
    [ -s text.txt ] && echo "${red}$(cat text.txt)${reset}"
    [ -s error.log ] && sed 's/^/  /' error.log
    [ -s text.txt ] || echo "${red}Error: R failed on '$before' and '$after'.${reset}"
    exit 1
  fi
  cat text.txt
  cd - > /dev/null || exit 1
  if [ $status -eq 0 ]; then
    # the report of an earlier run is not touched, so the line says that it is old
    old=''; [ $report -eq 1 ] && [ -e "$output" ] && old="; the old report stays: $output"
    printf '  %-16snone (no differences)%s\n' 'Output:' "$old"; exit 0
  fi
  if [ $report -eq 0 ]; then echo "10 0" > "$result"; exit 0; fi
  # a report that exists is replaced only when asked, or with --yes; for two folders that was
  # asked before comparing
  if [ -e "$output" ] && [ $yes -eq 0 ]; then
    printf '  %-16s%s\n' 'Already there:' "$output"
    if [ ! -t 0 ]; then
      echo "${red}Not a terminal, so nothing can be asked: add --yes to replace it${reset}"; exit 1
    fi
    yes_no "Replace it?" || { echo "Nothing was changed"; echo "10 0" > "$result"; exit 0; }
  fi
  mkdir -p -- "$(dirname -- "$output")" && mv -f -- "$work/report.xlsx" "$output" 2> /dev/null || {
    echo "${red}Error: cannot write '$output'.${reset}"; exit 1; }
  echo "10 1" > "$result"
  printf '  %-16s%s\n' 'Output:' "$output"
)

# the report of a pair, from the name of the second file: NAME_compare.xlsx
output_name() { local name; name=$(basename -- "$1"); printf '%s_compare.xlsx' "${name%.[Xx][Ll][Ss][Xx]}"; }

# a folder without the slashes at its end (but / stays), and a name inside a folder
no_slash() { local path=$1; while [ ${#path} -gt 1 ] && [ "${path%/}" != "$path" ]; do path=${path%/}; done; printf '%s' "$path"; }
join_name() { if [ "$1" = / ]; then printf '/%s' "$2"; else printf '%s/%s' "$1" "$2"; fi; }

# what is compared: the files of each pair, how they are called, and the report of each
befores=(); afters=(); outputs=(); titles=(); only_before=(); only_after=()
if [ $folders -eq 1 ]; then
  list() { find "$1" -maxdepth 1 -type f -iname '*.xlsx' ! -name '~$*' -printf '%f\n' | LC_ALL=C sort; }
  names_before=$(list "$before_arg"); names_after=$(list "$after_arg")
  outdir=$(no_slash "${output_arg:-"$(no_slash "$after_arg")/compare"}")
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    if grep -qxF -- "$name" <<< "$names_after"; then
      befores+=("$before_arg/$name"); afters+=("$after_arg/$name")
      outputs+=("$(join_name "$outdir" "$(output_name "$name")")"); titles+=("$name")
    else
      only_before+=("$name")
    fi
  done <<< "$names_before"
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    grep -qxF -- "$name" <<< "$names_before" || only_after+=("$name")
  done <<< "$names_after"
  if [ ${#befores[@]} -eq 0 ]; then
    echo "No .xlsx file has the same name in both folders."
    [ ${#only_before[@]} -gt 0 ] && echo "Only in $before_arg: ${only_before[*]}"
    [ ${#only_after[@]} -gt 0 ] && echo "Only in $after_arg: ${only_after[*]}"
    exit 1
  fi
else
  befores=("$before_arg"); afters=("$after_arg")
  if [ -z "$output_arg" ]; then
    after_dir=$(dirname -- "$after_arg")
    if [ "$after_dir" = . ]; then
      outputs=("$(output_name "$after_arg")")
    elif [ "$after_dir" = / ]; then
      outputs=("/$(output_name "$after_arg")")
    else
      outputs=("$after_dir/$(output_name "$after_arg")")
    fi
  elif [ -d "$output_arg" ] || [[ "$output_arg" == */ ]]; then
    outputs=("$(join_name "$(no_slash "$output_arg")" "$(output_name "$after_arg")")")
  else
    outputs=("$output_arg")
  fi
  if [ "$(basename -- "$before_arg")" = "$(basename -- "$after_arg")" ]; then
    titles=("$(basename -- "$after_arg")")
  else
    titles=("$(basename -- "$before_arg") -> $(basename -- "$after_arg")")
  fi
fi

if [ $report -eq 1 ]; then
  # a report is never one of the files that are compared
  for i in "${!outputs[@]}"; do
    if [ "${outputs[i]}" -ef "${befores[i]}" ] || [ "${outputs[i]}" -ef "${afters[i]}" ]; then
      echo "Error: the output '${outputs[i]}' is one of the files that are compared."; exit 1
    fi
  done

  # the folder of the reports can be made
  if [ $folders -eq 1 ] && [ -e "$outdir" ] && [ ! -d "$outdir" ]; then
    echo "Error: cannot write to '$outdir': it is not a folder."; exit 1
  fi

  # two folders: the reports that exist are listed and asked about once, before comparing
  if [ $folders -eq 1 ] && [ $yes -eq 0 ]; then
    exists=()
    for out in "${outputs[@]}"; do [ -e "$out" ] && exists+=("$out"); done
    if [ ${#exists[@]} -gt 0 ]; then
      echo "Already there:"
      printf '  %s\n' "${exists[@]}"
      if [ ! -t 0 ]; then
        echo "${red}Not a terminal, so nothing can be asked: add --yes to replace them${reset}"; exit 1
      fi
      yes_no "Replace them where the workbooks differ?" ||
        { echo "Nothing was changed (--no-report compares without writing reports)"; exit 0; }
      yes=1
    fi
  fi
fi

made=0; failed=0; nothing=0
with_differences=(); without_differences=(); failed_names=()
for i in "${!befores[@]}"; do
  if [ $folders -eq 1 ]; then
    [ "$i" -gt 0 ] && echo
    banner "${bold}${titles[i]}${reset}"
  fi
  if compare_pair "${befores[i]}" "${afters[i]}" "${outputs[i]}"; then
    read -r changed was_made < "$result"
    [ "$was_made" -eq 1 ] && made=$((made + 1)) || nothing=$((nothing + 1))
    if [ "$changed" -gt 0 ]; then with_differences+=("${titles[i]}"); else without_differences+=("${titles[i]}"); fi
  else
    failed=$((failed + 1)); failed_names+=("${titles[i]}")
  fi
done

if [ $folders -eq 0 ]; then
  [ $failed -eq 0 ]; exit
fi
echo
banner "${bold}Summary${reset}"
list_line() {  # title, names
  local title=$1; shift
  [ $# -gt 0 ] && printf '  %-22s%s\n' "$title:" "$(printf '%s, ' "$@" | sed 's/, $//')"
  return 0
}
list_line "With differences" "${with_differences[@]}"
list_line "Without differences" "${without_differences[@]}"
list_line "Only in before" "${only_before[@]}"
list_line "Only in after" "${only_after[@]}"
[ ${#failed_names[@]} -gt 0 ] && echo "  ${red}$(printf '%-22s%s' 'Failed:' "$(printf '%s, ' "${failed_names[@]}" | sed 's/, $//')")${reset}"
echo
totals pairs "$made" "$failed" "$nothing"
[ $failed -eq 0 ]
