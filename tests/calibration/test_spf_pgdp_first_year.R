library(testthat)
source("calibration/R/spf_history_row.R")

# rules.pgdp_first_year. Under spf_quarterly the first
# forecast year's GDP-price inflation is SPF's chained GDP price forecast and
# that year's PCE-GDP price gap is carried into the next interpolation_years
# years with wedge_weights; pce_wedge carries the history year's gap instead.

q4<-load_spf_config("calibration/config/spf_2026q4.yaml")
inp<-read_spf_construction_inputs(TRUE,q4)
rows<-construct_spf(inp)$rows
H<-q4$window$first_forecast_year-1L; F<-H+1L
w<-unlist(q4$constants$wedge_weights); n<-length(w)
at<-function(r,col,y) r[[col]][match(y,r$year)]

test_that("spf_quarterly sets the first forecast year to SPF's chained GDP price forecast", {
  expect_equal(at(rows,"r65_pgdp_inflation",F),inp$pgdp_boundary_crosscheck,tolerance=0)
  gap<-at(rows,"r64_calculated_pce",F)-at(rows,"r65_pgdp_inflation",F)
  y<-(F+1L):(F+n)
  expect_equal(at(rows,"r65_pgdp_inflation",y),at(rows,"r64_calculated_pce",y)-gap*w,tolerance=1e-12)
  later<-rows$year[rows$year>F+n]
  expect_equal(at(rows,"r65_pgdp_inflation",later),at(rows,"r64_calculated_pce",later),tolerance=0)
})

test_that("pce_wedge carries the history year's gap from the first forecast year", {
  old<-inp; old$rules$pgdp_first_year<-"pce_wedge"
  r<-construct_spf(old)$rows
  gap<-at(r,"r64_calculated_pce",H)-at(r,"r65_pgdp_inflation",H)
  y<-F:(F+n-1L)
  expect_equal(at(r,"r65_pgdp_inflation",y),at(r,"r64_calculated_pce",y)-gap*w,tolerance=1e-12)
  # The rule changes GDP-price inflation only.
  expect_identical(r$r78_ffr,rows$r78_ffr); expect_identical(r$r64_calculated_pce,rows$r64_calculated_pce)
})

test_that("pgdp_first_year is required and validated", {
  bad<-q4; bad$rules$pgdp_first_year<-NULL
  expect_error(validate_spf_config(bad),"Missing/invalid rule pgdp_first_year",fixed=TRUE)
  bad<-q4; bad$rules$pgdp_first_year<-"annual"
  expect_error(validate_spf_config(bad),"Missing/invalid rule pgdp_first_year",fixed=TRUE)
  q1<-load_spf_config("calibration/config/spf_2026q1.yaml"); q1$rules$pgdp_first_year<-"pce_wedge"
  expect_error(validate_spf_config(q1),"applies only to the quarterly_chain boundary",fixed=TRUE)
  bad<-inp; bad$pgdp_boundary_crosscheck<-NULL
  expect_error(construct_spf(bad),"Missing SPF chained GDP price forecast",fixed=TRUE)
})
