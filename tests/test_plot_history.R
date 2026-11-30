# gather_var() in scenarios/lib/plot_helpers.R takes the history point from
# the history of the baseline the results were run on. From the repository
# root:
#   Rscript --vanilla -e 'source("tests/test_plot_history.R")'
library(testthat)
suppressPackageStartupMessages(source("scenarios/lib/plot_helpers.R"))

result <- function(id) readRDS(file.path("scenarios/results", paste0(id, ".rds")))
feb_hist <- "data/baselines/cbo_2026_02/blsmm_v1_8_historical.csv"

test_that("February results with the default history stop", {
  feb <- list(S1 = result("ai_s1_productivity"))
  expect_identical(as.integer(feb$S1$year[1]), 2026L)
  expect_error(gather_var(feb, var = "D_pct_GDP"),
               "History file data/blsmm_v1_8_historical.csv ends in FY2026, but the results start in FY2026",
               fixed = TRUE)
})

test_that("February results with the February history plot the February history year", {
  feb <- list(S1 = result("ai_s1_productivity"))
  df <- gather_var(feb, var = "D_pct_GDP", hist_file = feb_hist)
  h <- read.csv(feb_hist, check.names = FALSE)
  h <- h[h$year == 2025, ]
  expect_identical(df$Year[1], 2025)
  expect_identical(df$Value[1], h$D / h[["GDP$"]] * 100)
  expect_lt(abs(df$Value[1] - 99.37172136945937), 1e-9)
})

test_that("default results with the default history plot FY2026", {
  df <- gather_var(list(Baseline = result("baseline")), var = "D_pct_GDP")
  expect_identical(df$Year[1], 2026)
  expect_identical(nrow(df), 11L)
})
