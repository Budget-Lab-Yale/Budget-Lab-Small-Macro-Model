# History-year display values in app/R/blsmm_helpers.R, shared by the Shiny
# app and js/export-data.R. From the repository root:
#   Rscript --vanilla -e 'source("tests/test_history_year_display.R")'
library(testthat)
source("app/R/blsmm_helpers.R")

hist <- read.csv("data/blsmm_v1_8_historical.csv", check.names = FALSE)
H <- max(hist$year)
row <- hist[hist$year == H, , drop = FALSE]
actuals_path <- history_actuals_path(H)

test_that("history-year real GDP growth uses both years from the actuals", {
  d <- history_year_display(row, H)
  expect_identical(d$growth$year, H)
  # Independent recomputation from the actuals rows; the history file's
  # previous-year row is not used.
  a <- read.csv(actuals_path, stringsAsFactors = FALSE)
  gdp <- a$value[a$variable == "GDP" & a$fy == H]
  gdp_prev <- a$value[a$variable == "GDP" & a$fy == H - 1]
  expect_length(gdp_prev, 1L)
  expect_lt(abs(d$growth$real_gdp_growth - (gdp / gdp_prev - 1) * 100), 1e-12)
  expect_lt(abs(gdp - row$GDP), 1e-6)
})

test_that("history-year receipts and outlays tie to the history row", {
  r <- history_year_display(row, H)$receipts_outlays
  expect_identical(r$year, H)
  expect_lt(abs(r$rgfr_star - r$rgfop_star - row$rbudp_star), 1e-9)
  ratio <- row$GDPstar / row$GDP
  expect_identical(r$receipts_pct_gdp, r$rgfr_star * ratio)
  expect_identical(r$total_outlays_pct_gdp, r$rgfop_star * ratio + row$NI / row[["GDP$"]] * 100)
})

test_that("a missing actuals row, file, or vintage mismatch stops with the file named", {
  a <- read.csv(actuals_path, stringsAsFactors = FALSE)
  bad <- tempfile(fileext = ".csv"); on.exit(unlink(bad), add = TRUE)
  write.csv(a[!(a$variable == "GDP" & a$fy == H - 1), ], bad, row.names = FALSE)
  expect_error(history_year_display(row, H, bad),
               sprintf("%s needs exactly one finite GDP row for fiscal year %d", bad, H - 1), fixed = TRUE)
  write.csv(a[a$variable != "receipts", ], bad, row.names = FALSE)
  expect_error(history_year_display(row, H, bad), "needs exactly one finite receipts row", fixed = TRUE)
  shifted <- a; shifted$value[shifted$variable == "GDP" & shifted$fy == H] <- row$GDP + 1
  write.csv(shifted, bad, row.names = FALSE)
  expect_error(history_year_display(row, H, bad), "differs from the history row's GDP", fixed = TRUE)
  expect_error(history_year_display(row, H, tempfile()), "Missing fiscal-year actuals", fixed = TRUE)
  expect_error(history_year_display(hist[hist$year == H - 1, ], H), "single row for")
})
