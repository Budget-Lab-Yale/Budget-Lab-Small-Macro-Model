# scenarios/lib/run_scenario.R
# Generic BLSMM scenario runner. Takes a scenario definition list and
# returns the simulation results data.frame.

source("model/v1_8/simulation.R")
source("model/v1_8/user_deltas.R")
source("app/R/blsmm_helpers.R")

# Load the default baseline (data/) once. A scenario whose paths are dated for
# a frozen baseline in data/baselines/ names that folder in its `baseline`
# field, and run_scenario() runs it on that baseline. To run a scenario on
# another baseline, add that baseline's three frames to the scenario, for
# example:
#   run_scenario(c(scenario, read_baseline_v1_8("data/baselines/cbo_2026_02")))
.default_baseline <- read_baseline_v1_8("data")
.baseline_exog  <- .default_baseline$baseline_exog
.baseline_resid <- .default_baseline$baseline_resid
.hist_data      <- .default_baseline$hist_data

# Resolve a scenario's `baseline` declaration. Without one, the scenario runs
# on the default baseline or on the frames it passes. With one, the scenario
# runs on the declared frozen baseline; if it also passes frames, their years
# must equal the declared baseline's years, so that a path dated for one
# baseline is never applied to the years of another.
resolve_scenario_baseline <- function(scenario) {
  declared <- scenario[["baseline", exact = TRUE]]
  if (is.null(declared)) return(scenario)
  if (!is.character(declared) || length(declared) != 1L || is.na(declared) || !nzchar(declared)) {
    stop(sprintf("Scenario '%s': baseline must be the name of one folder under data/baselines/",
                 scenario$id))
  }
  dir <- file.path("data/baselines", declared)
  if (!dir.exists(dir)) {
    stop(sprintf("Scenario '%s' declares baseline '%s', but %s does not exist",
                 scenario$id, declared, dir))
  }
  own <- read_baseline_v1_8(dir)
  own_years <- as.integer(own$baseline_exog$year)
  if (is.null(scenario$baseline_exog)) {
    if (!is.null(scenario$baseline_resid) || !is.null(scenario$hist_data)) {
      stop(sprintf(
        "Scenario '%s' declares baseline '%s' and passes baseline_resid or hist_data without baseline_exog",
        scenario$id, declared))
    }
    scenario[c("baseline_exog", "baseline_resid", "hist_data")] <- own
    return(scenario)
  }
  n <- if (is.null(scenario$n_periods)) nrow(scenario$baseline_exog) else scenario$n_periods
  run_years <- as.integer(scenario$baseline_exog$year[seq_len(min(n, nrow(scenario$baseline_exog)))])
  if (n > length(own_years) || !identical(run_years, own_years[seq_along(run_years)])) {
    stop(sprintf(
      "Scenario '%s' is dated for baseline '%s' (FY%d-FY%d) but is being run on a baseline covering FY%d-FY%d",
      scenario$id, declared, min(own_years), max(own_years), min(run_years), max(run_years)))
  }
  scenario
}

