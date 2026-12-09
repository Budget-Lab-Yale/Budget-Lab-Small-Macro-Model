# Helpers sourced by js/export-data.R, js/make-fixtures.R, scenarios/lib/run_scenario.R
# and the tests: the default baseline identifier, the scenario baseline check,
# history-year display values, and LFPR conversion.

# Identifier of the default baseline in data/, written by
# calibration/R/install_default_baseline.R.
read_default_baseline_id <- function(data_dir = "data") {
  path <- file.path(data_dir, "blsmm_v1_8_baseline_id.txt")
  if (!file.exists(path)) stop("Missing baseline identifier file: ", path)
  id <- readLines(path, warn = FALSE)
  if (length(id) != 1L || !grepl("^[a-z0-9]+(_[a-z0-9]+)*$", id)) {
    stop(path, " must hold one line: the baseline identifier (lowercase letters, digits, underscores)")
  }
  id
}

# Stops when a scenario declares a baseline other than `baseline_id`, the
# baseline it is being loaded for. A scenario without a `baseline` field is
# dated for the default baseline.
check_scenario_declared_baseline <- function(scenario, path, baseline_id) {
  declared <- scenario[["baseline", exact = TRUE]]
  if (is.null(declared) || identical(declared, baseline_id)) return(invisible(TRUE))
  stop(sprintf("Scenario file '%s' declares baseline '%s', but it is being loaded for baseline '%s'",
               path, paste(declared, collapse = ", "), baseline_id))
}

# ==============================================================================
# HISTORY-YEAR DISPLAY VALUES
# ==============================================================================
# The history file holds model inputs, and its row before the history year
# can come from an earlier data vintage than the history-year row, so
# displayed quantities that need two years or series the history file lacks
# are computed from the fiscal-year actuals, which hold one vintage. Values
# are read by variable name and fiscal year from the variable, fy, and value
# columns.

history_actuals_path <- function(history_year) {
  sprintf("calibration/inputs/fy%d_actuals.csv", history_year)
}

read_history_actual <- function(actuals, path, name, fy) {
  v <- actuals$value[actuals$variable == name & actuals$fy == fy]
  if (length(v) != 1L || !is.finite(v)) {
    stop(sprintf("%s needs exactly one finite %s row for fiscal year %d", path, name, fy))
  }
  v
}

# `hist_row` is the history file's row for `history_year`. Returns
# receipts_outlays (receipts and outlays as ratios to nominal potential GDP,
# the forecast_exog concept, and as display shares under the formulas the
# interactive applies to the forecast series) and growth (real GDP growth from the
# year before, both years from the actuals).
history_year_display <- function(hist_row, history_year,
                                 path = history_actuals_path(history_year)) {
  if (nrow(hist_row) != 1L || hist_row$year != history_year) {
    stop("history_year_display needs the history file's single row for ", history_year)
  }
  if (!file.exists(path)) stop("Missing fiscal-year actuals for ", history_year, ": ", path)
  actuals <- read.csv(path, stringsAsFactors = FALSE)
  if (!all(c("variable", "fy", "value") %in% names(actuals))) {
    stop(path, " lacks a variable, fy, or value column")
  }
  actual <- function(name, fy = history_year) read_history_actual(actuals, path, name, fy)
  h <- hist_row

  receipts <- actual("receipts")
  outlays <- actual("outlays")
  # Tie-out: receipts - outlays + net interest = primary balance, in billions
  # of dollars, to 1e-6 (the history row's BUDP is built from the same totals).
  gap <- receipts - outlays + h$NI - h$BUDP
  if (abs(gap) > 1e-6) {
    stop(sprintf("%s receipts - outlays + history NI differs from history BUDP by %g billion for %d",
                 path, gap, history_year))
  }
  primary_outlays <- outlays - h$NI
  rgfr_star <- receipts / h[["GDP$star"]] * 100
  rgfop_star <- primary_outlays / h[["GDP$star"]] * 100
  # The history row's rbudp_star is BUDP / GDP$star; the two ratios must
  # difference to it.
  if (abs(rgfr_star - rgfop_star - h$rbudp_star) > 1e-9) {
    stop(sprintf("History rgfr_star - rgfop_star differs from rbudp_star for %d", history_year))
  }
  potential_ratio <- h$GDPstar / h$GDP

  # Real GDP growth: both years from the actuals. The history-year value
  # must equal the history row's GDP, which the first forecast year grows
  # from, to 1e-6 billion dollars.
  gdp <- actual("GDP")
  gdp_prev <- actual("GDP", history_year - 1L)
  if (abs(gdp - h$GDP) > 1e-6) {
    stop(sprintf("%s GDP for %d (%s) differs from the history row's GDP (%s)",
                 path, history_year, format(gdp, digits = 15), format(h$GDP, digits = 15)))
  }

  list(
    receipts_outlays = list(
      year = history_year,
      rgfr_star = rgfr_star,
      rgfop_star = rgfop_star,
      receipts_pct_gdp = rgfr_star * potential_ratio,
      primary_outlays_pct_gdp = rgfop_star * potential_ratio,
      total_outlays_pct_gdp = rgfop_star * potential_ratio + h$NI / h[["GDP$"]] * 100
    ),
    growth = list(
      year = history_year,
      real_gdp_growth = (gdp / gdp_prev - 1) * 100
    )
  )
}

