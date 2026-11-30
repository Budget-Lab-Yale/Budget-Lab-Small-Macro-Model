N_PERIODS <- 10
TABLE_ROW_BASELINE <- 1
TABLE_ROW_DELTA <- 2
TABLE_ROW_LEVEL <- 3
TABLE_FIRST_DATA_COL <- 2

# FIRST_FORECAST_YEAR is set in app.R from the default baseline's first
# exogenous row.

# Create fiscal year labels
create_fy_labels <- function(start_year = FIRST_FORECAST_YEAR, n_years = N_PERIODS) {
  paste0("FY", start_year:(start_year + n_years - 1))
}

# Create fiscal year labels for plots including the history year
create_fy_labels_with_history <- function(start_year = FIRST_FORECAST_YEAR - 1,
                                          n_years = N_PERIODS + 1) {
  paste0("FY", start_year:(start_year + n_years - 1))
}

# Forecast window for chart descriptions, e.g. "FY2027–FY2036"
forecast_span_label <- function() {
  paste0("FY", FIRST_FORECAST_YEAR, "\u2013FY", FIRST_FORECAST_YEAR + N_PERIODS - 1)
}

# Create baseline data for input tables (3 rows: baseline, delta, level)
create_input_table <- function(baseline_values, .variable_name) {
  n_periods <- length(baseline_values)
  fy_labels <- create_fy_labels(n_years = n_periods)

  # Create 3-row table
  table_data <- data.frame(
    Row = c("Baseline", "User Delta", "User Level"),
    stringsAsFactors = FALSE
  )

  # Add columns for each fiscal year
  for (i in 1:n_periods) {
    table_data[[fy_labels[i]]] <- c(
      round(baseline_values[i], 2),  # Baseline
      0.00,                          # Delta (user input)
      round(baseline_values[i], 2)   # Level (calculated)
    )
  }

  return(table_data)
}

# Extract deltas from handsontable
parse_table_deltas <- function(hot_data, n_periods = N_PERIODS) {
  if (is.null(hot_data)) {
    return(list(values = rep(0, n_periods), invalid_idx = integer(0)))
  }

  fy_cols <- seq(TABLE_FIRST_DATA_COL, TABLE_FIRST_DATA_COL + n_periods - 1)
  raw_vals <- as.character(unlist(hot_data[TABLE_ROW_DELTA, fy_cols], use.names = FALSE))
  raw_vals[is.na(raw_vals)] <- ""
  trimmed <- trimws(raw_vals)

  parsed <- suppressWarnings(as.numeric(trimmed))
  blank_mask <- trimmed == ""
  invalid_idx <- which(!blank_mask & is.na(parsed))
  parsed[blank_mask] <- 0

  list(values = parsed, invalid_idx = invalid_idx)
}

# Map app tables to user_deltas structure (all 9 input types)
map_tables_to_user_deltas <- function(table_deltas, n_periods = N_PERIODS) {
  # Create empty user_deltas data frame
  user_deltas <- create_user_deltas(n_periods = n_periods)

  # Map all 9 tables to corresponding user_delta columns
  user_deltas$user_delta_lf <- table_deltas$table_lf_growth %||% rep(0, n_periods)
  user_deltas$user_delta_prod <- table_deltas$table_productivity %||% rep(0, n_periods)
  user_deltas$user_delta_rgfr <- table_deltas$table_receipts %||% rep(0, n_periods)
  user_deltas$user_delta_rgfop <- table_deltas$table_outlays %||% rep(0, n_periods)
  user_deltas$user_delta_rfstar_direct <- table_deltas$table_rfstar %||% rep(0, n_periods)
  user_deltas$user_delta_ADshock <- table_deltas$table_output_gap %||% rep(0, n_periods)
  user_deltas$user_delta_inflshock <- table_deltas$table_inflation_shock %||% rep(0, n_periods)
  user_deltas$user_delta_MPshock <- table_deltas$table_monetary_rule %||% rep(0, n_periods)
  user_deltas$user_delta_pistar <- table_deltas$table_inflation_target %||% rep(0, n_periods)

  return(user_deltas)
}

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

