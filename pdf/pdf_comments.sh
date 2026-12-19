#!/bin/bash
# Lists the comments (annotations) in PDF files as readable text, such as the sticky notes a
# client adds when reviewing a report. For each comment it shows the page, the kind (note, text
# box, highlight, underline, strike-out, drawing, stamp, ... and any other kind by its PDF name),
# the author, the date and the text. For a highlight, underline or strike-out it also shows the
# words that it marks on the page. A reply is indented under the comment it answers. They come
# in the order of reading: by page, then from top to bottom. Popups (they only display another
# comment) and links are not comments, so they are not listed. The date is the one written in
# the file, with no change for the time zone. Several files get a banner each. With --tsv it
# prints one line for each comment instead, separated by tabs (file, page, kind, author, date,
# marked text, text, reply), with the titles on the first line, to open in a spreadsheet.
# Uses mutool (MuPDF); when it is missing, it offers to install it (sudo apt install
# mupdf-tools).
#   pdf_comments.sh report.pdf               the comments of one file
#   pdf_comments.sh a.pdf b.pdf              several files, a banner for each
#   pdf_comments.sh --tsv *.pdf > notes.tsv  one line for each comment, to open in a spreadsheet
# The exit code is 1 if a file is missing, is not a PDF or cannot be read.

tsv=0; files=()
for arg in "$@"; do
  case "$arg" in
    -h|--help) sed -n '2,/^$/{s/^# \{0,1\}//;p}' "$0"; exit 0 ;;
    --tsv)     tsv=1 ;;
    -?*)       echo "Unknown option: $arg (see --help)"; exit 1 ;;
    *)         files+=("$arg") ;;
  esac
done

# the functions that several scripts share
# shellcheck source-path=SCRIPTDIR
. "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh" || exit 1

