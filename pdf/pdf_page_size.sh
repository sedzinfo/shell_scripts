#!/bin/bash
# Prints the page size of a PDF (of its first page, as pdfinfo gives it) in points, inches,
# millimeters and centimeters. Uses pdfinfo (poppler-utils); when it is missing, it offers to
# install it (sudo apt install poppler-utils).
#   pdf_page_size.sh file.pdf
# The exit code is 1 if the file is missing or pdfinfo cannot read it.

for arg in "$@"; do
  case "$arg" in
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    -?*)       echo "Unknown option: $arg (see --help)"; exit 1 ;;
  esac
done

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

# Check if filename is provided
if [ $# -eq 0 ]; then
  echo "Usage: pdf_page_size.sh <pdf-file>"
  exit 1
fi

FILE="$1"

# Check if the file exists
if [ ! -f "$FILE" ]; then
  echo "Error: File '$FILE' not found."
  exit 1
fi

check_packages 'pdfinfo:poppler-utils:reads PDF files'
command -v pdfinfo > /dev/null || exit 1

INFO=$(pdfinfo "$FILE" 2> /dev/null | grep "^Page size:")
if [ -z "$INFO" ]; then
  echo "Error: pdfinfo cannot read '$FILE' as a PDF."
  exit 1
fi
WIDTH_PT=$(echo "$INFO" | awk '{print $3}')
HEIGHT_PT=$(echo "$INFO" | awk '{print $5}')

# Convert from points (72 to the inch), rounded to 2 decimals; LC_ALL=C keeps the decimal point
# a point in every language
convert() { LC_ALL=C awk -v pt="$1" -v factor="$2" 'BEGIN { printf "%.2f", pt / 72 * factor }'; }
WIDTH_IN=$(convert "$WIDTH_PT" 1)
HEIGHT_IN=$(convert "$HEIGHT_PT" 1)

WIDTH_MM=$(convert "$WIDTH_PT" 25.4)
HEIGHT_MM=$(convert "$HEIGHT_PT" 25.4)

WIDTH_CM=$(convert "$WIDTH_PT" 2.54)
HEIGHT_CM=$(convert "$HEIGHT_PT" 2.54)

echo "Dimensions for '$FILE':"
echo "- Points:       ${WIDTH_PT} x ${HEIGHT_PT} pt"
echo "- Inches:       ${WIDTH_IN} x ${HEIGHT_IN} in"
echo "- Millimeters:  ${WIDTH_MM} x ${HEIGHT_MM} mm"
echo "- Centimeters:  ${WIDTH_CM} x ${HEIGHT_CM} cm"