# ==============================================================================
# LFPR CONVERSION UTILITIES
# ==============================================================================

#' Convert LFPR target path to glfstar delta for BLSMM v1.8
#'
#' Given a target LFPR path and CBO population forecast, computes the glfstar
#' delta (in percentage points) that must be assigned to user_delta_lf
#' to achieve that LFPR path in the model. The model internally uses potential
#' labor force growth rates (glfstar), not LFPR directly.
#'
#' @param lfpr_target Numeric vector of length 10 (FY2026-FY2035). LFPR values
#'   in decimal form (e.g., 0.593 for 59.3%), not percent.
#' @param cnp Numeric vector of length 11 (FY2025, then FY2026-FY2035). Civilian
#'   noninstitutional population aged 16+, in millions. The FY2025 value is used
#'   only for computing lfpr_check; the recursion uses lf_anchor.
#' @param lf_anchor Scalar. FY2025 potential labor force level (millions) used
#'   as the starting point for the recursion. Default: 171.557 (BLSMM v1.8).
#' @param glfstar_base Numeric vector of length 10. Baseline potential labor
#'   force growth rates (% per year) for FY2026-FY2035. Default: CBO baseline
#'   values embedded in BLSMM v1.8.
#'
#' @return A list with four elements:
#'   \describe{
#'     \item{delta}{Length-10 numeric. The glfstar delta (pp) to assign to
#'       user_delta_lf[FY2026:FY2035] to achieve the target LFPR path.}
#'     \item{glfstar}{Length-10 numeric. Absolute glfstar values (audit only).}
#'     \item{lf_target}{Length-10 numeric. Implied LFstar levels in millions
#'       (audit only).}
#'     \item{lfpr_check}{Length-10 numeric. Should equal lfpr_target to machine
#'       precision; if not, cnp series is inconsistent.}
#'   }
#'
#' @examples
#' cnp_ex <- seq(270, 280, length.out = 11)  # illustrative, not real CBO
#' result  <- convert_lfpr_to_growth(rep(0.62, 10), cnp_ex)
#' stopifnot(length(result$delta) == 10)
#' stopifnot(max(abs(result$lfpr_check - 0.62)) < 1e-12)
convert_lfpr_to_growth <- function(
  lfpr_target,
  cnp,
  lf_anchor    = 171.557,
  glfstar_base = c(
    0.64002051796197,
    0.43149633662507014,
    0.4198385236447333,
    0.4238261508775265,
    0.4477714364141683,
    0.4839196351815289,
    0.45665981110374343,
    0.4269479146104205,
    0.41165436757981677,
    0.3965435275035567
  )
) {
  # Input validation
  if (length(lfpr_target) != 10)
    stop("lfpr_target must have length 10 (one value per FY2026-FY2035)")
  if (length(cnp) != 11)
    stop("cnp must have length 11: FY2025 value first, then FY2026-FY2035")
  if (length(glfstar_base) != 10)
    stop("glfstar_base must have length 10")
  if (any(lfpr_target <= 0) || any(lfpr_target >= 1))
    stop("lfpr_target values must be in (0,1) as decimals, e.g. 0.593 not 59.3")
  if (any(cnp <= 0))
    stop("cnp values must be positive (millions of people)")
  if (lf_anchor <= 0)
    stop("lf_anchor must be positive")

  # Step 1: Target LFstar levels (millions) for FY2026-FY2035
  lf_target <- lfpr_target * cnp[-1]

  # Step 2: Full LFstar path including FY2025 anchor
  lf_full <- c(lf_anchor, lf_target)

  # Step 3: Annual growth rates implied by the target LFstar path
  glfstar <- 100 * (lf_full[-1] / lf_full[-length(lf_full)] - 1)

  # Step 4: Delta vs baseline
  delta <- glfstar - glfstar_base

  # Step 5: Roundtrip check
  lfpr_check <- lf_target / cnp[-1]

  list(
    delta      = delta,
    glfstar    = glfstar,
    lf_target  = lf_target,
    lfpr_check = lfpr_check
  )
}

