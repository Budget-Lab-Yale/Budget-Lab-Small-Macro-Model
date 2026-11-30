#!/usr/bin/env Rscript
# Extract once, then freeze. Never recalculate or save the source workbook.
source("calibration/R/extract_fy2026_actuals.R")

extract_spf_construction_golden <- function(project_root, root = find_calibration_root()) {
  source_path <- resolve_spf_private_source("spf_construction",project_root,root)
  destination <- file.path(root, "calibration/golden/spf_construction_q1.csv")
  if (file.exists(destination)) stop("Frozen fixture already exists: ", destination)
  manifest <- read.csv(file.path(root, "calibration/source_manifest.csv"))
  entry <- manifest[manifest$source_id == "spf_construction", ]
  if (nrow(entry) != 1L) stop("Expected one spf_construction manifest row")
  if (!file.exists(source_path)) stop("Missing spf_construction: ", source_path)
  if (digest::digest(source_path, algo = "sha256", file = TRUE) != entry$sha256)
    stop("SHA-256 mismatch: ", source_path)
  scratch <- tempfile("spf_extract_")
  dir.create(scratch)
  on.exit(unlink(scratch, recursive = TRUE))
  unzip(source_path, exdir = scratch)
  doc <- function(p) xml2::xml_ns_strip(xml2::read_xml(file.path(scratch, p)))
  strings <- xml2::xml_find_all(doc("xl/sharedStrings.xml"), ".//si")
  strings <- vapply(strings, function(n) paste(xml2::xml_text(xml2::xml_find_all(n, ".//t")), collapse = ""), "")
  workbook <- doc("xl/workbook.xml")
  sheets <- xml2::xml_find_all(workbook, ".//sheet")
  # Sheet order and relationship targets are checked rather than assumed.
  rels <- xml2::xml_find_all(doc("xl/_rels/workbook.xml.rels"), ".//Relationship")
  read_cells <- function(name) {
    sheet <- sheets[xml2::xml_attr(sheets, "name") == name]
    if (length(sheet) != 1L) stop("Missing sheet: ", name)
    id <- xml2::xml_attr(sheet, "id")
    target <- xml2::xml_attr(rels, "Target")[xml2::xml_attr(rels, "Id") == id]
    nodes <- xml2::xml_find_all(doc(paste0("xl/", target)), ".//sheetData/row/c")
    values <- vapply(nodes, function(n) {
      v <- xml2::xml_text(xml2::xml_find_first(n, "v"))
      type <- xml2::xml_attr(n, "t")
      if (!is.na(type) && type == "s") v <- strings[as.integer(v) + 1L]
      if (!is.na(type) && type == "inlineStr") v <- xml2::xml_text(xml2::xml_find_first(n, "is"))
      v
    }, "")
    f_nodes <- xml2::xml_find_first(nodes, "f")
    formulas <- xml2::xml_text(f_nodes)
    addresses <- xml2::xml_attr(nodes, "r")
    coordinates <- function(a) c(openxlsx::col2int(sub("[0-9]+", "", a)),
                                  as.integer(sub("[A-Z]+", "", a)))
    for (i in which(xml2::xml_attr(f_nodes, "t") == "shared" & formulas == "")) {
      anchor <- which(xml2::xml_attr(f_nodes, "si") == xml2::xml_attr(f_nodes[i], "si") &
                        !is.na(formulas) & formulas != "")[1]
      if (is.na(anchor)) stop("Missing shared formula anchor: ", addresses[i])
      delta <- coordinates(addresses[i]) - coordinates(addresses[anchor])
      formula <- formulas[anchor]
      hits <- gregexpr("\\$?[A-Z]+\\$?[0-9]+", formula)[[1]]
      lengths <- attr(hits, "match.length")
      for (j in rev(seq_along(hits))) {
        ref <- substr(formula, hits[j], hits[j] + lengths[j] - 1L)
        parts <- regmatches(ref, regexec("^(\\$?)([A-Z]+)(\\$?)([0-9]+)$", ref))[[1]]
        col <- openxlsx::col2int(parts[3]) + if (parts[2] == "$") 0 else delta[1]
        row <- as.integer(parts[5]) + if (parts[4] == "$") 0 else delta[2]
        replacement <- paste0(parts[2], openxlsx::int2col(col), parts[4], row)
        formula <- paste0(substr(formula, 1L, hits[j] - 1L), replacement,
                          substring(formula, hits[j] + lengths[j]))
      }
      formulas[i] <- formula
    }
    if (any(!is.na(formulas) & is.na(values))) stop("Formula without cache in ", name)
    keep <- !is.na(values) | !is.na(formulas)
    data.frame(sheet = name, cell = xml2::xml_attr(nodes, "r")[keep],
               formula = ifelse(is.na(formulas[keep]), "", paste0("=", formulas[keep])),
               value = values[keep], stringsAsFactors = FALSE)
  }
  s <- read_cells("spf_26q1")
  h <- read_cells("Haver")
  # Direct references to the sheet named Haver, which holds BEA and BLS series
  # retrieved through Haver Analytics, are the historical boundary inputs to this port.
  refs <- unique(unlist(regmatches(s$formula, gregexpr("Haver![A-Z]+[0-9]+", s$formula))))
  refs <- sub("Haver!", "", refs, fixed = TRUE)
  if (any(!refs %in% h$cell)) stop("Missing referenced Haver cell")
  label <- function(frame, cell) {
    row <- sub("[A-Z]+", "", cell)
    candidates <- frame$value[frame$cell %in% paste0(c("A", "B"), row)]
    if (length(candidates)) paste(candidates, collapse = " / ") else ""
  }
  out <- rbind(s, h[h$cell %in% refs, ])
  out$row_label <- vapply(seq_len(nrow(out)), function(i)
    label(if (out$sheet[i] == "Haver") h else s, out$cell[i]), "")
  out$year <- vapply(seq_len(nrow(out)), function(i) {
    col <- sub("[0-9]+", "", out$cell[i]); row <- as.integer(sub("[A-Z]+", "", out$cell[i]))
    if (out$sheet[i] == "Haver") return(NA_integer_)
    header <- if (row >= 37) "38" else "3"
    value <- suppressWarnings(as.integer(s$value[match(paste0(col, header), s$cell)]))
    if (col == "C" && row < 37) value <- as.integer(s$value[match("C38", s$cell)])
    if (length(value) && !is.na(value)) value else NA_integer_
  }, integer(1))
  out <- out[, c("sheet", "cell", "row_label", "year", "formula", "value")]
  write.csv(out, destination, row.names = FALSE, na = "")
  cat("Frozen", nrow(out), "cells in", destination, "\n")
  invisible(out)
}

if (sys.nframe() == 0L) {
  args <- commandArgs(TRUE)
  if (length(args) != 1L) stop("Usage: Rscript --vanilla calibration/R/extract_spf_construction_golden.R PROJECT_ROOT")
  extract_spf_construction_golden(args[1])
}
