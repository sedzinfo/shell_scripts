# The comparison of two Excel workbooks, for xlsx_compare.sh and xlsx_compare.ps1, which both
# run this file with Rscript (it is not run by itself on the PATH, like the rest of lib/).
# Arguments, in this order:
#   1  the first workbook (before)
#   2  the second workbook (after)
#   3  the report to write (an .xlsx file), or - for none
#   4  the file the text for the terminal is written to (UTF-8)
#   5  the tolerance for numbers (0 for exact)
#   6  how many cells are listed for each sheet and kind of difference
#   7  values or formulas: what is compared
# The exit code is 0 when the workbooks have no difference, 10 when they have (the report is
# written then) and 1 when one of them could not be read.
#
# How cells are read: as they are stored. Numbers are numbers, text is text ("1" as text is not
# the number 1), and an error such as #N/A is text. A date or a time is what its format shows
# (it is stored as a number). An empty cell, a cell with an empty text and a cell that is not
# there are the same: empty. Text is compared exactly, with its spaces and capitals. A formula
# has the value Excel saved with it; a file made by a program that did not calculate has none
# (compare the formulas then). Formats, colors and charts are not compared.

################################################################################
# CELLS
################################################################################

#' The cells of a sheet that are not empty, in reading order (by row, then by column).
#' Returns a data frame with the row, the column, the value as text and its type: number,
#' text, logical or date. With formulas = TRUE, a cell with a formula has its formula (with
#' a = in front) as its value, and the type formula.
get_sheet_cells <- function(wb, sheet, formulas = FALSE) {
  read <- function(show_formula) {
    openxlsx2::wb_to_df(
      file = wb, sheet = sheet, col_names = FALSE, convert = FALSE, show_formula = show_formula,
      keep_attributes = TRUE, na = list(strings = NULL), skip_empty_rows = FALSE,
      skip_empty_cols = FALSE, detect_dates = TRUE
    )
  }
  empty <- data.frame(row = integer(0), col = integer(0), value = character(0), type = character(0))
  shown <- suppressMessages(read(show_formula = FALSE))
  if (is.null(shown) || length(shown) == 0) {
    return(empty)
  }
  values <- as.matrix(shown)
  types <- as.matrix(attr(shown, "tt"))
  is_formula <- matrix(FALSE, nrow = nrow(values), ncol = ncol(values))
  if (formulas) {
    written <- as.matrix(read(show_formula = TRUE))
    is_formula <- !is.na(written) & (is.na(values) | written != values)
    values[is_formula] <- paste0("=", written[is_formula])
  }
  cells <- which(!is.na(values) & values != "", arr.ind = TRUE)
  if (nrow(cells) == 0) {
    return(empty)
  }
  type <- c("text", "number", "date", "date", "logical")[types[cells] + 1]
  type[is.na(type)] <- "text"
  type[is_formula[cells]] <- "formula"
  result <- data.frame(
    row = as.integer(rownames(values))[cells[, 1]],
    col = openxlsx2::col2int(colnames(values))[cells[, 2]],
    value = unname(values[cells]),
    type = type,
    stringsAsFactors = FALSE
  )
  result <- result[order(result$row, result$col), , drop = FALSE]
  rownames(result) <- NULL
  return(result)
}

################################################################################
# DIFFERENCES
################################################################################

#' The cells that differ between two sheets (from get_sheet_cells), in reading order. The
#' kind is changed (both have a value, and they differ), only_before or only_after (the other
#' has no value). Numbers differ when they are more than tolerance apart.
compute_sheet_differences <- function(before, after, tolerance = 0) {
  key_before <- before$row * 20000 + before$col
  key_after <- after$row * 20000 + after$col
  keys <- sort(unique(c(key_before, key_after)))
  i <- match(keys, key_before)
  j <- match(keys, key_after)
  both <- !is.na(i) & !is.na(j)
  same <- rep(FALSE, length(keys))
  type_before <- before$type[i[both]]
  type_after <- after$type[j[both]]
  value_before <- before$value[i[both]]
  value_after <- after$value[j[both]]
  equal <- type_before == type_after & value_before == value_after
  numbers <- type_before == "number" & type_after == "number"
  equal[numbers] <- abs(as.numeric(value_before[numbers]) - as.numeric(value_after[numbers])) <= tolerance
  same[both] <- equal
  kind <- ifelse(both, "changed", ifelse(is.na(i), "only_after", "only_before"))
  keep <- !same
  result <- data.frame(
    row = as.integer(keys[keep] %/% 20000),
    col = as.integer(keys[keep] %% 20000),
    kind = kind[keep],
    old = ifelse(is.na(i[keep]), "", before$value[i[keep]]),
    new = ifelse(is.na(j[keep]), "", after$value[j[keep]]),
    old_type = ifelse(is.na(i[keep]), "", before$type[i[keep]]),
    new_type = ifelse(is.na(j[keep]), "", after$type[j[keep]]),
    stringsAsFactors = FALSE
  )
  return(result)
}

