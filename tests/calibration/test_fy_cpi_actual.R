library(testthat)
source("calibration/R/extract_fy2026_cpi_actual.R")

months<-c(paste0("2024-",month.abb[10:12]),paste0("2025-",month.abb),paste0("2026-",month.abb[1:9]))
series<-function() data.frame(period=months,value=100*1.003^(seq_along(months)-1L),stringsAsFactors=FALSE)

test_that("an interpolated month is the geometric mean of its neighbours", {
  d<-series(); d$value[d$period=="2025-Oct"]<-NA
  m<-spf_cpi_fy_means(d,2025:2026,"2025-Oct")
  # Constant monthly growth, so geometric interpolation recovers the true value.
  expect_equal(unname(m$means["2026"]),mean(series()$value[13:24]),tolerance=1e-12)
  expect_equal(unname(m$means["2025"]),mean(d$value[1:12]),tolerance=0)
  expect_match(m$rules[["2026"]],"2025-Oct",fixed=TRUE)
  expect_identical(m$rules[["2025"]],"mean of 12 published months")
})

test_that("missing, published, or out-of-window months stop the extraction", {
  d<-series(); d$value[d$period=="2025-Oct"]<-NA
  expect_error(spf_cpi_fy_means(d,2025:2026),"Missing CPI months for FY2026")
  expect_error(spf_cpi_fy_means(series(),2025:2026,"2025-Oct"),"is published")
  d2<-d; d2$value[d2$period=="2025-Nov"]<-NA
  expect_error(spf_cpi_fy_means(d2,2025:2026,"2025-Oct"),"Missing neighbours")
  expect_error(spf_cpi_fy_means(d,2025:2026,"2023-Oct"),"outside the fiscal years")
})

test_that("the stored Q4 extraction is pinned and gives the FY2026 growth", {
  config<-yaml::read_yaml("calibration/config/spf_2026q4.yaml")
  a<-read_fy_cpi_actual(config,2026L)
  expect_equal(a$growth,3.17776,tolerance=1e-5)
  expect_match(a$rule,"geometric mean",fixed=TRUE)
})