# Source a scenarios/inputs/*.R file and return the `scenario` list it
# defines. Errors clearly if the file does not define `scenario`, or if it
# declares a baseline other than `baseline_id`.
load_scenario_file <- function(path, baseline_id) {
  if (!file.exists(path)) {
    stop(sprintf("Scenario file not found: %s", path))
  }
  env <- new.env()
  source(path, local = env)
  if (is.null(env$scenario)) {
    stop(sprintf("File '%s' does not define `scenario`", path))
  }
  check_scenario_declared_baseline(env$scenario, path, baseline_id)
  env$scenario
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
# app applies to the forecast series) and growth (real GDP growth from the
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
# BASELINE CACHE
# ==============================================================================
# data/baseline_v1_8_cached.rds, written by cache_baseline.R, holds the
# baseline solve and the three input frames it was solved from. The app uses
# the cache only when those frames are identical to the current default
# input files.
check_baseline_cache <- function(cached, baseline_exog, baseline_resid, hist_data,
                                 cache_file = "data/baseline_v1_8_cached.rds") {
  files <- c(baseline_exog = "data/blsmm_v1_8_forecast_exog.csv",
             baseline_resid = "data/blsmm_v1_8_forecast_resid.csv",
             hist_data = "data/blsmm_v1_8_historical.csv")
  if (!all(names(files) %in% names(cached$inputs))) {
    stop(cache_file, " does not record the input files it was solved from; rerun cache_baseline.R")
  }
  current <- list(baseline_exog = baseline_exog, baseline_resid = baseline_resid, hist_data = hist_data)
  for (v in names(files)) {
    if (!identical(cached$inputs[[v]], current[[v]])) {
      stop(cache_file, " was solved from a different ", files[[v]], "; rerun cache_baseline.R")
    }
  }
  if (!identical(as.numeric(cached$data$year), as.numeric(baseline_exog$year))) {
    stop(cache_file, " covers different years from ", files[["baseline_exog"]], "; rerun cache_baseline.R")
  }
  invisible(TRUE)
}

# Inverse of map_tables_to_user_deltas(): convert a scenario list's
# `user_deltas` (user_delta_* keys) into the table_* shape the preset
# apply functions consume. NULL fields are dropped so apply_multi_preset()
# only writes to tables the scenario specifies.
scenario_to_table_deltas <- function(scenario) {
  ud <- scenario$user_deltas %||% list()
  out <- list(
    table_lf_growth        = ud$user_delta_lf,
    table_productivity     = ud$user_delta_prod,
    table_receipts         = ud$user_delta_rgfr,
    table_outlays          = ud$user_delta_rgfop,
    table_rfstar           = ud$user_delta_rfstar_direct,
    table_output_gap       = ud$user_delta_ADshock,
    table_inflation_shock  = ud$user_delta_inflshock,
    table_monetary_rule    = ud$user_delta_MPshock,
    table_inflation_target = ud$user_delta_pistar
  )
  Filter(Negate(is.null), out)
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

# ==============================================================================
# SIMPLE-MODE INPUT HELPERS
# ==============================================================================

#' Build a 10-year delta vector from a shape + magnitude
#'
#' Simple-mode inputs in the Assumptions drawer let the user pick a shape
#' ("permanent", "onetime", "ramp", "temporary3") and a magnitude rather
#' than typing 10 individual values. This function translates that pair
#' into the year-by-year vector the solver expects.
#'
#' @param shape One of "permanent", "onetime", "ramp", "temporary3".
#' @param magnitude Numeric scalar. If NA or NULL, returns all zeros.
#' @param n Integer. Horizon length (default N_PERIODS = 10).
#' @return Numeric vector of length n.
#' Format a delta value with an explicit sign prefix to reinforce that
#' the field is a change from baseline. Zero renders without a sign.
format_signed_delta <- function(val) {
  v <- suppressWarnings(as.numeric(val))
  if (is.na(v) || abs(v) < 1e-12) return("0.00")
  sprintf("%+.2f", v)
}

build_shape_delta <- function(shape, magnitude, n = N_PERIODS) {
  if (is.null(magnitude) || is.na(magnitude) || !is.finite(magnitude)) {
    return(rep(0, n))
  }
  shape <- shape %||% "permanent"
  switch(
    shape,
    "permanent"   = rep(magnitude, n),
    "onetime"     = c(magnitude, rep(0, n - 1)),
    "ramp"        = seq(0, magnitude, length.out = n),
    "temporary3"  = c(rep(magnitude, min(3, n)), rep(0, max(0, n - 3))),
    rep(0, n)
  )
}

# Shape options presented in every simple-mode select input. Ordered
# from the most localized pulse (single year) to the slowest onset
# (linear ramp).
BLSMM_SHAPE_CHOICES <- c(
  "One-time (year 1)"           = "onetime",
  "Temporary (3 years)"         = "temporary3",
  "Permanent shift"             = "permanent",
  "Linear ramp (0 → magnitude)" = "ramp"
)

# Restricted shape set for shock-style inputs where a sustained
# "permanent" or slow "ramp" doesn't correspond to a meaningful
# scenario (e.g., an unexpected inflation shock is inherently transient).
BLSMM_SHAPE_CHOICES_SHOCK <- c(
  "One-time (year 1)"   = "onetime",
  "Temporary (3 years)" = "temporary3"
)

#' Render the year-by-year native input strip for one input category.
#'
#' Returns a CSS-grid table with 4 rows and 11 columns:
#'   row 1: (blank) | FY27 | FY28 | ... | FY36   (year headers, from FIRST_FORECAST_YEAR)
#'   row 2: Baseline        | baseline values    (textOutput, muted)
#'   row 3: Input Delta     | numericInputs      (editable)
#'   row 4: Scenario Level  | level values       (textOutput, muted)
#'
#' The leftmost column carries the row labels. Item order in the DOM
#' is flat row-major; CSS grid auto-places them into the matrix.
#'
#' Server input ids:  delta_<table_id>_fy<yyyy>
#' Server output ids: baseline_<table_id>_fy<yyyy>,
#'                    level_<table_id>_fy<yyyy>
#' where <table_id> is `paste0("table_", table_key)`, matching the
#' names(table_state) keys the server uses.
year_by_year_input_strip <- function(table_key, n_years = N_PERIODS,
                                     start_year = FIRST_FORECAST_YEAR) {
  table_id <- paste0("table_", table_key)
  years <- seq(start_year, start_year + n_years - 1)

  header_row <- c(
    list(shiny::div(class = "blsmm-year-row-label")),       # corner
    lapply(years, function(yr) {
      shiny::div(class = "blsmm-year-label",
                 paste0("FY", yr %% 100))
    })
  )

  baseline_row <- c(
    list(shiny::div(class = "blsmm-year-row-label", "Baseline")),
    lapply(years, function(yr) {
      shiny::div(
        class = "blsmm-year-baseline",
        shiny::textOutput(paste0("baseline_", table_id, "_fy", yr),
                          inline = TRUE)
      )
    })
  )

  input_row <- c(
    list(shiny::div(class = "blsmm-year-row-label", "Input Delta")),
    lapply(years, function(yr) {
      # textInput (not numericInput) so we can display an explicit "+"
      # prefix on positive values; the server parses with as.numeric().
      # The browser's number-input spinner arrows are hidden as a side
      # benefit — text inputs don't render them.
      ti <- shiny::textInput(
        inputId = paste0("delta_", table_id, "_fy", yr),
        label   = NULL,
        value   = "0.00",
        width   = "100%"
      )
      ti$children[[2]]$attribs$class <- paste(
        ti$children[[2]]$attribs$class, "blsmm-delta-input"
      )
      ti$children[[2]]$attribs$inputmode <- "decimal"
      ti
    })
  )

  level_row <- c(
    list(shiny::div(class = "blsmm-year-row-label", "Scenario Level")),
    lapply(years, function(yr) {
      shiny::div(
        class = "blsmm-year-level",
        shiny::textOutput(paste0("level_", table_id, "_fy", yr),
                          inline = TRUE)
      )
    })
  )

  shiny::div(
    class = "blsmm-year-strip",
    header_row, baseline_row, input_row, level_row
  )
}

#' Render a simple-mode input card for the Assumptions drawer
#'
#' Generates the per-input UI block: heading + example text, a shape
#' selector and magnitude input (side-by-side under wide drawer, stacked
#' under narrow), a small computed preview, and an expandable
#' "Edit year-by-year" details block that hosts the native numeric-input
#' strip (see year_by_year_input_strip()).
#'
#' Server inputs created (example for `table_key = "productivity"`):
#'   input$shape_productivity, input$magnitude_productivity,
#'   input$delta_table_productivity_fy<first forecast year> ... _fy<last>
#' Server outputs expected:
#'   output$baseline_table_productivity_fy<first>..fy<last>
#'   output$level_table_productivity_fy<first>..fy<last>
#'
#' @param table_key Short key used to derive input/output ids. The
#'   per-year strip uses the full table_id (prefixed "table_").
#' @param label Heading above the controls.
#' @param units Short units label placed after "Magnitude".
#' @param example Short example line shown in muted text.
#' @param shape_choices Named character vector of shape options to offer.
#'   Defaults to BLSMM_SHAPE_CHOICES (all four shapes). Pass
#'   BLSMM_SHAPE_CHOICES_SHOCK for inputs where permanent / ramp are
#'   not meaningful (one-off shocks).
simple_input_card <- function(table_key, label, units = "pp", example = NULL,
                              shape_choices = BLSMM_SHAPE_CHOICES) {
  shape_id <- paste0("shape_",     table_key)
  mag_id   <- paste0("magnitude_", table_key)

  # Default selection: the first choice in the supplied list.
  default_shape <- unname(shape_choices[1])

  shiny::div(
    class = "blsmm-input-card",

    shiny::h5(label),
    if (!is.null(example)) {
      shiny::p(class = "text-muted-custom", style = "font-size: 0.85em; margin-bottom: 10px;",
               shiny::HTML(example))
    },

    # Shape + magnitude side-by-side (stack under narrow drawer)
    bslib::layout_column_wrap(
      width = "200px",
      gap = "12px",
      shiny::selectInput(
        inputId = shape_id,
        label   = "Shape",
        choices = shape_choices,
        selected = default_shape,
        width = "100%"
      ),
      shiny::numericInput(
        inputId = mag_id,
        label   = paste0("Magnitude (", units, ")"),
        value   = 0,
        step    = 0.1,
        width   = "100%"
      )
    ),

    # Advanced: expandable year-by-year native-input strip.
    shiny::tags$details(
      class = "blsmm-input-advanced",
      shiny::tags$summary(
        class = "text-link",
        "Edit year-by-year"
      ),
      year_by_year_input_strip(table_key)
    )
  )
}

#' One row in the Scenario card: preset button on the left, ? popover trigger
#' on the right. Click the button to apply the preset; click the ? to see a
#' one-line description without consuming sidebar vertical space.
preset_row <- function(input_id, label, description) {
  shiny::div(
    class = "d-flex gap-2 mb-2 blsmm-preset-row align-items-stretch",
    shiny::actionButton(
      inputId = input_id,
      label   = label,
      class   = "btn btn-outline-primary btn-sm blsmm-preset-btn flex-grow-1"
    ),
    bslib::popover(
      trigger = shiny::tags$button(
        type  = "button",
        class = "blsmm-info-trigger",
        `aria-label` = paste0("About ", label),
        shiny::tags$i(class = "fa fa-circle-question", `aria-hidden` = "true")
      ),
      description,
      placement = "right"
    )
  )
}

# ==============================================================================
# USER INTERFACE
# ==============================================================================

