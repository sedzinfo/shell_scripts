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
# not calculate has none: use --formulas then). Formats, colors and charts are not compared.
# Sheets are matched by name, not by place.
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
check_sides ".xlsx files"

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

# the pairs: their files, titles and reports
pair_up xlsx ".xlsx file"
if [ $report -eq 1 ]; then
  check_outputs
  # two folders: the reports that exist are listed and asked about once, before comparing
  [ "$folders" -eq 1 ] && ask_replace "Replace them where the workbooks differ?" \
    "Nothing was changed (--no-report compares without writing reports)"
fi
compare_pairs compare_pair differences
