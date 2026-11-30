# Baseline check for figure scripts. A figure that combines scenario results
# must draw them all from runs on one baseline. A scenario's baseline is the
# frozen folder its input file declares in its `baseline` field, or the
# default baseline in data/ when it declares none (see run_scenario.R).

# Baseline a scenario input file declares: a folder name under
# data/baselines/, or "default".
scenario_declared_baseline <- function(id, inputs_dir = "scenarios/inputs") {
  path <- file.path(inputs_dir, paste0(id, ".R"))
  if (!file.exists(path)) stop("Missing scenario input file: ", path)
  env <- new.env()
  source(path, local = env)
  if (is.null(env$scenario)) stop("File '", path, "' does not define `scenario`")
  declared <- env$scenario[["baseline", exact = TRUE]]
  if (is.null(declared)) "default" else declared
}

# Stops before any plotting unless every scenario in `ids` declares the same
# baseline and every result in `results` covers the same fiscal years.
# `ids` and `results` are parallel; names(results) label the message.
# `published` is appended to the message and says where the published
# figures come from.
check_figure_baselines <- function(results, ids, figure_set, published,
                                   inputs_dir = "scenarios/inputs") {
  if (length(results) != length(ids)) stop("check_figure_baselines: results and ids differ in length")
  declared <- vapply(ids, scenario_declared_baseline, character(1), inputs_dir = inputs_dir)
  years <- lapply(results, function(r) as.integer(r$year))
  same_years <- all(vapply(years, identical, logical(1), years[[1]]))
  if (length(unique(declared)) == 1L && same_years) return(invisible(unname(declared[1])))
  runs <- sprintf("%s on the %s baseline, FY%d-FY%d", names(results), declared,
                  vapply(years, min, integer(1)), vapply(years, max, integer(1)))
  stop(sprintf("The %s figures combine scenarios that were not run on the same baseline (%s). %s",
               figure_set, paste(runs, collapse = "; "), published), call. = FALSE)
}

published_ai_article <- paste(
  "The published AI article figures were built on the February 2026 CBO baseline;",
  "running scenarios/make_all_figures.R at tag v1.8.0 regenerates the results they were drawn from.",
  "Later commits include model corrections that change S1-S3b.")

published_alt_article <- paste(
  "The published alternate-scenarios article figures were built on the February 2026 CBO baseline;",
  "running scenarios/make_all_figures.R at tag v1.8.0 regenerates the results they were drawn from.")
