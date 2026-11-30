library(testthat)
source("calibration/R/spf_history_row.R")

# Survey suffix n of a survey dated quarter id s = 4*year + quarter - 1 refers
# to quarter id s + n - 2, and the files hold suffixes 1-6. The fall rule
# (no actual quarters in the first forecast year) has history year H = survey
# year and first forecast year H + 1; the spring rule (actual quarters in the
# first forecast year) has H = survey year - 1.

test_that("first-forecast-year suffixes follow the survey quarter", {
  # Fall rule: FY2027 = 2026Q4-2027Q3.
  expect_identical(spf_first_year_suffixes("2026Q3",2027),3:6)
  expect_identical(spf_first_year_suffixes("2026Q4",2027),2:5)
  expect_error(spf_first_year_suffixes("2026Q2",2027),"do not cover FY2027: 4, 5, 6, 7",fixed=TRUE)
  expect_error(spf_first_year_suffixes("2026Q1",2027),"do not cover FY2027: 5, 6, 7, 8",fixed=TRUE)
  # Spring rule: FY2026 = 2025Q4-2026Q3.
  expect_identical(spf_first_year_suffixes("2026Q1",2026),1:4)
  expect_error(spf_first_year_suffixes("2026Q2",2026),"do not cover FY2026: 0, 1, 2, 3",fixed=TRUE)
  expect_error(spf_first_year_suffixes("2026Q3",2026),"do not cover FY2026: -1, 0, 1, 2",fixed=TRUE)
  expect_error(spf_first_year_suffixes("2026Q4",2026),"do not cover FY2026: -2, -1, 0, 1",fixed=TRUE)
})

test_that("the history year's last quarter (HQ3) has the suffix its survey quarter implies", {
  # Fall rule, H = 2026: 2026Q3 is suffix 2 of the Q3 survey and 1 of the Q4.
  expect_identical(spf_history_last_quarter_suffix("2026Q1",2026),4L)
  expect_identical(spf_history_last_quarter_suffix("2026Q2",2026),3L)
  expect_identical(spf_history_last_quarter_suffix("2026Q3",2026),2L)
  expect_identical(spf_history_last_quarter_suffix("2026Q4",2026),1L)
  # Spring rule, H = 2025: 2025Q3 precedes suffix 1 of every 2026 survey.
  expect_identical(spf_history_last_quarter_suffix("2026Q1",2025),0L)
  expect_identical(spf_history_last_quarter_suffix("2026Q2",2025),-1L)
  expect_identical(spf_history_last_quarter_suffix("2026Q3",2025),-2L)
  expect_identical(spf_history_last_quarter_suffix("2026Q4",2025),-3L)
  # Suffix of HQ3 and of FY(H+1)'s first quarter are adjacent.
  for(sq in 3:4) {
    survey<-paste0("2026Q",sq)
    expect_identical(spf_first_year_suffixes(survey,2027)[1],spf_history_last_quarter_suffix(survey,2026)+1L)
  }
})

result<-run_spf_calibration("calibration/config/spf_2026q3.yaml")
check<-spf_ngdp_crosscheck(result)

test_that("the nominal GDP cross-check reads the suffixes of the survey quarter", {
  q<-result$inputs$survey_data$quarterly$NGDP
  bea<-result$inputs$actuals_data$boundary$last_quarter$gdp_nominal
  expect_identical(names(q),as.character(2:6))
  expect_equal(check$spf_level[1],mean(bea*q[as.character(3:6)]/q[["2"]]),tolerance=0)
  expect_match(check$spf_method[1],"NGDP3-NGDP6 / NGDP2",fixed=TRUE)
  # The same values relabelled as a fourth-quarter survey: HQ3 becomes suffix
  # 1 and FY2027 suffixes 2-5, so the cross-check level is unchanged.
  q4<-result; q4$inputs$survey_data$survey<-"2026Q4"
  q4$inputs$survey_data$quarterly$NGDP<-setNames(unname(q[as.character(2:6)]),1:5)
  q4check<-spf_ngdp_crosscheck(q4)
  expect_equal(q4check$spf_level[1],check$spf_level[1],tolerance=0)
  expect_match(q4check$spf_method[1],"NGDP2-NGDP5 / NGDP1",fixed=TRUE)
  # A fourth-quarter survey without NGDP1 stops by name.
  bad<-q4; bad$inputs$survey_data$quarterly$NGDP<-setNames(unname(q[as.character(2:6)]),2:6)
  expect_error(spf_ngdp_crosscheck(bad),"Missing SPF quarterly NGDP1-NGDP5",fixed=TRUE)
  # A survey that does not cover the history year's Q3 stops with that reason.
  bad<-result; bad$inputs$survey_data$survey<-"2027Q1"
  expect_error(spf_ngdp_crosscheck(bad),"does not cover the history year's last quarter 2026Q3 (suffix 0)",fixed=TRUE)
})

test_that("a fourth-quarter survey checks the PCE half of the suffix alignment only", {
  a<-result$inputs$actuals_data; cfg<-result$config
  pce<-unlist(a$boundary$suffix$PCE)
  q4<-result$inputs$survey_data; q4$survey<-"2026Q4"
  # Suffix 1 of a fourth-quarter survey is the history year's Q3 (row 3).
  q4$quarterly$PCE[["1"]]<-pce[3]; q4$quarterly$UNEMP[["1"]]<-99
  out<-spf_suffix_alignment(q4,a,cfg)
  expect_identical(unique(out$series),"PCE annualized")
  expect_identical(nrow(out),3L)
  # A median closest to Q2 fails for a fourth-quarter survey.
  q4$quarterly$PCE[["1"]]<-pce[2]
  expect_error(spf_suffix_alignment(q4,a,cfg),"PCE1 suffix alignment failed",fixed=TRUE)
  # A survey whose suffix 1 is not Q2 or Q3 of the history year stops.
  q2<-q4; q2$survey<-"2026Q2"
  expect_error(spf_suffix_alignment(q2,a,cfg),"is not quarter 2 or 3",fixed=TRUE)
})

test_that("spring-only loosenings require actuals.first_year_actual_quarters", {
  # Tariff window starting after the first forecast year.
  bad<-result$config; bad$tariff_adjustment$first_year<-bad$window$first_forecast_year+1L
  expect_error(validate_spf_config(bad),"tariff_adjustment year window",fixed=TRUE)
  # Window one year longer than the term horizon.
  inp<-result$inputs; inp$window$first_forecast_year<-inp$window$first_forecast_year-1L
  expect_error(construct_spf(inp),"SPF window must match constants$term_horizon",fixed=TRUE)
  # The spring reference config sets the key and keeps both.
  spring<-load_spf_config("calibration/config/spf_2026q1_fall_rules.yaml")
  expect_true(spf_first_year_actual_quarters(spring)>0L)
  expect_gt(spring$tariff_adjustment$first_year,spring$window$first_forecast_year)
})