#' Run one BLSMM scenario
#' @param scenario a list with fields:
#'   id (string), label (string), color (hex), and optionally:
#'   baseline (name of a frozen baseline folder under data/baselines/ whose
#'     years the scenario's paths are dated for; the scenario runs on that
#'     baseline, and stops if it is given frames covering other years)
#'   user_deltas (named list, subset of create_user_deltas() fields)
#'   exog_override (named list, subset of baseline_exog columns)
#'   resid_override (named list, subset of baseline_resid columns)
#'   forcing_spec (forcing_spec object; see model/v1_8/forcing.R)
#'   baseline_exog, baseline_resid, hist_data (optional data frames for a
#'     noncanonical baseline, including extended horizons; a scenario that
#'     passes baseline_exog must pass all three, because residuals and
#'     history belong to the same vintage as the baseline)
#'   n_periods (optional; defaults to the number of baseline_exog rows)
run_scenario <- function(scenario) {
  scenario <- resolve_scenario_baseline(scenario)
  if (!is.null(scenario$baseline_exog)) {
    missing <- c("baseline_resid", "hist_data")[
      c(is.null(scenario$baseline_resid), is.null(scenario$hist_data))]
    if (length(missing)) {
      stop(sprintf(
        "Scenario '%s' overrides baseline_exog but not %s",
        scenario$id, paste(missing, collapse = " or ")
      ))
    }
  }
  exog <- if (is.null(scenario$baseline_exog)) .baseline_exog else scenario$baseline_exog
  resid <- if (is.null(scenario$baseline_resid)) .baseline_resid else scenario$baseline_resid
  hist <- if (is.null(scenario$hist_data)) .hist_data else scenario$hist_data
  n <- if (is.null(scenario$n_periods)) nrow(exog) else scenario$n_periods

  if (nrow(exog) < n || nrow(resid) < n) {
    stop(sprintf(
      "Scenario '%s' requests %d periods but its inputs have %d exog and %d residual rows",
      scenario$id, n, nrow(exog), nrow(resid)
    ))
  }
  exog <- exog[seq_len(n), , drop = FALSE]
  resid <- resid[seq_len(n), , drop = FALSE]

  # Residuals and history must belong to the years of the exogenous paths:
  # residual rows dated year by year with them, and history ending in the
  # year before the first run year, the year the simulation initializes from.
  run_years <- as.integer(exog$year)
  if (is.null(resid$year) || !identical(as.integer(resid$year), run_years)) {
    resid_span <- if (is.null(resid$year)) "no year column" else
      sprintf("FY%d-FY%d", min(resid$year), max(resid$year))
    stop(sprintf(
      "Scenario '%s' runs FY%d-FY%d but its residuals cover %s",
      scenario$id, min(run_years), max(run_years), resid_span))
  }
  if (is.null(hist$year) || max(hist$year) != run_years[1] - 1L) {
    stop(sprintf(
      "Scenario '%s' runs from FY%d but its history ends in FY%s, not FY%d",
      scenario$id, run_years[1], if (is.null(hist$year)) "(no year column)" else max(hist$year),
      run_years[1] - 1L))
  }

  # Build user_deltas
  ud <- create_user_deltas(n_periods = n)
  if (!is.null(scenario$user_deltas)) {
    for (k in names(scenario$user_deltas)) {
      if (!k %in% names(ud)) {
        stop(sprintf("Unknown user_delta field '%s' in scenario '%s'. Valid fields: %s",
                     k, scenario$id, paste(names(ud), collapse = ", ")))
      }
      stopifnot(length(scenario$user_deltas[[k]]) == n)
      ud[[k]] <- scenario$user_deltas[[k]]
    }
  }

  # Build exog with optional overrides
  tp_0_original <- NULL

  if (!is.null(scenario$exog_override)) {
    # Preserve original tp_0 values for baseline comparison if overriding
    if ("tp_0" %in% names(scenario$exog_override)) {
      tp_0_original <- exog$tp_0
    }

    for (k in names(scenario$exog_override)) {
      if (!k %in% names(exog)) {
        stop(sprintf("Unknown exog column '%s' in scenario '%s'",
                     k, scenario$id))
      }
      stopifnot(length(scenario$exog_override[[k]]) == n)
      exog[[k]] <- scenario$exog_override[[k]]
    }

    # Provide original tp_0 as baseline reference for gap calculations
    if (!is.null(tp_0_original)) {
      exog$tp_0_base <- tp_0_original
    }
  }

  # Build resid with optional overrides (for shocks via residual channel)
  if (!is.null(scenario$resid_override)) {
    for (k in names(scenario$resid_override)) {
      if (!k %in% names(resid)) {
        stop(sprintf("Unknown resid column '%s' in scenario '%s'",
                     k, scenario$id))
      }
      stopifnot(length(scenario$resid_override[[k]]) == n)
      resid[[k]] <- scenario$resid_override[[k]]
    }
  }

  # If all deltas are zero, pass NULL (baseline convention)
  all_zero <- all(sapply(ud, function(x) all(x == 0)))

  simulate_blsmm_v1_8(
    n_periods          = n,
    baseline_exog      = exog,
    baseline_resid     = resid,
    hist_data          = hist,
    user_deltas        = if (all_zero) NULL else ud,
    forcing_spec       = scenario$forcing_spec,
    params             = NULL,
    expectations_speed = FALSE,
    verbose            = FALSE
  )
}

#' Run many scenarios from input files and save to results/
run_all <- function(scenario_files,
                    results_dir = "scenarios/results") {
  dir.create(results_dir, recursive = TRUE, showWarnings = FALSE)
  out <- list()
  for (f in scenario_files) {
    env <- new.env()
    source(f, local = env)
    if (is.null(env$scenario)) {
      stop(sprintf("File '%s' does not define `scenario`", f))
    }
    sc <- env$scenario
    cat(sprintf("Running %-35s ... ", sc$id))
    res <- run_scenario(sc)
    saveRDS(res, file.path(results_dir, paste0(sc$id, ".rds")))
    write.csv(res, file.path(results_dir, paste0(sc$id, ".csv")),
              row.names = FALSE)
    out[[sc$id]] <- res
    cat("done\n")
  }
  invisible(out)
}
