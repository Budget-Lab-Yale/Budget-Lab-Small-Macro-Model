library(testthat)
source("calibration/R/whats_changed.R")

fall_path<-"calibration/config/spf_2026q4.yaml"
spring_path<-"calibration/config/spf_2026q1_fall_rules.yaml"
ctx<-wc_context(fall_path,spring_path)

test_that("the spring and fall configs must share the post-2029 rate rule", {
  fall<-ctx$configs$fall; spring<-ctx$configs$spring
  expect_identical(spring$rules$rate_tail,"converge_neutral")
  expect_true(wc_check_configs(fall,spring))
  held<-spring; held$rules$rate_tail<-"hold"
  expect_error(wc_check_configs(fall,held),"Spring config differs from the fall config in rules",fixed=TRUE)
  slower<-spring; slower$parameters$rate_convergence_years<-5
  expect_error(wc_check_configs(fall,slower),"Spring config differs from the fall config in parameters",fixed=TRUE)
  dropped<-spring; dropped$parameters$rate_convergence_years<-NULL
  expect_error(wc_check_configs(fall,dropped),"Spring config differs from the fall config in parameters",fixed=TRUE)
})

test_that("the all-fall combination reproduces the standalone fall package byte for byte", {
  alone_dir<-tempfile("alone_"); state_dir<-tempfile("state_")
  on.exit(unlink(c(alone_dir,state_dir),recursive=TRUE),add=TRUE)
  build_spf_baseline_package(run_spf_calibration(fall_path),alone_dir)
  build_spf_baseline_package(wc_build_state("11111",ctx),state_dir)
  for(f in c("baseline_exog.csv","baseline_resid.csv","hist_data.csv","package_provenance.csv")) {
    a<-readBin(file.path(alone_dir,f),"raw",1e8); b<-readBin(file.path(state_dir,f),"raw",1e8)
    expect_gt(length(a),0L)
    expect_identical(b,a,label=f)
  }
})

test_that("the all-spring combination reproduces the standalone spring reference", {
  alone<-run_spf_calibration(spring_path)$calibration$unforced
  state<-wc_build_state("00000",ctx)$calibration$unforced
  expect_identical(names(state),names(alone))
  expect_identical(state$year,2026:2036)
  for(v in names(alone)[vapply(alone,is.numeric,logical(1))])
    expect_lte(max(abs(state[[v]]-alone[[v]])),1e-9,label=v)
})

test_that("a single block swap moves its state away from both endpoints and codes are checked", {
  values<-sapply(c("00000","00001","11111"),function(code) wc_measures(wc_build_state(code,ctx),2027L,2036L)[["debt_gdp"]])
  expect_true(all(abs(diff(values))>1e-6))
  expect_error(wc_parse("111111"),"five 0/1")
  expect_error(wc_parse("1111x"),"five 0/1")
  expect_identical(length(wc_all_codes()),32L)
  expect_identical(wc_order_codes(wc_blocks),c("00000","10000","11000","11100","11110","11111"))
})

test_that("the primitive-input map assigns fields to blocks and fails unassigned changes", {
  m<-wc_w3_assign(c("config:tariff_adjustment.enabled","config:actuals_file","survey_rows:G.NAIRU","survey_rows:R.tbill.FY2027-2036",
    "survey_values:long_run.PCE05YF05","config:constants.okun"))
  expect_identical(m$block,c("T","D","G","R","P","unassigned"))
  a<-c(`config:constants.okun`="0.6"); b<-c(`config:constants.okun`="0.7")
  w<-wc_w3(list(`00000`=a,`10000`=b,`11000`=b,`11100`=b,`11110`=b,`11111`=b),wc_blocks)
  expect_false(w$allowed[w$block=="D"])
})

test_that("an overridden survey read does not reach the solve, and the same perturbation moves an unoverridden state", {
  dead<-wc_dead_read_check("10000",ctx)
  expect_identical(dead$overridden,"G+P+R")
  expect_identical(c(dead$max_abs_change_solution,dead$max_abs_change_forcing_targets),c(0,0))
  live<-wc_dead_read_check("11111",ctx,blocks=c("G","P","R"))
  expect_gt(live$max_abs_change_forcing_targets,1e-3)
})

test_that("the productivity decay-start hook is off by default and checked", {
  start<-ctx$S$construction$rows$r56_productivity_nfb[ctx$S$construction$rows$year==2025L]
  expect_equal(start,100*(117.1635/114.6675-1),tolerance=1e-12)
  # The diagnostic's own round-trip tolerance is 1e-5; the
  # builder default stays 2e-8 and the argument is capped at 1e-5.
  diag<-wc_productivity_start_run(ctx,start,roundtrip_tolerance=1e-5)
  expect_error(wc_productivity_start_run(ctx,start,roundtrip_tolerance=1e-4),"roundtrip_tolerance")
  r56<-diag$construction$rows$r56_productivity_nfb; yrs<-diag$construction$rows$year
  lambda<-spf_productivity_half_life_decay(ctx$configs$fall$parameters)
  e<-ctx$inputs$fall$long_run$PROD10
  expect_equal(r56[yrs==2027L],e+(start-e)*exp(-lambda),tolerance=1e-12)
  expect_identical(r56[yrs==2026L],ctx$F$construction$rows$r56_productivity_nfb[yrs==2026L])
  bad<-ctx$inputs$fall; bad$productivity_decay_start<-c(1,2)
  expect_error(construct_spf(bad),"productivity_decay_start")
  bad<-ctx$inputs$fall; bad$productivity_decay_start<-2; bad$rules$productivity<-"decay"
  expect_error(construct_spf(bad),"productivity_decay_start")
})