if [ ${#files[@]} -eq 0 ]; then
  echo "Usage: pdf_comments.sh [--tsv] <pdf-file> [more.pdf ...]"
  exit 1
fi

check_packages 'mutool:mupdf-tools:reads PDF files'
command -v mutool > /dev/null || exit 1

# The program that mutool runs, the same in pdf_comments.sh and pdf_comments.ps1, so that both
# print the same on Linux and Windows. It reads the annotations with the MuPDF library.
code=$(mktemp)
trap 'rm -f "$code"' EXIT
cat > "$code" << 'JS'
// The reader of the comments, the same in pdf_comments.sh and pdf_comments.ps1. Arguments: the
// file, its name as the user gave it, and the form: text, tsv or tsv-header (tsv with the titles)
var file = scriptArgs[0];
var name = scriptArgs[1];
var form = scriptArgs[2];

// annotations that are not comments: a popup only displays another one, a link is no comment,
// and a widget is a field of a form
var skipped = { Popup: 1, Link: 1, Widget: 1 };
var kinds = {
  Text: "note", FreeText: "text box", Highlight: "highlight", Underline: "underline",
  StrikeOut: "strike-out", Squiggly: "squiggly underline", Ink: "drawing", Stamp: "stamp",
  Line: "line", Square: "square", Circle: "circle", Polygon: "polygon", PolyLine: "polyline",
  Caret: "insertion mark", FileAttachment: "file attachment", Sound: "sound", Redact: "redaction"
};
var marking = { Highlight: 1, Underline: 1, StrikeOut: 1, Squiggly: 1 };

function fail(message) {
  print("Error: " + message);
  quit(1);
}

// a value of an annotation's dictionary, as a string; empty when there is none
function field(dict, key) {
  var value = dict.get(key);
  if (value === null || value === undefined || value.isNull()) return "";
  if (value.isName()) return value.asName();
  if (value.isString()) return value.asString();
  return "";
}

// a PDF date, D:20261210143000+02'00', as 2026-12-10 14:30: the time as written in the file,
// with no change for the zone, so that it reads the same everywhere. What does not look like
// a date is shown as it is
function readable(raw) {
  var m = /^(?:D:)?(\d{4})(\d\d)?(\d\d)?(\d\d)?(\d\d)?/.exec(raw);
  if (!m) return raw;
  var text = m[1] + "-" + (m[2] || "01") + "-" + (m[3] || "01");
  if (m[4]) text += " " + m[4] + ":" + (m[5] || "00");
  return text;
}

// the text of the page inside the quads (the words under the marking): the letters whose
// centre is in one of them, in reading order
function textUnder(page, quads) {
  var boxes = quads.map(function (q) {
    return [Math.min(q[0], q[2], q[4], q[6]), Math.min(q[1], q[3], q[5], q[7]),
            Math.max(q[0], q[2], q[4], q[6]), Math.max(q[1], q[3], q[5], q[7])];
  });
  var parts = boxes.map(function () { return ""; });
  page.toStructuredText().walk({
    endLine: function () { parts = parts.map(function (part) { return part + " "; }); },
    onChar: function (c, origin, font, size, quad) {
      var x = (quad[0] + quad[2] + quad[4] + quad[6]) / 4;
      var y = (quad[1] + quad[3] + quad[5] + quad[7]) / 4;
      for (var i = 0; i < boxes.length; i++) {
        if (x >= boxes[i][0] && x <= boxes[i][2] && y >= boxes[i][1] && y <= boxes[i][3]) {
          parts[i] += c;
          return;
        }
      }
    }
  });
  return parts.join(" ").replace(/\s+/g, " ").trim();
}

var doc;
try {
  doc = Document.openDocument(file);
} catch (e) {
  fail("'" + name + "' cannot be read as a PDF.");
}
if (!doc.isPDF()) fail("'" + name + "' is not a PDF.");
if (doc.needsPassword()) fail("'" + name + "' is protected by a password.");

// every comment of the file: its page, kind, author, date, text and the text it marks
var all = [];
var byObject = {};
for (var p = 0; p < doc.countPages(); p++) {
  var page = doc.loadPage(p);
  page.getAnnotations().forEach(function (annot) {
    var dict = annot.getObject();
    var subtype = field(dict, "Subtype");
    if (skipped[subtype]) return;
    // where it is: a marking has quads and no rectangle
    var quads = annot.hasQuadPoints() ? annot.getQuadPoints() : [];
    var rect = [0, 0];
    if (quads.length) {
      rect = [1e9, 1e9];
      quads.forEach(function (q) {
        rect = [Math.min(rect[0], q[0], q[2], q[4], q[6]), Math.min(rect[1], q[1], q[3], q[5], q[7])];
      });
    } else {
      try { rect = annot.getRect(); } catch (e) { rect = [0, 0]; }
    }
    var item = {
      page: p + 1, top: rect[1], left: rect[0],
      kind: kinds[subtype] || subtype || "unknown",
      author: annot.getAuthor() || "",
      date: readable(field(dict, "M") || field(dict, "CreationDate")),
      text: (annot.getContents() || "").replace(/\r\n?/g, "\n").trim(),
      marked: "", replies: [], reply: false
    };
    // the state a reviewer gave (Accepted, Rejected ...) is a reply with no text
    if (!item.text && field(dict, "State")) item.text = "(state: " + field(dict, "State") + ")";
    if (marking[subtype] && quads.length) {
      try { item.marked = textUnder(page, quads); } catch (e) { item.marked = ""; }
    }
    var parent = dict.get("IRT");
    item.parent = parent && !parent.isNull() ? parent.asIndirect() : 0;
    item.number = dict.isIndirect() ? dict.asIndirect() : 0;
    if (item.number) byObject[item.number] = item;
    all.push(item);
  });
}

// the order of reading: page, then top to bottom, then left to right; replies by date
function before(a, b) {
  return a.page - b.page || a.top - b.top || a.left - b.left;
}
var roots = [];
all.forEach(function (item) {
  var parent = item.parent ? byObject[item.parent] : null;
  if (parent && parent !== item) {
    item.reply = true;
    parent.replies.push(item);
  } else {
    roots.push(item);
  }
});
roots.sort(before);
function byDate(a, b) { return a.date < b.date ? -1 : a.date > b.date ? 1 : before(a, b); }

// the lines of one comment, indented by the depth of its replies
var lines = [];
var tsv = [];
function show(item, depth) {
  var pad = new Array(depth * 4 + 1).join(" ");
  var who = item.author || "unknown author";
  var when = item.date || "no date";
  if (depth === 0) {
    lines.push("Page " + item.page + ", " + item.kind + ", " + who + ", " + when);
  } else {
    lines.push(pad + "Reply by " + who + ", " + when);
  }
  if (item.marked) lines.push(pad + "  Marked text: " + item.marked);
  var body = item.text || "(no text)";
  body.split("\n").forEach(function (line) { lines.push(pad + "  " + line); });
  // a tab or a line break in a value would begin another column or line
  tsv.push([item.page, item.kind, item.author, item.date, item.marked, item.text, item.reply ? "yes" : ""]
    .map(function (value) { return String(value).replace(/[\t\n]/g, " "); }).join("\t"));
  item.replies.sort(byDate);
  item.replies.forEach(function (reply) { lines.push(""); show(reply, depth + 1); });
}

if (form === "tsv" || form === "tsv-header") {
  if (form === "tsv-header") print(["file", "page", "kind", "author", "date", "marked_text", "text", "reply"].join("\t"));
  roots.forEach(function (item) { show(item, 0); });
  tsv.forEach(function (row) { print(name.replace(/[\t\n]/g, " ") + "\t" + row); });
  quit(0);
}

if (all.length === 0) {
  print("No comments in '" + name + "'.");
  quit(0);
}
var replies = all.filter(function (item) { return item.reply; }).length;
print(all.length + (all.length === 1 ? " comment" : " comments") + " in '" + name + "'" +
  (replies ? ", " + replies + (replies === 1 ? " of them a reply" : " of them replies") : "") + ":");
roots.forEach(function (item) { print(""); lines = []; show(item, 0); print(lines.join("\n")); });
JS

failed=0; first=1
for file in "${files[@]}"; do
  # with several files each one starts with its banner, also one that is missing, so that
  # its message is not taken for one about the file before it
  if [ "$tsv" -eq 0 ] && [ ${#files[@]} -gt 1 ]; then echo; banner "${bold}$file${reset}"; fi
  if [ ! -f "$file" ]; then
    if [ "$tsv" -eq 1 ]; then echo "Error: File '$file' not found." >&2; else echo "Error: File '$file' not found."; fi
    failed=1
    continue
  fi
  if [ "$tsv" -eq 1 ]; then
    form=tsv
    if [ "$first" -eq 1 ]; then form='tsv-header'; fi
  else
    form=text
  fi
  if output=$(mutool run "$code" "$file" "$file" "$form" 2> /dev/null); then
    first=0
    [ -n "$output" ] && echo "$output"
  else
    # in the table of --tsv an error would be a wrong line
    if [ "$tsv" -eq 1 ]; then echo "$output" >&2; else echo "$output"; fi
    failed=1
  fi
done
exit $failed