#' Build LFPR path with linear ramp and flat hold
#'
#' Constructs a 10-element LFPR vector (FY2026-FY2035) that ramps linearly
#' from a starting value (FY2025) to a target value by a specified year, then
#' stays flat. This matches the structure of Scenario 2 in Karger et al.
#' Table 25.
#'
#' @param lfpr_start Scalar numeric in (0, 1). LFPR level at FY2025 (the ramp
#'   starting point). Not included in the returned vector. Typically computed
#'   as 171.557 / cnp[1] where cnp[1] is the FY2025 CNP.
#' @param lfpr_target Scalar numeric in (0, 1). LFPR level to reach at
#'   ramp_end_year and hold flat thereafter.
#' @param ramp_end_year Integer. Fiscal year at which lfpr_target is first
#'   reached. Must be within horizon_years. Default: 2030.
#' @param horizon_years Integer vector. Forecast years. Default: 2026:2035.
#'
#' @return Named numeric vector of length 10 (FY2026-FY2035). LFPR values in
#'   decimal form. The value at ramp_end_year equals lfpr_target exactly; all
#'   subsequent years hold that value.
#'
#' @examples
#' # Scenario 2: 0.630 -> 0.593 by FY2030, flat thereafter
#' # (0.630 is illustrative; use 171.557 / cnp[1] with real CBO data)
#' path <- build_lfpr_path(lfpr_start = 0.630, lfpr_target = 0.593)
#' stopifnot(length(path) == 10)
#' stopifnot(unname(path["2030"]) == 0.593)
#' stopifnot(all(path[as.character(2031:2035)] == 0.593))
build_lfpr_path <- function(
  lfpr_start,
  lfpr_target,
  ramp_end_year  = 2030,
  horizon_years  = 2026:2035
) {
  # Input validation
  if (!is.numeric(lfpr_start) || lfpr_start <= 0 || lfpr_start >= 1)
    stop("lfpr_start must be a numeric scalar in (0, 1)")
  if (!is.numeric(lfpr_target) || lfpr_target <= 0 || lfpr_target >= 1)
    stop("lfpr_target must be a numeric scalar in (0, 1)")
  if (!ramp_end_year %in% horizon_years)
    stop("ramp_end_year must be within horizon_years")

  # Number of annual steps from first forecast year to ramp_end_year
  n_ramp <- ramp_end_year - min(horizon_years) + 1

  # Linear sequence from lfpr_start to lfpr_target
  ramp_values <- seq(lfpr_start, lfpr_target, length.out = n_ramp + 1)[-1]

  # Flat values for all years after ramp_end_year
  n_flat      <- length(horizon_years) - n_ramp
  flat_values <- rep(lfpr_target, n_flat)

  # Combine and name
  path        <- c(ramp_values, flat_values)
  names(path) <- as.character(horizon_years)
  path
}

#' Summarise LFPR scenario conversion for audit
#'
#' Thin wrapper around convert_lfpr_to_growth() that returns a data.frame
#' showing the full chain: LFPR target -> LFstar level -> glfstar -> delta.
#' Use this to inspect and verify the conversion before running the model.
#'
#' @param lfpr_target_vec Numeric vector of length 10 (FY2026-FY2035). LFPR
#'   values in decimal form. Typically the output of build_lfpr_path().
#' @param cnp Numeric vector of length 11 (FY2025-FY2035). CNP in millions.
#' @param lf_anchor Scalar. FY2025 LFstar level. Default: 171.557.
#' @param glfstar_base Numeric vector of length 10. Baseline glfstar values.
#'   Default: CBO baseline embedded in BLSMM v1.8.
#'
#' @return A data.frame with 10 rows (FY2026-FY2035) and 5 columns:
#'   \describe{
#'     \item{fy}{Fiscal year (2026-2035).}
#'     \item{lfpr_target}{Target LFPR (decimal).}
#'     \item{lf_implied_M}{Implied LFstar level (millions).}
#'     \item{glfstar_abs}{Absolute glfstar growth rate (%).}
#'     \item{delta_glfstar}{Delta vs baseline (pp). This column should be
#'       assigned to user_delta_lf.}
#'   }
summarise_lfpr_scenario <- function(
  lfpr_target_vec,
  cnp,
  lf_anchor    = 171.557,
  glfstar_base = c(
    0.64002051796197, 0.43149633662507014, 0.4198385236447333,
    0.4238261508775265, 0.4477714364141683, 0.4839196351815289,
    0.45665981110374343, 0.4269479146104205,
    0.41165436757981677, 0.3965435275035567
  )
) {
  res <- convert_lfpr_to_growth(
    lfpr_target  = lfpr_target_vec,
    cnp          = cnp,
    lf_anchor    = lf_anchor,
    glfstar_base = glfstar_base
  )

  data.frame(
    fy              = 2026:2035,
    lfpr_target     = lfpr_target_vec,
    lf_implied_M    = res$lf_target,
    glfstar_abs     = res$glfstar,
    delta_glfstar   = res$delta,
    stringsAsFactors = FALSE
  )
}