#' The differences of all the sheets of two workbooks: the names of the sheets that are in
#' one only, how many sheets were compared, and a data frame of the differing cells, with the
#' sheet. Sheets are matched by name.
compute_differences <- function(file_before, file_after, tolerance = 0, formulas = FALSE) {
  load_workbook <- function(file, name) {
    tryCatch(
      openxlsx2::wb_load(file = file),
      error = function(e) stop(paste0("the file ", name, " cannot be read as an Excel workbook"), call. = FALSE)
    )
  }
  wb_before <- load_workbook(file = file_before, name = "before")
  wb_after <- load_workbook(file = file_after, name = "after")
  names_before <- wb_before$get_sheet_names(escape = FALSE)
  names_after <- wb_after$get_sheet_names(escape = FALSE)
  common <- names_before[names_before %in% names_after]
  cells <- list()
  # a sheet that is a chart in both workbooks has no cells: it would count as not changed
  charts <- intersect(names_before[wb_before$is_chartsheet], names_after[wb_after$is_chartsheet])
  not_read <- intersect(common, charts)
  for (sheet in setdiff(common, charts)) {
    both <- tryCatch(
      list(
        before = get_sheet_cells(wb = wb_before, sheet = sheet, formulas = formulas),
        after = get_sheet_cells(wb = wb_after, sheet = sheet, formulas = formulas)
      ),
      error = function(e) NULL
    )
    if (is.null(both)) {
      not_read <- c(not_read, sheet)
      next
    }
    found <- compute_sheet_differences(before = both$before, after = both$after, tolerance = tolerance)
    if (nrow(found) > 0) {
      found$sheet <- sheet
      cells[[sheet]] <- found
    }
  }
  differences <- do.call(rbind, unname(cells))
  if (is.null(differences)) {
    differences <- data.frame(
      row = integer(0), col = integer(0), kind = character(0), old = character(0),
      new = character(0), old_type = character(0), new_type = character(0), sheet = character(0)
    )
  }
  result <- list(
    names_before = names_before,
    names_after = names_after,
    only_before = setdiff(names_before, names_after),
    only_after = setdiff(names_after, names_before),
    compared = setdiff(common, not_read),
    not_read = not_read,
    differences = differences
  )
  return(result)
}

################################################################################
# TEXT
################################################################################

#' A number with its word, in the plural unless the number is 1.
count_word <- function(n, word) {
  return(paste(n, if (n == 1) word else paste0(word, "s")))
}

#' A sheet name as Excel writes it in an address: in quotes when it has more than letters,
#' digits, _ and .
quote_sheet <- function(sheet) {
  if (grepl("^[[:alnum:]_.]+$", sheet)) {
    return(sheet)
  }
  return(paste0("'", gsub("'", "''", sheet), "'"))
}

#' The address of a cell, such as B7.
get_address <- function(row, col) {
  return(paste0(openxlsx2::int2col(col), row))
}

#' A value for the terminal: on one line, and at most 50 characters. An empty value is
#' (empty), and a text that looks like a number is in quotes, to tell it from a number.
format_value <- function(value, type) {
  quoted <- type == "text" & grepl("^[-+]?[0-9.,]+([eE][-+]?[0-9]+)?$", value)
  value[quoted] <- paste0('"', value[quoted], '"')
  value <- gsub("\r?\n|\r", "\\\\n", value)
  value <- ifelse(nchar(value) > 50, paste0(substr(value, 1, 47), "..."), value)
  value[value == ""] <- "(empty)"
  return(value)
}

#' The lines that say what is different, for the terminal.
format_differences <- function(result, limit) {
  differences <- result$differences
  lines <- character(0)
  add <- function(title, text) {
    lines <<- c(lines, sprintf("  %-16s%s", title, text))
  }
  add("Sheets:", sprintf("%d before, %d after", length(result$names_before), length(result$names_after)))
  if (length(result$only_before) > 0) {
    add("Only in before:", paste(result$only_before, collapse = ", "))
  }
  if (length(result$only_after) > 0) {
    add("Only in after:", paste(result$only_after, collapse = ", "))
  }
  if (length(result$not_read) > 0) {
    add("Not compared:", paste0(paste(result$not_read, collapse = ", "), " (cannot be read as a worksheet)"))
  }
  sheets <- unique(differences$sheet)
  if (length(sheets) == 0) {
    add("Compared:", paste0(count_word(length(result$compared), "sheet"), ", none changed"))
  } else {
    add("Compared:", paste0(count_word(length(result$compared), "sheet"), ", ", length(sheets), " changed"))
    totals <- table(factor(differences$kind, levels = c("changed", "only_before", "only_after")))
    add("Cells:", sprintf(
      "%d changed, %d filled only in before, %d filled only in after",
      totals[["changed"]], totals[["only_before"]], totals[["only_after"]]
    ))
  }
  titles <- c(
    changed = "Changed:", only_before = "Filled only in before:", only_after = "Filled only in after:"
  )
  for (sheet in sheets) {
    found <- differences[differences$sheet == sheet, , drop = FALSE]
    lines <- c(lines, "", paste0("  ", sheet))
    for (kind in names(titles)) {
      of_kind <- found[found$kind == kind, , drop = FALSE]
      if (nrow(of_kind) == 0) {
        next
      }
      lines <- c(lines, sprintf("    %s %s", titles[[kind]], count_word(nrow(of_kind), "cell")))
      shown <- utils::head(of_kind, limit)
      lines <- c(lines, sprintf(
        "      %s!%s: %s -> %s", quote_sheet(sheet), get_address(shown$row, shown$col),
        format_value(shown$old, shown$old_type), format_value(shown$new, shown$new_type)
      ))
      if (nrow(of_kind) > nrow(shown)) {
        lines <- c(lines, sprintf("      ... and %d more", nrow(of_kind) - nrow(shown)))
      }
    }
  }
  return(lines)
}

