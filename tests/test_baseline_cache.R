# The app's baseline cache check (check_baseline_cache() in
# app/R/blsmm_helpers.R). From the repository root:
#   Rscript --vanilla -e 'source("tests/test_baseline_cache.R")'
library(testthat)
source("model/v1_8/simulation.R")
source("app/R/blsmm_helpers.R")

cache_file <- "data/baseline_v1_8_cached.rds"
cached <- readRDS(cache_file)
inputs <- read_baseline_v1_8("data")
check <- function(c = cached, exog = inputs$baseline_exog, resid = inputs$baseline_resid,
                  hist = inputs$hist_data) check_baseline_cache(c, exog, resid, hist, cache_file)

test_that("the committed cache was solved from the current default files and reproduces a fresh solve", {
  expect_silent(check())
  fresh <- run_baseline_v1_8(verbose = FALSE)
  numeric <- names(fresh)[vapply(fresh, is.numeric, logical(1))]
  for (v in setdiff(numeric, "solver_sse")) expect_lt(max(abs(cached$data[[v]] - fresh[[v]])), 1e-9, label = v)
})

test_that("a change to any input stops the cache", {
  resid <- inputs$baseline_resid; resid$epspi[1] <- resid$epspi[1] + 1
  expect_error(check(resid = resid), "was solved from a different data/blsmm_v1_8_forecast_resid.csv", fixed = TRUE)
  for (col in setdiff(names(inputs$baseline_exog), "year")) {
    exog <- inputs$baseline_exog; exog[[col]][1] <- exog[[col]][1] + 1e-9
    expect_error(check(exog = exog), "was solved from a different data/blsmm_v1_8_forecast_exog.csv",
                 fixed = TRUE, info = col)
  }
  hist <- inputs$hist_data; hist$D[nrow(hist)] <- hist$D[nrow(hist)] + 1
  expect_error(check(hist = hist), "was solved from a different data/blsmm_v1_8_historical.csv", fixed = TRUE)
  old <- cached; old$inputs <- NULL
  expect_error(check(c = old), "does not record the input files", fixed = TRUE)
})
