# ==============================================================================
# Write js/model-data.json, the inputs js/blsmm-model.js runs on.
# ==============================================================================
# Run from the repository root:   Rscript js/export-data.R
#
# Sources: the three data/*.csv files the model reads, the baseline identifier
# in data/blsmm_v1_8_baseline_id.txt, the history year's receipts, outlays,
# and real GDP in calibration/inputs/fy<year>_actuals.csv,
# create_parameters_v1_8(), and the preset scenario files the interactive
# offers. Re-run after changing any of them and commit the result; CI fails
# if the committed file is stale.
# ==============================================================================

source("js/write-json.R")
source("model/v1_8/parameters.R")
# read_default_baseline_id(), check_scenario_declared_baseline(), and
# history_year_display(), shared with the Shiny app.
source("app/R/blsmm_helpers.R")

# Presets offered by the interactive, in display order.
PRESET_FILES <- c(
  "scenarios/inputs/ai_s2_prod_lf.R",
  "scenarios/inputs/alt_persistent_inflation.R",
  "scenarios/inputs/alt_military_conflict.R"
)

read_data <- function(name) {
  read.csv(file.path("data", name), check.names = FALSE)
}

baseline_id <- read_default_baseline_id()

# A preset must be dated for the baseline being exported: one that declares
# another baseline stops.
load_preset <- function(path) {
  env <- new.env()
  sys.source(path, envir = env)
  s <- env$scenario
  if (is.null(s)) stop(sprintf("%s does not define `scenario`", path))
  check_scenario_declared_baseline(s, path, baseline_id)
  list(
    id = s$id,
    label = s$label,
    source_file = path,
    user_deltas = lapply(s$user_deltas, I)
  )
}

presets <- lapply(PRESET_FILES, load_preset)
names(presets) <- vapply(presets, function(p) p$id, character(1))

params <- create_parameters_v1_8()

forecast_exog <- read_data("blsmm_v1_8_forecast_exog.csv")
forecast_resid <- read_data("blsmm_v1_8_forecast_resid.csv")
historical <- read_data("blsmm_v1_8_historical.csv")

# Year metadata, so a consumer need not hard-code the window. The history
# year is the year the simulation initializes from (the year before the first
# forecast year) and must be the last row of the history file.
years <- forecast_exog$year
if (any(diff(years) != 1)) stop("forecast_exog years must be consecutive")
if (!identical(forecast_resid$year, years)) stop("forecast_resid years differ from forecast_exog years")
history_year <- years[1] - 1
if (max(historical$year) != history_year) {
  stop(sprintf("Last history year is %d; expected %d, the year before the first forecast year",
               max(historical$year), history_year))
}

# History-year display values (history_year_display() in
# app/R/blsmm_helpers.R): receipts and outlays, which the history file lacks,
# and real GDP growth, whose two years must come from one data vintage.
history_display <- history_year_display(
  historical[historical$year == history_year, , drop = FALSE], history_year)

out <- list(
  model_version = "v1_8",
  baseline_id = baseline_id,
  first_forecast_year = years[1],
  last_forecast_year = years[length(years)],
  history_year = history_year,
  history_receipts_outlays = history_display$receipts_outlays,
  history_growth = history_display$growth,
  params = params,
  forecast_exog = df_columns(forecast_exog),
  forecast_resid = df_columns(forecast_resid),
  historical = df_columns(historical),
  presets = presets
)

write_json_file(out, "js/model-data.json")
cat("Wrote js/model-data.json\n")