################################################################################
# REPORT
################################################################################

#' Writes all the differences to an .xlsx file: a row for each, with the sheet, the cell, the
#' value before, the value after, the kind and the types (number, text, logical, date or
#' formula) of both values. A sheet that is in one workbook only is a row
#' without a cell. Values are written as text, so that 1 and "1" can be told apart and
#' nothing is rounded.
report_differences <- function(result, file) {
  differences <- result$differences
  kinds <- c(
    changed = "changed", only_before = "filled only in before", only_after = "filled only in after"
  )
  cells <- data.frame(
    Sheet = differences$sheet,
    Cell = get_address(differences$row, differences$col),
    Before = differences$old,
    After = differences$new,
    Kind = unname(kinds[differences$kind]),
    BeforeType = differences$old_type,
    AfterType = differences$new_type,
    stringsAsFactors = FALSE
  )
  n_sheets <- length(result$only_before) + length(result$only_after)
  sheets <- data.frame(
    Sheet = c(result$only_before, result$only_after),
    Cell = character(n_sheets),
    Before = character(n_sheets),
    After = character(n_sheets),
    Kind = c(
      rep("sheet only in before", length(result$only_before)),
      rep("sheet only in after", length(result$only_after))
    ),
    BeforeType = character(n_sheets),
    AfterType = character(n_sheets),
    stringsAsFactors = FALSE
  )
  table <- rbind(sheets, cells)
  names(table)[6:7] <- c("Before type", "After type")
  # a sheet of Excel has 1048576 rows, the first one for the titles
  table <- utils::head(table, 1048575)
  wb <- openxlsx2::wb_workbook()
  wb$add_worksheet(sheet = "Differences")
  wb$add_data(sheet = "Differences", x = table, na.strings = "")
  wb$add_font(sheet = "Differences", dims = "A1:G1", bold = TRUE)
  wb$set_col_widths(sheet = "Differences", cols = 1:7, widths = c(24, 8, 40, 40, 24, 12, 12))
  wb$freeze_pane(sheet = "Differences", first_row = TRUE)
  wb$add_filter(sheet = "Differences", rows = 1, cols = 1:7)
  wb$save(file = file)
  return(invisible(file))
}

################################################################################
# MAIN
################################################################################

#' Runs the comparison for the arguments of the script (see the top of this file).
run_compare <- function(args) {
  file_before <- args[1]
  file_after <- args[2]
  report <- args[3]
  text_file <- args[4]
  tolerance <- as.numeric(args[5])
  limit <- as.numeric(args[6])
  formulas <- identical(args[7], "formulas")
  write_text <- function(lines) {
    writeLines(enc2utf8(lines), con = text_file, useBytes = TRUE)
  }
  result <- tryCatch(
    compute_differences(
      file_before = file_before, file_after = file_after, tolerance = tolerance, formulas = formulas
    ),
    error = function(e) conditionMessage(e)
  )
  if (is.character(result)) {
    write_text(paste0("Error: ", gsub("\n", " ", result)))
    return(1L)
  }
  text <- format_differences(result = result, limit = limit)
  n_all <- nrow(result$differences) + length(result$only_before) + length(result$only_after)
  if (report != "-" && n_all > 1048575) {
    text <- c(text, sprintf("  Report:         only the first 1048575 of %d differences (the limit of an Excel sheet)", n_all))
  }
  write_text(text)
  different <- nrow(result$differences) > 0 || length(result$only_before) > 0 || length(result$only_after) > 0
  if (!different) {
    return(0L)
  }
  if (report != "-") {
    made <- tryCatch(
      {
        report_differences(result = result, file = report)
        TRUE
      },
      error = function(e) {
        write_text(c(text, paste0("Error: the report cannot be made: ", gsub("\n", " ", conditionMessage(e)))))
        FALSE
      }
    )
    if (!made) {
      return(1L)
    }
  }
  return(10L)
}

if (!interactive()) {
  if (!requireNamespace("openxlsx2", quietly = TRUE)) {
    quit(status = 1)
  }
  quit(status = run_compare(args = commandArgs(trailingOnly = TRUE)))
}
