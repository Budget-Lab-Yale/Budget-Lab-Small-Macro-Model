# Scenario baseline declarations in scenarios/lib/run_scenario.R. From the
# repository root:
#   Rscript --vanilla -e 'source("tests/test_scenario_baseline.R")'
library(testthat)
source("scenarios/lib/run_scenario.R")

load_scenario <- function(id) {
  env <- new.env()
  source(file.path("scenarios/inputs", paste0(id, ".R")), local = env)
  env$scenario
}

test_that("a February-dated scenario run on the default baseline stops", {
  scenario <- load_scenario("ai_s1_productivity")
  expect_identical(scenario$baseline, "cbo_2026_02")
  expect_error(run_scenario(c(scenario, read_baseline_v1_8("data"))),
               "dated for baseline 'cbo_2026_02' \\(FY2026-FY2035\\) but is being run on a baseline covering FY2027-FY2036")
  # The same scenario without its declaration runs on the default baseline.
  undeclared <- scenario
  undeclared$baseline <- NULL
  expect_identical(as.integer(range(run_scenario(undeclared)$year)), c(2027L, 2036L))
})

test_that("with its declaration a scenario runs on its baseline and reproduces its tracked result", {
  for (id in c("ai_s1_productivity", "alt_investor_confidence")) {
    result <- run_scenario(load_scenario(id))
    expect_identical(as.integer(range(result$year)), c(2026L, 2035L))
    path <- tempfile(fileext = ".csv")
    write.csv(result, path, row.names = FALSE)
    expect_identical(readLines(path), readLines(file.path("scenarios/results", paste0(id, ".csv"))))
    unlink(path)
  }
  # Passing the declared baseline's own frames is accepted.
  scenario <- load_scenario("ai_s1_productivity")
  explicit <- run_scenario(c(scenario, read_baseline_v1_8("data/baselines/cbo_2026_02")))
  expect_identical(explicit, run_scenario(scenario))
})

test_that("an invalid or incomplete baseline declaration stops", {
  scenario <- load_scenario("ai_s1_productivity")
  scenario$baseline <- "no_such_baseline"
  expect_error(run_scenario(scenario), "data/baselines/no_such_baseline does not exist")
  scenario$baseline <- c("cbo_2026_02", "cbo_2026_02")
  expect_error(run_scenario(scenario), "must be the name of one folder")
  scenario <- load_scenario("ai_s1_productivity")
  scenario$hist_data <- read_baseline_v1_8("data")$hist_data
  expect_error(run_scenario(scenario), "without baseline_exog")
})

test_that("residuals or history from another baseline stop the run", {
  feb <- read_baseline_v1_8("data/baselines/cbo_2026_02")
  default <- read_baseline_v1_8("data")
  scenario <- load_scenario("ai_s1_productivity")
  # February exogenous paths and history with the default residuals.
  mixed <- c(scenario, list(baseline_exog = feb$baseline_exog, baseline_resid = default$baseline_resid,
                            hist_data = feb$hist_data))
  expect_error(run_scenario(mixed),
               "Scenario 'ai_s1_productivity' runs FY2026-FY2035 but its residuals cover FY2027-FY2036", fixed = TRUE)
  # February exogenous paths and residuals with the default history.
  mixed <- c(scenario, list(baseline_exog = feb$baseline_exog, baseline_resid = feb$baseline_resid,
                            hist_data = default$hist_data))
  expect_error(run_scenario(mixed),
               "Scenario 'ai_s1_productivity' runs from FY2026 but its history ends in FY2026, not FY2025", fixed = TRUE)
  # The same checks apply without a baseline declaration.
  scenario$baseline <- NULL
  mixed <- c(scenario, list(baseline_exog = feb$baseline_exog, baseline_resid = default$baseline_resid,
                            hist_data = feb$hist_data))
  expect_error(run_scenario(mixed), "residuals cover FY2027-FY2036", fixed = TRUE)
})

test_that("each February-dated input file declares the frozen February baseline", {
  default_files <- c("baseline.R", "ai_s2_prod_lf.R", "alt_persistent_inflation.R", "alt_military_conflict.R")
  files <- list.files("scenarios/inputs", pattern = "\\.R$")
  for (f in files) {
    declared <- load_scenario(sub("\\.R$", "", f))[["baseline", exact = TRUE]]
    if (f %in% default_files) expect_null(declared, info = f) else expect_identical(declared, "cbo_2026_02", info = f)
  }
  expect_length(setdiff(files, default_files), 12L)
})
