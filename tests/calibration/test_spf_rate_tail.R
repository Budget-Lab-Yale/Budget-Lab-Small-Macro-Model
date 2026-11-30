library(testthat)
source("calibration/R/spf_history_row.R")

# rules.rate_tail. Under converge_neutral the funds rate
# in fiscal year L+j is (1-w)*held + w*neutral(L+j), w = min(j/rate_convergence_years, 1),
# where neutral is exogenous rfstar plus the inflation anchor; the 10-year stays held, MPE10
# follows the funds-rate path, and TP = R10 - MPE10.

q4<-load_spf_config("calibration/config/spf_2026q4.yaml")
inp<-read_spf_construction_inputs(TRUE,q4)
out<-construct_spf(inp)
rows<-out$rows
L<-q4$last_survey_year$TBILL; spread<-q4$parameters$funds_bill_spread
N<-q4$parameters$rate_convergence_years
tail<-rows$year[rows$year>L]
hold_bill<-inp$annual$TBILL[[as.character(L)]]

test_that("converge_neutral blends the funds rate into rfstar plus the anchor", {
  e<-inp$baseline$exog; target<-e$rfstar[match(tail,e$year)]+inp$long_run$PCE05YF05
  w<-pmin((tail-L)/N,1)
  ffr<-rows$r78_ffr[match(tail,rows$year)]
  expect_equal(ffr,hold_bill+spread+w*(target-hold_bill-spread),tolerance=1e-12)
  expect_equal(ffr[tail>=L+N],target[tail>=L+N],tolerance=1e-12)
  # Bill rate keeps the configured spread below the funds rate.
  expect_equal(rows$r77_tbill[match(tail,rows$year)],ffr-spread,tolerance=1e-12)
})

test_that("the 10-year stays held and TP absorbs the change in MPE10", {
  hold_bond<-inp$annual$TBOND[[as.character(q4$last_survey_year$TBOND)]]
  i<-match(tail,rows$year)
  expect_equal(rows$r82_tbond[i],rep(hold_bond,length(i)),tolerance=1e-12)
  f<-rows$year>min(rows$year)
  expect_equal(rows$r94_term_premium[f],rows$r82_tbond[f]-rows$r93_mpe10[f],tolerance=1e-12)
})

test_that("hold reproduces the survey's last-year bill rate", {
  h<-inp; h$rules$rate_tail<-"hold"
  hr<-construct_spf(h)$rows
  expect_equal(hr$r77_tbill[match(tail,hr$year)],rep(hold_bill,length(tail)),tolerance=0)
  # Years through the survey's last year are identical under either rule.
  through<-hr$year<=L
  expect_identical(hr$r78_ffr[through],rows$r78_ffr[through])
})

test_that("rate_tail is required and validated", {
  bad<-q4; bad$rules$rate_tail<-NULL
  expect_error(validate_spf_config(bad),"Missing/invalid rule rate_tail",fixed=TRUE)
  bad<-q4; bad$rules$rate_tail<-"decay"
  expect_error(validate_spf_config(bad),"Missing/invalid rule rate_tail",fixed=TRUE)
  bad<-q4; bad$parameters$rate_convergence_years<-0
  expect_error(validate_spf_config(bad),"rate_convergence_years",fixed=TRUE)
  bad<-q4; bad$parameters$rate_convergence_years<-2.5
  expect_error(validate_spf_config(bad),"rate_convergence_years",fixed=TRUE)
  q1<-load_spf_config("calibration/config/spf_2026q1.yaml")
  q1$rules$rate_tail<-"hold"
  expect_error(validate_spf_config(q1),"applies only to the quarterly_chain boundary",fixed=TRUE)
})
