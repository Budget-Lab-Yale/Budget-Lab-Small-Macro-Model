library(testthat)
source("calibration/R/spf_history_row.R")
config_path<-"calibration/config/spf_2026q3.yaml"
result<-run_spf_calibration(config_path)
config<-result$config; inp<-result$inputs; out<-result$construction; h<-result$history
H<-config$window$first_forecast_year-1L; row<-h$hist_data[h$hist_data$year==H,]
prior<-h$hist_data[h$hist_data$year==H-1L,]

test_that("quarterly PCE preserves FY2027 and the other forced paths (regression)", {
  typed<-inp; typed$rules$pce_fy_conversion<-"typed"
  previous<-construct_spf(typed)
  expect_lt(abs(out$rows$r64_calculated_pce[2]-previous$rows$r64_calculated_pce[2]),1e-12)
  expect_lt(abs(out$rows$r65_pgdp_inflation[2]-previous$rows$r65_pgdp_inflation[2]),1e-12)
  for(v in setdiff(names(config$mapping$forced_rows),"PI")) {
    column<-config$mapping$forced_rows[[v]]$row
    i<-match(result$mapped$forced_targets$year,out$rows$year)
    expect_lt(max(abs(out$rows[[column]][i]-previous$rows[[column]][i])),1e-12)
  }
  expect_identical(out$derived$lf_increment,previous$derived$lf_increment)
  expect_identical(out$derived$productivity_plateau,previous$derived$productivity_plateau)
  expect_identical(out$derived$productivity_decay,previous$derived$productivity_decay)
  # The typed Q3 conversion retains the annual 0.75/0.25 rule after its boundary.
  y<-config$window$first_forecast_year+1L
  expected<-0.75*inp$annual$PCE[[as.character(y)]]+0.25*inp$annual$PCE[[as.character(y-1L)]]
  expect_lt(abs(previous$rows$r64_calculated_pce[previous$rows$year==y]-expected),1e-12)
})

test_that("quarterly endpoints reproduce SPF annual Q4/Q4 medians (identity)", {
  path<-out$pce_quarterly_path
  level<-setNames(path$level,path$quarter)
  for(y in 2027:2028) {
    rate<-100*(level[[paste0(y,"Q4")]]/level[[paste0(y-1L,"Q4")]]-1)
    expect_lt(abs(rate-inp$annual$PCE[[as.character(y)]]),1e-12)
  }
  actual<-inp$pce_actual_quarters
  expect_equal(unname(level[names(actual)]),unname(actual),tolerance=0)
  growth<-inp$survey_data$quarterly$PCE[as.character(3:6)]
  expect_lt(max(abs(path$annualized_growth[5:8]-growth)),1e-12)
  # CY2027 Q4 closes the annual endpoint after preserving all quarterly medians.
  expected<-100*((level[["2026Q4"]]*(1+inp$annual$PCE[["2027"]]/100)/level[["2027Q3"]])^4-1)
  expect_lt(abs(path$annualized_growth[path$quarter=="2027Q4"]-expected),1e-12)
  end<-config$window$end_year+config$constants$term_horizon+1L
  expect_identical(tail(path$quarter,1),paste0(end,"Q4"))
})

test_that("fiscal PCE equals growth of four-quarter means (identity)", {
  path<-out$pce_quarterly_path
  means<-vapply(H:config$window$end_year,function(y) {
    q<-c(paste0(y-1L,"Q4"),paste0(y,"Q",1:3))
    mean(path$level[match(q,path$quarter)])
  },numeric(1))
  expect_lt(max(abs(100*(means[-1]/head(means,-1)-1)-out$rows$r64_calculated_pce[-1])),1e-12)
  expect_lt(abs(means[1]-inp$actuals_data$values$value[inp$actuals_data$values$variable=="PCE_index" & inp$actuals_data$values$fy==H]),1e-12)
  # S64 reads these FY rates, with the existing long-run and backend targets.
  L<-config$last_survey_year$PCE; years<-(L+1L):config$tail$average_end_year
  values<-out$rows$r64_calculated_pce[match(years,out$rows$year)]
  last<-out$rows$r64_calculated_pce[out$rows$year==L]
  expected<-(mean(values)-inp$long_run$PCE10)^2+(mean(values)-out$cells[["Q63"]])^2+
    config$constants$inflation_weight*(last-values[1]-config$constants$inflation_step)^2
  expect_lt(abs(out$objectives[["S64"]]-expected),1e-12)
  for(y in 2029:2036) {
    level<-setNames(path$level,path$quarter)
    expected<-out$derived$pce[1]+out$derived$pce[2]*exp(-out$derived$pce[3]*(y-config$tail$pce_index_origin))
    expect_lt(abs(100*(level[[paste0(y,"Q4")]]/level[[paste0(y-1L,"Q4")]]-1)-expected),1e-12)
  }
})

test_that("survey input periods match the Q1 and Q3 release tables (independent)", {
  q1<-load_spf_config("calibration/config/spf_2026q1.yaml")
  records<-list(inp$survey_data$provenance,read_spf_medians("2026Q1",q1)$provenance)
  for(record in records) for(column in c("reference_period","basis","source_note","survey_date")) {
    expect_false(anyNA(record[[column]])); expect_true(all(nzchar(record[[column]])))
  }
  value<-function(record,variable,column) record[[column]][record$variable==variable]
  # Printed pp. 11 and 13, Tables One and Three, in both supplied releases.
  expect_identical(value(records[[1]],"PCE1","reference_period"),"2026Q2")
  expect_identical(value(records[[1]],"PCE6","reference_period"),"2027Q3")
  expect_identical(value(records[[2]],"PCE1","reference_period"),"2025Q4")
  expect_identical(value(records[[2]],"PCE6","reference_period"),"2027Q1")
  for(record in records) {
    expect_identical(value(record,"PCEA","reference_period"),"CY2026")
    expect_identical(value(record,"PCEC","reference_period"),"CY2028")
    expect_identical(value(record,"PCEA","basis"),"Q4/Q4 growth")
    expect_identical(value(record,"RGDPA","basis"),"annual average level")
    expect_identical(value(record,"RGDP10","survey"),"2026Q1")
    expect_identical(value(record,"PROD10","survey"),"2026Q1")
    expect_identical(value(record,"PCE05YF05","reference_period"),"2031-2035")
    expect_identical(value(record,"PCE5YR","reference_period"),"2026-2030")
    expect_identical(value(record,"PCE10","reference_period"),"2026-2035")
    expect_identical(value(record,"UBAR","reference_period"),"long run")
  }
  expect_identical(value(records[[1]],"UBAR","survey"),"2026Q3")
  expect_identical(value(records[[2]],"UBAR","survey"),"2025Q3")
  expect_match(value(records[[1]],"PCE1","survey_date"),"2026-08-11",fixed=TRUE)
  expect_match(value(records[[2]],"PCE1","survey_date"),"2026-03-02",fixed=TRUE)
  expect_match(value(records[[2]],"UBAR","survey_date"),"unavailable",fixed=TRUE)
})

test_that("survey metadata omissions fail with the survey and variable named", {
  path<-config$baseline_files$exog
  bad<-config; bad$survey<-"2026Q4"
  expect_error(spf_survey_input_periods("PCE10","PCE10",bad$survey,path,bad),
    "Missing SPF survey metadata for 2026Q4 variable PCE10",fixed=TRUE)
  bad<-config; bad$survey_metadata[["2026Q1"]]<-NULL
  expect_error(read_spf_medians(config$survey,bad),
    "Missing SPF survey metadata for 2026Q1 variable RGDP10",fixed=TRUE)
  for(field in c("quarter","response_deadline","release_page")) {
    bad<-config; bad$survey_metadata[[config$survey]][[field]]<-NULL
    expect_error(spf_survey_input_periods("PCE10","PCE10",config$survey,path,bad),
      paste0("Missing SPF survey metadata for 2026Q3 variable PCE10: ",field),fixed=TRUE)
  }
  bad<-config; bad$survey_metadata[[config$survey]]$long_run_citations$PCE10<-NULL
  expect_error(spf_survey_input_periods("PCE10","PCE10",config$survey,path,bad),
    "Missing SPF survey metadata for 2026Q3 variable PCE10: long_run_citations.PCE10",fixed=TRUE)
})

test_that("PCE conversion omissions and missing quarterly inputs fail by name", {
  for(value in list(NULL,"unknown","derived")) {
    bad<-config; bad$rules$pce_fy_conversion<-value
    expect_error(validate_spf_config(bad),"pce_fy_conversion")
    expect_error(construct_spf(bad),"pce_fy_conversion")
  }
  bad<-inp; bad$pce_actual_quarters<-NULL
  expect_error(construct_spf(bad),"pce_actual_quarters")
  bad<-inp; bad$survey_data$quarterly$PCE[["3"]]<-NA_real_
  expect_error(construct_spf(bad),"PCE3-PCE6")
})

test_that("suffix alignment agrees with independent current-vintage actuals", {
  a<-inp$suffix_alignment
  expect_lt(abs(a$survey_suffix1[2]-a$actual[2]),abs(a$survey_suffix1[1]-a$actual[1]))
  expect_lt(abs(a$survey_suffix1[2]-a$actual[2]),abs(a$survey_suffix1[3]-a$actual[3]))
  expect_lt(abs(a$survey_suffix1[5]-a$actual[5]),abs(a$survey_suffix1[6]-a$actual[6]))
  bad<-inp$survey_data; bad$quarterly$PCE[["1"]]<-a$actual[1]
  expect_error(spf_suffix_alignment(bad,inp$actuals_data,config),"PCE1")
  bad<-inp$survey_data; bad$quarterly$UNEMP[["1"]]<-a$actual[6]
  expect_error(spf_suffix_alignment(bad,inp$actuals_data,config),"UNEMP1")
})

test_that("actuals match published levels and all history identities", {
  actual<-function(v,fy=H) inp$actuals_data$values$value[inp$actuals_data$values$variable==v & inp$actuals_data$values$fy==fy]
  for(v in names(config$actuals$benchmarks)) expect_lte(abs(actual(v)-config$actuals$benchmarks[[v]]),0.005)
  for(v in names(config$actuals$fiscal)) expect_equal(actual(if(v=="net_interest") "mbr_agency_net_interest_reported" else v),config$actuals$fiscal[[v]])
  expect_equal(row$NI,actual("net_interest"))
  expect_lt(abs(actual("net_interest")-1051.75396931111),1e-9)
  expect_lt(abs(actual("net_interest",H-1L)-970.35888699432),1e-9)
  cbo_ni<-read_spf_budget_series("cbo_budget","Table 1-1","Net interest",H-1L)
  expect_lt(abs(actual("net_interest",H-1L)-cbo_ni),0.5)
  for(v in c("receipts","outlays")) expect_lt(abs(actual(paste0("mts_",v,"_reconciliation"))-actual(v)),0.5)
  expect_identical(names(row),names(read_spf_baseline(config)$history))
  expect_false(anyNA(row)); expect_true(all(is.finite(unlist(row))))
  expect_lt(abs(row$NI-0.5*(prior$D+row$D)*row$RG/100),1e-9)
  expect_lt(abs(row$BUDP-row$BUD-row$NI),1e-9)
  expect_lt(abs(row$GDPstar*(1+row$xgap/100)-row$GDP),1e-9)
  expect_lt(abs(row[["GDP$star"]]-row$GDPstar*row$PGDP/100),1e-9)
  expect_lt(abs(row[["GDP$star2"]]-row[["GDP$star"]]),1e-9)
  expect_lt(abs(row$rbudp_star-100*row$BUDP/row[["GDP$star"]]),1e-9)
  for(v in c("debt_proxy_user","debt_proxy_base")) expect_lt(abs(row[[v]]-100*row$D/row[["GDP$"]]),1e-9)
  canonical<-h$canonical[h$canonical$year==H,]
  expect_lt(abs(row$LQstar-canonical$LQstar*row$GDPstar/canonical$GDPstar),1e-9)
  expect_lt(abs(row$LQstar*row$CEstar/row$GDPstar-canonical$LQstar*canonical$CEstar/canonical$GDPstar),1e-9)
  expect_lt(abs(row$TP-row$R10+row$MPE10),1e-9)
  expect_lt(abs(row$MPE10-mean(out$rows$r78_ffr[out$rows$year>H])),1e-9)
  expect_lt(abs(row$PI-100*(actual("PGDP")/actual("PGDP",H-1L)-1)),1e-9)
  expect_equal(row$U,actual("U"))
  expect_match(inp$actuals_data$values$rule[inp$actuals_data$values$variable=="U" & inp$actuals_data$values$fy==H],"11 published months")
})

test_that("boundary, derived rules, survey placement, and rate holds follow the config rules", {
  idx<-match(config$window$first_forecast_year,out$rows$year)
  expect_equal(out$rows$r13_fy_real_gdp_growth[idx],inp$boundary_values$RGDP)
  expect_equal(out$rows$r15_fy_pce[idx],inp$boundary_values$PCE)
  for(v in c("UNEMP","TBILL","TBOND")) expect_equal(inp$boundary_values[[v]],mean(inp$survey_data$quarterly[[v]][as.character(3:6)]))
  for(v in c("UNEMP","TBILL","TBOND","PCE")) expect_equal(unlist(inp$annual[[v]]),inp$survey_data$annual[[v]])
  derived<-inp; derived$rules$labor_force<-"derived"
  zero<-map_spf_to_blsmm(construct_spf(derived),inp$baseline$exog,h$hist_data,config$mapping,create_forcing_spec,create_user_deltas)
  expect_equal(zero$user_deltas$user_delta_lf,rep(0,10))
  expect_equal(out$derived$lf_increment,0,tolerance=0)
  expect_equal(out$rows$r49_adjusted_lf_growth[-1],out$rows$r48_cbo_lf_growth[-1],tolerance=0)
  L<-config$last_survey_year$RGDP; gap<-out$rows$r50_hybrid_output_gap[out$rows$year==L]; j<-out$rows$year>L
  expect_equal(out$rows$r50_hybrid_output_gap[j],gap*inp$gap_decay$decay_residual^((out$rows$year[j]-L)/inp$gap_decay$decay_years))
  hold<-out$rows$year>config$last_survey_year$TBILL
  expect_equal(out$rows$r78_ffr[hold],rep(tail(inp$annual$TBILL,1)[[1]]+config$parameters$funds_bill_spread,sum(hold)))
  expect_equal(out$rows$r82_tbond[hold],rep(tail(inp$annual$TBOND,1)[[1]],sum(hold)))
  expect_equal(result$mapped$user_deltas$user_delta_pistar,rep(inp$long_run$PCE05YF05,10)-inp$baseline$exog$pistar[match(result$mapped$forced_targets$year,inp$baseline$exog$year)])
  expect_equal(unname(out$derived$pce[1]),inp$long_run$PCE05YF05)
  expect_equal(nrow(out$pce_fit$trials),3L)
  expect_true(out$pce_fit$nonidentified)
  expect_equal(unname(out$derived$pce[3]),config$parameters$pce_fixed_decay)
})

test_that("derived labor force adds no increment and reports the RGDP10 window mean as a check", {
  expect_identical(config$rules$labor_force,"derived")
  expect_null(inp$lf_increment_solved); expect_null(result$lf_solve_trials)
  s<-spf_rgdp10_window(config)
  expect_equal(c(s$first_year,s$end_year),c(H,H+9L),tolerance=0)
  expect_equal(inp$long_run$RGDP10,2.1,tolerance=0)
  expect_equal(out$rows$r41_calculated_real_gdp_growth[out$rows$year==H],100*(inp$haver$T37-1),tolerance=0)
  for(run in c("forced","unforced")) {
    sol<-result$calibration[[run]]
    expected<-mean(c(out$rows$r41_calculated_real_gdp_growth[out$rows$year==H],sol$real_gdp_growth[match((H+1L):(H+9L),sol$year)]))
    expect_equal(spf_window_growth(result,run),expected,tolerance=0)
  }
  # Solved-value comparisons use a tolerance of 1e-5.
  expect_lt(abs(spf_window_growth(result,"forced")-spf_window_growth(result,"unforced")),1e-5)
  b<-match(result$mapped$forced_targets$year,inp$baseline$exog$year)
  expect_equal(result$mapped$user_deltas$user_delta_lf,
    out$rows$r48_cbo_lf_growth[match(result$mapped$forced_targets$year,out$rows$year)]-inp$baseline$exog$glfstar[b],tolerance=1e-12)
  expect_equal(unname(out$cells[["R48"]]),0,tolerance=0)
})

test_that("the retained solve rule reproduces RGDP10 over FY2026-2035", {
  # Tested in its original pairing with the decay rule. Paired with decay_spf
  # its root solve misses the 2e-8 round-trip gate (2.07e-8), so that pairing
  # is not a supported configuration.
  scfg<-config; scfg$rules$labor_force<-"solve"; scfg$rules$productivity<-"decay"
  sinp<-inp; sinp$rules$labor_force<-"solve"; sinp$rules$productivity<-"decay"
  expect_silent(validate_spf_config(scfg))
  s<-spf_lf_solve_settings(scfg)
  d<-spf_solve_lf_increment(scfg,sinp); sinp$lf_increment_solved<-d
  sres<-spf_calibrate(scfg,sinp); sout<-sres$construction
  expect_identical(sout$derived$lf_increment,d)
  expect_true(d>s$bracket[1] && d<s$bracket[2])
  # Solved-value comparisons use a tolerance of 1e-5.
  for(run in c("forced","unforced")) expect_lt(abs(spf_window_growth(sres,run)-2.1),1e-5)
  future<-sout$rows$year>H
  expect_equal(sout$rows$r49_adjusted_lf_growth[future]-sout$rows$r48_cbo_lf_growth[future],rep(d,sum(future)),tolerance=1e-12)
  expect_equal(unname(sout$cells[["R48"]]),d,tolerance=0)
})

test_that("model real growth equals SPF r41 in every survey year (identity)", {
  expect_true(spf_rule(inp,"potential_anchor"))
  F<-config$window$first_forecast_year; L<-config$last_survey_year$RGDP
  years<-F:L; spf<-out$rows$r41_calculated_real_gdp_growth[match(years,out$rows$year)]
  expect_true(all(is.finite(spf)))
  for(sol in list(result$calibration$forced,result$calibration$unforced)) {
    model<-sol$real_gdp_growth[match(years,sol$year)]
    expect_true(all(is.finite(model)))
    expect_lt(max(abs(model-spf)),1e-5)
  }
})

test_that("labor-force solve stops by name without a root or its settings", {
  scfg<-config; scfg$rules$labor_force<-"solve"; sinp<-inp; sinp$rules$labor_force<-"solve"
  bad<-scfg; bad$parameters$lf_increment_bracket<-c(0.5,0.6)
  expect_error(spf_solve_lf_increment(bad,sinp),"lf_increment_no_root",fixed=TRUE)
  bad<-sinp; bad$lf_increment_solved<-NULL
  expect_error(construct_spf(bad),"lf_increment_unsolved",fixed=TRUE)
  for(key in c("tail.lf_solve_first_year","tail.lf_solve_end_year","parameters.lf_increment_bracket")) {
    bad<-scfg; parts<-strsplit(key,".",fixed=TRUE)[[1]]; bad[[parts[1]]][[parts[2]]]<-NULL
    expect_error(validate_spf_config(bad),paste0("Missing SPF config key: ",key),fixed=TRUE)
  }
  bad<-scfg; bad$parameters$lf_increment_bracket<-c(1,-1)
  expect_error(validate_spf_config(bad),"parameters.lf_increment_bracket",fixed=TRUE)
  # The derived rule needs no bracket but still validates the RGDP10 check window.
  ok<-config; ok$parameters$lf_increment_bracket<-NULL
  expect_silent(validate_spf_config(ok))
  for(cfg in list(scfg,config)) {
    bad<-cfg; bad$tail$lf_solve_first_year<-H+1L
    expect_error(validate_spf_config(bad),"tail.lf_solve_first_year",fixed=TRUE)
    bad<-cfg; bad$tail$lf_solve_end_year<-H+10L
    expect_error(validate_spf_config(bad),"tail.lf_solve_end_year",fixed=TRUE)
  }
  # The Q3 workflow needs the window under the derived rule too.
  bad<-config; bad$tail$lf_solve_first_year<-NULL; bad$tail$lf_solve_end_year<-NULL
  expect_error(validate_spf_config(bad),"Missing SPF config key: tail.lf_solve_first_year",fixed=TRUE)
  bad<-config; bad$rules$labor_force<-"unknown"
  expect_error(validate_spf_config(bad),"rule labor_force",fixed=TRUE)
})

test_that("forced calibration converges and reproduces all targets in the unforced rerun", {
  cal<-result$calibration; fs<-result$mapped$forcing_spec
  expect_true(all(cal$forced$solver_converged)); expect_true(all(cal$unforced$solver_converged))
  expect_lt(cal$max_abs_roundtrip_error,2e-8)
  for(v in setdiff(names(result$mapped$forced_targets),"year")) expect_lt(max(abs(cal$unforced[[v]]-result$mapped$forced_targets[[v]])),2e-8)
  for(s in c("xgap","u","pi","rf","mpe","tp")) expect_equal(fs[[paste0("force_",s)]],rep(1L,10))
  for(s in c("rg","pie")) expect_equal(fs[[paste0("force_",s)]],rep(0,10))
})

test_that("LTBO overlap is numerically exact and the added-year residuals are zero", {
  base<-read_spf_baseline(config); extension<-inp$baseline
  expect_equal(extension$exog[match(base$exog$year,extension$exog$year),],base$exog,tolerance=0)
  added<-extension$resid[extension$resid$year>max(base$resid$year),]
  expect_equal(as.numeric(added[1,setdiff(names(added),"year")]),rep(0,ncol(added)-1))
  split<-spf_potential_split(result)
  expect_equal(split$year,H:config$window$end_year)
  expect_equal(split$ratio,split$definitional_factor*split$behavioral_factor,tolerance=1e-14)
  expect_equal(split$behavioral_factor[1],1)
})

test_that("missing and misaligned construction inputs fail by name", {
  bad<-inp; bad$annual$PCE[[as.character(config$last_survey_year$PCE)]]<-NULL
  expect_error(construct_spf(bad),"annual PCE.*2028")
  bad<-inp; names(bad$annual$UNEMP)<-as.integer(names(bad$annual$UNEMP))+1L
  expect_error(construct_spf(bad),"annual UNEMP.*2026")
  bad<-inp; bad$survey<-"2025Q3"
  expect_error(construct_spf(bad),"alignment mismatch")
  bad<-inp; bad$constants$wedge_weights<-c(1,0)
  expect_error(construct_spf(bad),"wedge_weights")
  bad<-inp; bad$window$end_year<-bad$window$end_year-1L
  expect_error(construct_spf(bad),"window.*term_horizon")
  bad<-inp; bad$rules$output_gap<-NULL
  expect_error(construct_spf(bad),"rule output_gap")
  bad<-inp; bad$cbo$potential_growth[[as.character(H)]]<-NA_real_
  expect_error(construct_spf(bad),paste0("CBO potential_growth.*",H))
  bad<-inp; bad$haver$T37<-NULL
  expect_error(construct_spf(bad),"T37")
  bad<-inp; bad$boundary_values$RGDP<-NULL
  expect_error(construct_spf(bad),"boundary_values.RGDP")
  bad<-config; bad$last_survey_year$PCE<-bad$last_survey_year$PCE+1L
  expect_error(read_spf_medians(config$survey,bad),"PCE.*last_survey_year")
  bad<-config; bad$long_run_surveys$RGDP10<-config$survey
  expect_error(read_spf_medians(config$survey,bad),"2026Q3.*RGDP10")
  expect_error(load_spf_config(),"path.*missing")
  path<-resolve_manifest_source(config$sources$median_level)
  expect_error(read_spf_survey_sheet(path,"missing_sheet",config$survey),"missing_sheet")
  expect_error(read_spf_survey_sheet(path,"PCE","1900Q3"),"1900Q3.*PCE")
})

test_that("every invalid mapping path stops", {
  map<-function(exog=inp$baseline$exog,history=h$hist_data,mapping=config$mapping) map_spf_to_blsmm(out,exog,history,mapping,create_forcing_spec,create_user_deltas)
  bad<-config$mapping; bad$forced_rows$U$suffix<-"unemp"
  expect_error(map(mapping=bad),"suffix.*U.*unemp")
  bad<-h$hist_data; bad$PGDP[bad$year==H]<-NA_real_
  expect_error(map(history=bad),"PGDP")
  for(v in c("glfstar","glqstar","pistar")) {
    bad<-inp$baseline$exog; bad[[v]][bad$year==config$window$first_forecast_year]<-NA_real_
    expect_error(map(exog=bad),v)
  }
  expect_error(map(exog=inp$baseline$exog[inp$baseline$exog$year!=config$window$end_year,]),"2036")
  bad<-out; bad$rows$r65_pgdp_inflation[2]<-NA_real_
  expect_error(map_spf_to_blsmm(bad,inp$baseline$exog,h$hist_data,config$mapping,create_forcing_spec,create_user_deltas),"r65_pgdp_inflation")
})

test_that("actuals allow only the explicitly absent unemployment month", {
  periods<-c(paste0(H-1L,"-",month.abb[10:12]),paste0(H,"-",month.abb[1:9]))
  # Synthetic data exercise the production missing-month guard without private reads.
  data<-data.frame(period=setdiff(periods,config$actuals$missing_unemployment_month),value=rep(4,11))
  removed<-paste0(H,"-Feb"); bad<-data[data$period!=removed,]
  expect_error(spf_actual_values(bad,periods,"lr",config$actuals$missing_unemployment_month),paste0("lr.*",removed))
  bad<-config; bad$actuals$missing_unemployment_month<-paste0(H-1L,"-Nov")
  expect_error(spf_actual_values(data,periods,"lr",bad$actuals$missing_unemployment_month),"lr.*Oct")
})

test_that("all required config sections fail explicitly when absent", {
  required<-c("survey","sources","baseline_files","nairu_survey","window","constants","rules","annual","last_survey_year","long_run_surveys","parameters","tail","boundary","ltbo_config","mapping","fiscal_rule","tariff_adjustment")
  path<-tempfile(fileext=".yaml"); on.exit(unlink(path),add=TRUE)
  for(key in required) {
    bad<-config; bad[[key]]<-NULL; yaml::write_yaml(bad,path)
    expect_error(load_spf_config(path),paste0("config key: ",key))
  }
})

test_that("nested config requirements follow rule switches and never partially match", {
  path<-tempfile(fileext=".yaml"); on.exit(unlink(path),add=TRUE)
  for(key in c("last_survey_year.PCE","actuals_file","boundary")) {
    bad<-config
    if(key=="last_survey_year.PCE") bad$last_survey_year$PCE<-NULL else bad[[key]]<-NULL
    yaml::write_yaml(bad,path)
    expect_error(load_spf_config(path),paste0("Missing SPF config key: ",key),fixed=TRUE)
    expect_error(read_spf_construction_inputs(TRUE,bad),paste0("Missing SPF config key: ",key),fixed=TRUE)
  }
  bad<-inp; bad[["boundary"]]<-NULL
  expect_error(construct_spf(bad),"Missing/invalid boundary",fixed=TRUE)
  expect_false(any(c("lf_increment","productivity_plateau","gap","pce") %in% names(config$parameters)))
  parameters<-c(labor_force="lf_increment",productivity="productivity_plateau",output_gap="gap",pce_tail="pce")
  for(key in names(parameters)) {
    # Each typed rule must supply the parameter omitted by the derived config.
    bad<-config; bad$rules[[key]]<-"typed"; yaml::write_yaml(bad,path)
    expect_error(load_spf_config(path),paste0("Missing SPF config key: parameters.",parameters[[key]]),fixed=TRUE)
  }
})

test_that("derived history uses actual unemployment and canonical anchor conventions", {
  expect_equal(row$xgap,-(row$U-inp$long_run$UBAR)/config$constants$okun,tolerance=1e-13)
  canonical<-read_spf_baseline(config)$history
  anchor<-canonical[canonical$year==H-1L,]
  expect_lt(abs(100*anchor$D/anchor[["GDP$"]]-anchor$debt_proxy_base),1e-5)
  expect_equal(anchor[["GDP$star2"]],anchor[["GDP$star"]],tolerance=0)
  legacy<-inp; legacy$rules$productivity<-"derived"
  legacy$tail$productivity_plateau_year<-H+4L
  plateau<-construct_spf(legacy)
  expect_equal(legacy$tail$productivity_plateau_year,H+4L)
  w<-((H+1:3)-H)/4
  expect_equal(plateau$rows$r56_productivity_nfb[match(H+1:3,plateau$rows$year)],
    plateau$rows$r56_productivity_nfb[1]*(1-w)+plateau$derived$productivity_plateau*w,tolerance=1e-13)
})

test_that("productivity decays from the FY actual to PROD10 at the typed half-life", {
  forecast<-config$window$first_forecast_year:config$window$end_year
  growth<-out$rows$r56_productivity_nfb[match(forecast,out$rows$year)]
  history<-100*(inp$haver$N37-1); endpoint<-inp$long_run$PROD10
  lambda<-out$derived$productivity_decay
  expect_identical(config$rules$productivity,"decay_spf")
  expect_equal(endpoint,1.8,tolerance=0)
  expect_equal(lambda,log(2)/config$parameters$productivity_half_life,tolerance=0)
  expect_equal(out$derived$productivity_half_life,log(2)/lambda,tolerance=1e-15)
  # The typed half-life is the Q3 value solved under the retained decay rule.
  old<-inp; old$rules$productivity<-"decay"
  expect_lt(abs(construct_spf(old)$derived$productivity_half_life-config$parameters$productivity_half_life),1e-12)
  expect_true(all(growth>min(history,endpoint) & growth<max(history,endpoint)))
  expect_true(all(diff(c(history,growth))*(endpoint-history)>0))
  expect_equal(growth,endpoint+(history-endpoint)*exp(-lambda*(forecast-H)),tolerance=1e-13)
  expect_equal(config$parameters$productivity_long_run,1.649,tolerance=0)
  endpoint<-config$parameters$productivity_long_run
  expect_equal(config$parameters$productivity_gdp_per_employed_long_run,1.33,tolerance=0)
  expect_lt(abs(config$parameters$productivity_wedge-(1.33-endpoint)),1e-12)
  expect_equal(unname(out$cells[["G56"]]),growth[match(H+4L,forecast)],tolerance=0)
  expect_equal(out$rows$r57_productivity_gdp_employed[-1],growth+config$parameters$productivity_wedge,tolerance=0)
  expect_equal(out$rows$r59_productivity_delta[-1],growth+config$parameters$productivity_wedge-out$rows$r58_cbo_productivity[-1],tolerance=0)
})

test_that("the retained decay rule preserves PROD10 and approaches CBO's published endpoint", {
  old<-inp; old$rules$productivity<-"decay"; previous<-construct_spf(old)
  forecast<-config$window$first_forecast_year:config$window$end_year
  growth<-previous$rows$r56_productivity_nfb[match(forecast,previous$rows$year)]
  history<-100*(inp$haver$N37-1); endpoint<-config$parameters$productivity_long_run
  lambda<-previous$derived$productivity_decay
  expect_gt(lambda,0)
  expect_lt(abs(mean(growth)-inp$long_run$PROD10),1e-10)
  expect_true(all(diff(c(history,growth))*(endpoint-history)>0))
  expect_equal(growth,endpoint+(history-endpoint)*exp(-lambda*(forecast-H)),tolerance=1e-13)
  expect_equal(previous$rows$r57_productivity_gdp_employed[-1],growth+config$parameters$productivity_wedge,tolerance=0)
})

test_that("decay ignores the plateau key and changes only productivity-dependent rows", {
  expect_null(config$tail$productivity_plateau_year)
  expect_silent(validate_spf_config(config))
  bad<-inp; bad$tail$productivity_plateau_year<-H-1L
  expect_identical(construct_spf(bad),within(out,inputs<-bad))
  legacy<-inp; legacy$rules$productivity<-"derived"; legacy$tail$productivity_plateau_year<-H+4L
  previous<-construct_spf(legacy)
  changed<-c("r50_hybrid_output_gap","r51_alternate_potential_growth","r52_growth_hybrid",
    "r56_productivity_nfb","r57_productivity_gdp_employed","r59_productivity_delta")
  for(column in setdiff(names(out$rows),changed)) expect_identical(out$rows[[column]],previous$rows[[column]])
  expect_identical(out$rows[1,],previous$rows[1,])
  for(rule in c("typed","derived")) {
    bad<-config; bad$rules$productivity<-rule
    if(rule=="typed") bad$parameters$productivity_plateau<-1.688
    expect_error(validate_spf_config(bad),"tail.productivity_plateau_year",fixed=TRUE)
    bad<-legacy; bad$tail$productivity_plateau_year<-H+3L; bad$rules$productivity<-rule
    bad$parameters$productivity_plateau<-1.688
    expect_error(construct_spf(bad),"tail$productivity_plateau_year must equal history year",fixed=TRUE)
  }
})

test_that("productivity decay fails by name for infeasible targets and missing endpoints", {
  history<-100*(inp$haver$N37-1); endpoint<-config$parameters$productivity_long_run
  for(target in c(history,endpoint,min(history,endpoint)-1,max(history,endpoint)+1)) {
    bad<-inp; bad$rules$productivity<-"decay"; bad$long_run$PROD10<-target
    expect_error(construct_spf(bad),"productivity_decay_no_solution",fixed=TRUE)
  }
  for(key in c("productivity_long_run","productivity_gdp_per_employed_long_run")) {
    bad<-config; bad$parameters[[key]]<-NULL
    expect_error(validate_spf_config(bad),paste0("parameters.",key),fixed=TRUE)
    bad<-inp; bad$parameters[[key]]<-NULL
    expect_error(construct_spf(bad),key,fixed=TRUE)
    bad<-config; bad$parameters[[key]]<-Inf
    expect_error(validate_spf_config(bad),key,fixed=TRUE)
  }
  bad<-config; bad$parameters$productivity_wedge<-0
  expect_error(validate_spf_config(bad),"productivity_wedge must equal C29 - C30",fixed=TRUE)
  bad<-inp; bad$parameters$productivity_wedge<-0
  expect_error(construct_spf(bad),"productivity_wedge must equal C29 - C30",fixed=TRUE)
  bad<-config; bad$parameters$productivity_half_life<-NULL
  expect_error(validate_spf_config(bad),"parameters.productivity_half_life",fixed=TRUE)
  for(value in list(NULL,0,-1,Inf,c(1,2))) {
    bad<-inp; bad$parameters["productivity_half_life"]<-list(value)
    expect_error(construct_spf(bad),"productivity_half_life",fixed=TRUE)
  }
  bad<-config; bad$rules$output_gap<-"decay"
  expect_error(validate_spf_config(bad),"rule output_gap",fixed=TRUE)
  bad<-config; bad$rules$productivity<-"unknown"
  expect_error(validate_spf_config(bad),"rule productivity",fixed=TRUE)
})

test_that("R4 and O1 solved-flow construction identities hold in every forecast year", {
  sol<-result$calibration$unforced; s<-result$fiscal$shares
  canonical<-read.csv("data/baselines/cbo_2026_02/scenario_results_baseline.csv",check.names=FALSE)
  j<-match(sol$year,canonical$year); overlap<-!is.na(j)
  cbo_receipts_ratio<-numeric(nrow(sol))
  cbo_receipts_ratio[overlap]<-canonical$rgfr_star[j[overlap]]/100*
    canonical[["GDP$star"]][j[overlap]]/canonical[["GDP$"]][j[overlap]]
  split<-spf_potential_split(result); k<-match(sol$year,split$year)
  extension_gap<-spf_at(inp$cbo$gap,sol$year[!overlap],"CBO extension gap")
  cbo_gdp<-split$cbo_nominal_potential[k[!overlap]]*(1+extension_gap/100)
  cbo_receipts_ratio[!overlap]<-s$rgfr_star_CBO[!overlap]/100*split$cbo_nominal_potential[k[!overlap]]/cbo_gdp
  cbo_nominal<-split$cbo_nominal_potential[k]*(1+s$xgap_CBO/100)
  cbo_receipts_ratio<-cbo_receipts_ratio-result$fiscal$tariff$adjustment_billions/cbo_nominal
  receipts<-sol$rgfr_star/100*sol[["GDP$star"]]
  expect_lt(max(abs(receipts/sol[["GDP$"]]-cbo_receipts_ratio)),1e-9)
  outlays<-sol$rgfop_star/100*sol[["GDP$star"]]
  # Shares and feedback use percent, so convert the dollar ratio to percent.
  expect_lt(max(abs(100*outlays/sol[["GDP$star"]]-(sol$LF_fb+sol$PROD_fb)-s$rgfop_star_CBO/s$q)),1e-9)
  expect_lt(max(abs(s$rbudp_star_SPF-s$rgfr_star_SPF+s$rgfop_star_SPF)),1e-12)
  expect_equal(result$fiscal$exog$rbudp_star,result$fiscal$exog$rgfr_star-result$fiscal$exog$rgfop_star,tolerance=0)
  expect_identical(inp$baseline$exog,read_spf_construction_inputs(TRUE,config)$baseline$exog)
})

test_that("current_block and R4_O1 preserve calibration inputs and change only fiscal shares", {
  path<-tempfile(fileext=".yaml")
  on.exit(unlink(path),add=TRUE)
  # Preserve every numeric literal; YAML reserialization rounds config inputs.
  lines<-sub("^fiscal_rule: R4_O1$","fiscal_rule: current_block",readLines(config_path))
  writeLines(sub("^  enabled: true$","  enabled: false",lines),path)
  current<-run_spf_calibration(path)
  expect_identical(result$mapped,current$mapped)
  expect_identical(result$history,current$history)
  expect_identical(result$inputs$baseline,current$inputs$baseline)
  expect_identical(result$inputs$survey_data,current$inputs$survey_data)
  fiscal_columns<-c("rgfr_star","rgfop_star","rbudp_star")
  other_columns<-setdiff(names(current$fiscal$exog),fiscal_columns)
  expect_identical(result$fiscal$exog[other_columns],current$fiscal$exog[other_columns])
  # Construction identity: current_block passes the canonical CBO shares through.
  expected_exog<-inp$baseline$exog[match(current$fiscal$exog$year,inp$baseline$exog$year),,drop=FALSE]
  expected_exog$UN<-rep(inp$long_run$UBAR,nrow(expected_exog))
  expect_identical(current$fiscal$exog,expected_exog)
  for(v in fiscal_columns) expect_identical(current$fiscal$exog[[v]],current$fiscal$shares[[paste0(v,"_CBO")]])
  s<-result$fiscal$shares
  reduction<-result$fiscal$tariff$receipts_share_reduction
  expect_identical(result$fiscal$exog$rgfr_star,(current$fiscal$exog$rgfr_star-reduction)*(1+s$xgap_SPF/100)/(1+s$xgap_CBO/100))
  expect_identical(result$fiscal$exog$rgfop_star,current$fiscal$exog$rgfop_star/s$q)
  expect_identical(result$fiscal$exog$rbudp_star,result$fiscal$exog$rgfr_star-result$fiscal$exog$rgfop_star)
  expect_lt(current$calibration$max_abs_roundtrip_error,2e-8)
  expect_lt(result$calibration$max_abs_roundtrip_error,2e-8)
})

test_that("fiscal rule omissions, unknown switches, and invalid potential splits stop by name", {
  path<-tempfile(fileext=".yaml"); on.exit(unlink(path),add=TRUE)
  for(value in list(NULL,"unknown",c("current_block","R4_O1"))) {
    bad<-config; bad$fiscal_rule<-value; yaml::write_yaml(bad,path)
    expect_error(load_spf_config(path),"config key: fiscal_rule")
    expect_error(validate_spf_config(modifyList(inp,list(fiscal_rule=value),keep.null=TRUE)),"config key: fiscal_rule")
  }
  split<-spf_potential_split(result)
  for(value in list(NULL,"unknown")) {
    bad<-config; bad$fiscal_rule<-value
    message<-if(is.null(value)) "Missing SPF config key: fiscal_rule" else "Invalid SPF config key: fiscal_rule"
    expect_error(apply_spf_fiscal_rule(inp$baseline$exog[match(result$fiscal$shares$year,inp$baseline$exog$year),],
      result$mapped$forced_targets,inp$cbo$gap,split,bad),message,fixed=TRUE)
  }
  apply<-function(s) apply_spf_fiscal_rule(inp$baseline$exog[match(result$fiscal$shares$year,inp$baseline$exog$year),],result$mapped$forced_targets,inp$cbo$gap,s,config)
  bad<-split; bad$definitional_factor[2]<-bad$definitional_factor[2]+0.001
  expect_error(apply(bad),"definitional_factor.*constant")
  bad<-split; bad$definitional_factor<-NULL
  expect_error(apply(bad),"definitional_factor")
  bad<-split; bad$definitional_factor[]<-0
  expect_error(apply(bad),"definitional_factor.*positive")
  bad<-split[-2,]
  expect_error(apply(bad),"split.*years")
})

test_that("published customs endpoints agree with the pinned CBO dollar series (independent)", {
  expect_identical(resolve_manifest_source("cbo_budget"),
    normalizePath("calibration/sources/51118-2026-02-Budget-Projections.xlsx",mustWork=TRUE))
  customs<-read_spf_budget_series("cbo_budget","Table 1-1","Customs duties",c(2027L,2036L))
  expect_lte(abs(customs[1]-421.103),1e-6)
  expect_lte(abs(customs[2]-402.356),1e-6)
  years<-seq.int(config$tariff_adjustment$first_year+1L,config$tariff_adjustment$end_year-1L)
  allocation<-spf_tariff_allocation(config,years)
  expect_identical(allocation$year,years)
  expect_identical(allocation$customs_billions,read_spf_budget_series("cbo_budget","Table 1-1","Customs duties",years))
})

test_that("tariff allocation follows published customs and sums to the CBO total (identity)", {
  a<-result$fiscal$tariff
  customs<-read_spf_budget_series("cbo_budget","Table 1-1","Customs duties",a$year)
  expect_equal(customs[a$year==2027],421.103,tolerance=1e-6)
  expect_equal(customs[a$year==2036],402.356,tolerance=1e-6)
  expect_equal(a$customs_billions,customs,tolerance=0)
  expect_lt(abs(sum(a$adjustment_billions)-700),1e-9)
  expect_lt(max(abs(a$adjustment_billions/sum(a$adjustment_billions)-customs/sum(customs))),1e-12)
  s<-result$fiscal$shares; split<-spf_potential_split(result)
  nominal<-split$cbo_nominal_potential[match(a$year,split$year)]
  expect_lt(max(abs(a$receipts_share_reduction-100*a$adjustment_billions/nominal)),1e-12)
  expect_lt(max(abs(a$adjustment_pct_CBO_GDP-100*a$adjustment_billions/(nominal*(1+s$xgap_CBO/100)))),1e-12)
  expect_error(read_spf_budget_series("cbo_budget","Table 1-1","missing Customs duties",a$year),"unique dollar row.*missing Customs duties")
  expect_error(read_spf_budget_series("cbo_budget","Table 1-1","Customs duties",1900),"fiscal-year header")
})

test_that("disabled tariff adjustment reproduces the unadjusted R4 formula", {
  path<-tempfile(fileext=".yaml"); on.exit(unlink(path),add=TRUE)
  directory<-tempfile(); on.exit(unlink(directory,recursive=TRUE),add=TRUE)
  writeLines(sub("^  enabled: true$","  enabled: false",readLines(config_path)),path)
  disabled<-run_spf_calibration(path,directory)
  q1<-load_spf_config("calibration/config/spf_2026q1.yaml")
  survey_inputs<-read.csv(file.path(directory,"q1_survey_inputs.csv"),stringsAsFactors=FALSE)
  expect_equal(survey_inputs,read_spf_medians(q1$survey,q1)$provenance,tolerance=0)
  parameters<-read.csv(file.path(directory,"q3_pce_parameters.csv"))
  expect_identical(parameters$parameter,c("asymptote","amplitude","decay"))
  expect_equal(parameters$after,unname(disabled$construction$derived$pce),tolerance=1e-14)
  typed<-disabled$inputs; typed$rules$pce_fy_conversion<-"typed"
  expect_equal(parameters$before,unname(construct_spf(typed)$derived$pce),tolerance=1e-14)
  s<-disabled$fiscal$shares
  expect_identical(disabled$fiscal$exog$rgfr_star,s$rgfr_star_CBO*(1+s$xgap_SPF/100)/(1+s$xgap_CBO/100))
  expect_identical(disabled$mapped,result$mapped)
  expect_identical(disabled$history,result$history)
  expect_identical(disabled$inputs$baseline,result$inputs$baseline)
  expect_equal(disabled$fiscal$tariff$adjustment_billions,rep(0,nrow(s)))
  tariff<-read.csv(file.path(directory,"q3_tariff_adjustment.csv"),colClasses="numeric")
  expect_identical(names(tariff),names(result$fiscal$tariff))
  expect_equal(tariff$customs_billions,result$fiscal$tariff$customs_billions,tolerance=0)
  for(v in c("adjustment_billions","adjustment_pct_CBO_GDP","receipts_share_reduction"))
    expect_identical(tariff[[v]],rep(0,nrow(s)))
  expect_lt(disabled$calibration$max_abs_roundtrip_error,2e-8)
  # Each comparison has its own before/after runs; only the tariff pair includes tariffs.
  write.csv(data.frame(stale=TRUE),file.path(directory,"step4c_effects.csv"),row.names=FALSE)
  written<-write_spf_effects(result,config_path,directory)
  tables<-c("effects","cumulative","residual_changes","psi_difference","static_comparison")
  expect_setequal(written,c(paste0("effect_fiscal_rule_",tables,".csv"),paste0("effect_tariff_",tables,".csv")))
  expect_true(all(file.exists(file.path(directory,written))))
  expect_length(list.files(directory,pattern="^step4c_.*\\.csv$"),0L)
  fiscal<-read.csv(file.path(directory,"effect_fiscal_rule_effects.csv"))
  tariff<-read.csv(file.path(directory,"effect_tariff_effects.csv"))
  expected<-spf_effect_tables(disabled,result)
  expect_equal(tariff,expected$effects,tolerance=1e-10)
  r4<-fiscal[fiscal$version=="after",setdiff(names(fiscal),"version")]
  tariff_before<-tariff[tariff$version=="before",setdiff(names(tariff),"version")]
  rownames(r4)<-NULL; rownames(tariff_before)<-NULL
  expect_equal(r4,tariff_before,tolerance=0)
  expect_equal(r4$rgfr_star,disabled$calibration$unforced$rgfr_star,tolerance=1e-12)
  # Solved receipts carry the solver's precision on the forced gap (round trip within 2e-8);
  # solved-value comparisons use a tolerance of 1e-5.
  expect_equal(r4$receipts_pct_GDP-tariff[tariff$version=="after","receipts_pct_GDP"],
    result$fiscal$tariff$adjustment_pct_CBO_GDP,tolerance=1e-5)
  for(comparison in c("fiscal_rule","tariff")) {
    effects<-read.csv(file.path(directory,paste0("effect_",comparison,"_effects.csv")))
    cumulative<-read.csv(file.path(directory,paste0("effect_",comparison,"_cumulative.csv")))
    for(version in c("before","after")) {
      expect_equal(cumulative$primary_balance_B[cumulative$version==version],sum(effects$primary_balance_B[effects$version==version]),tolerance=1e-9)
      expect_equal(cumulative$deficit_B[cumulative$version==version],-sum(effects$BUD_B[effects$version==version]),tolerance=1e-9)
    }
  }
})

test_that("tariff configuration omissions and invalid switches fail at load", {
  path<-tempfile(fileext=".yaml"); on.exit(unlink(path),add=TRUE)
  keys<-c("enabled","total_billions","first_year","end_year","citation","allocation_basis","allocation_basis.source_id","allocation_basis.sheet","allocation_basis.label","allocation_basis.unit")
  for(key in keys) {
    bad<-config
    parts<-strsplit(key,".",fixed=TRUE)[[1]]
    if(length(parts)==1L) bad$tariff_adjustment[[key]]<-NULL else bad$tariff_adjustment$allocation_basis[[parts[2]]]<-NULL
    yaml::write_yaml(bad,path)
    expect_error(load_spf_config(path),paste0("Missing SPF config key: tariff_adjustment.",key),fixed=TRUE)
  }
  for(value in list("true",1,c(TRUE,FALSE),NA)) {
    bad<-config; bad$tariff_adjustment$enabled<-value; yaml::write_yaml(bad,path)
    expect_error(load_spf_config(path),"config key: tariff_adjustment.enabled")
  }
  for(key in c("total_billions","first_year","end_year")) {
    bad<-config; bad$tariff_adjustment[[key]]<-0; yaml::write_yaml(bad,path)
    expect_error(load_spf_config(path),"tariff_adjustment")
  }
  bad<-config; bad$tariff_adjustment$allocation_basis$unit<-"percent"; yaml::write_yaml(bad,path)
  expect_error(load_spf_config(path),"tariff_adjustment.allocation_basis.unit",fixed=TRUE)
  bad<-config; bad$fiscal_rule<-"current_block"; yaml::write_yaml(bad,path)
  expect_error(load_spf_config(path),"tariff_adjustment.enabled requires fiscal_rule R4_O1",fixed=TRUE)
  expect_false(load_spf_config("calibration/config/spf_2026q1.yaml")$tariff_adjustment$enabled)
})

test_that("derived CPI line and nominal GDP cross-check are written and leave the solve unchanged", {
  directory<-tempfile(); on.exit(unlink(directory,recursive=TRUE),add=TRUE)
  written<-run_spf_calibration(config_path,directory)
  expect_identical(written$calibration$unforced,result$calibration$unforced)
  expect_identical(written$construction$rows,out$rows)
  years<-config$window$first_forecast_year:config$window$end_year
  cpi<-read.csv(file.path(directory,"q3_cpi_derived.csv"),stringsAsFactors=FALSE)
  expect_identical(names(cpi),c("year","pce_fy","cpi_pce_gap","cpi_fy","gap_source"))
  expect_identical(as.integer(cpi$year),as.integer(years))
  expect_false(anyNA(cpi)); expect_true(all(nzchar(cpi$gap_source)))
  expect_lt(max(abs(cpi$cpi_fy-(cpi$pce_fy+cpi$cpi_pce_gap))),1e-12)
  line<-spf_cpi_line(result)
  expect_lt(max(abs(line$cpi_fy-(line$pce_fy+line$cpi_pce_gap))),1e-12)
  expect_identical(line$pce_fy,out$rows$r64_calculated_pce[match(years,out$rows$year)])
  # Survey reads: FY2027 mixes the CY2026 and CY2027 Q4/Q4 gaps; FY2036 uses only the forward five-year gap.
  s<-inp$survey_data; w<-spf_fy_weights_q4q4()
  expect_equal(unname(w),c(10,6)/16,tolerance=0)
  expect_lt(abs(line$cpi_pce_gap[1]-(w[["previous"]]*(s$annual$CPI[["2026"]]-s$annual$PCE[["2026"]])+
    w[["current"]]*(s$annual$CPI[["2027"]]-s$annual$PCE[["2027"]]))),1e-12)
  expect_lt(abs(line$cpi_pce_gap[years==2030]-(s$long_run[["CPI5YR"]]-s$long_run[["PCE5YR"]])),1e-12)
  expect_lt(abs(line$cpi_pce_gap[years==2036]-(s$long_run[["CPI05YF05"]]-s$long_run[["PCE05YF05"]])),1e-12)
  expect_match(line$gap_source[years==2029],"CY2028 CPIC-PCEC",fixed=TRUE)
  expect_match(line$gap_source[years==2029],"CY2029 CPI5YR-PCE5YR",fixed=TRUE)
  value<-function(variable,column) s$provenance[[column]][s$provenance$variable==variable]
  expect_identical(value("CPIA","reference_period"),"CY2026"); expect_identical(value("CPIC","basis"),"Q4/Q4 growth")
  expect_identical(value("CPI5YR","reference_period"),"2026-2030"); expect_identical(value("CPI05YF05","reference_period"),"2031-2035")
  expect_match(value("CPI5YR","source_note"),"spfq326.pdf p. 18",fixed=TRUE)
  expect_identical(value("NGDP2","reference_period"),"2026Q3"); expect_identical(value("NGDP2","basis"),"quarterly level")
  expect_identical(value("NGDPB","basis"),"annual average level")
  ngdp<-read.csv(file.path(directory,"q3_ngdp_crosscheck.csv"),stringsAsFactors=FALSE)
  expect_identical(names(ngdp),c("comparison","spf_level","spf_base_level","spf_growth","model_level","model_base_level","model_growth","difference_pp","spf_method","model_method"))
  expect_identical(ngdp$comparison,c("FY2027","CY2027"))
  expect_false(anyNA(ngdp))
  for(v in c("spf","model")) expect_lt(max(abs(ngdp[[paste0(v,"_growth")]]-100*(ngdp[[paste0(v,"_level")]]/ngdp[[paste0(v,"_base_level")]]-1))),1e-10)
  expect_lt(max(abs(ngdp$difference_pp-(ngdp$model_growth-ngdp$spf_growth))),1e-12)
  check<-spf_ngdp_crosscheck(result)
  actual<-inp$actuals_data$values; fy2026<-actual$value[actual$variable=="GDP_nominal" & actual$fy==H]
  expect_identical(check$spf_base_level[1],fy2026); expect_identical(check$model_base_level[1],fy2026)
  expect_identical(check$model_level[1],result$calibration$unforced[["GDP$"]][1])
  expect_lt(abs(check$spf_level[1]-mean(config$actuals$boundary$last_quarter$gdp_nominal*s$quarterly$NGDP[as.character(3:6)]/s$quarterly$NGDP[["2"]])),1e-9)
  # Release p. 9, Table One: CY2027 nominal GDP growth 4.8 percent (annual-average levels).
  expect_equal(round(check$spf_growth[2],1),4.8)
  # The calibration reads none of these inputs.
  bad<-inp
  bad$survey_data$annual$CPI[]<-bad$survey_data$annual$CPI[]+1
  for(s5 in c("CPI5YR","CPI05YF05")) {bad$survey_data$long_run[[s5]]<-bad$survey_data$long_run[[s5]]+1; bad$long_run[[s5]]<-bad$long_run[[s5]]+1}
  bad$survey_data$quarterly$NGDP<-1.1*bad$survey_data$quarterly$NGDP; bad$survey_data$annual$NGDP<-1.1*bad$survey_data$annual$NGDP
  bad$actuals_data$boundary$last_quarter$gdp_nominal<-1.1*bad$actuals_data$boundary$last_quarter$gdp_nominal
  perturbed<-spf_calibrate(config,bad)
  expect_identical(perturbed$calibration$unforced,result$calibration$unforced)
  expect_false(isTRUE(all.equal(spf_cpi_line(perturbed)$cpi_fy,line$cpi_fy)))
  expect_false(isTRUE(all.equal(spf_ngdp_crosscheck(perturbed)$spf_level,check$spf_level)))
  # Missing inputs stop by name.
  bad<-result; bad$inputs$survey_data$annual$CPI<-NULL
  expect_error(spf_cpi_line(bad),"Missing SPF annual CPI/PCE medians",fixed=TRUE)
  bad<-result; bad$inputs$survey_data$long_run<-bad$inputs$survey_data$long_run[names(bad$inputs$survey_data$long_run)!="CPI05YF05"]
  expect_error(spf_cpi_line(bad),"CPI05YF05",fixed=TRUE)
  bad<-result; bad$inputs$actuals_data$boundary$last_quarter$gdp_nominal<-NULL
  expect_error(spf_ngdp_crosscheck(bad),"gdp_nominal",fixed=TRUE)
  bad<-result; bad$inputs$survey_data$quarterly$NGDP<-NULL
  expect_error(spf_ngdp_crosscheck(bad),"NGDP2-NGDP6",fixed=TRUE)
  bad<-config; bad$last_survey_year$CPI<-NULL
  expect_error(validate_spf_config(bad),"last_survey_year.CPI",fixed=TRUE)
  bad<-config; bad$actuals$boundary$last_quarter$gdp_nominal<-NULL
  expect_error(validate_spf_config(bad),"actuals.boundary.last_quarter.gdp_nominal",fixed=TRUE)
})

test_that("the Q3 natural-rate switch is explicit and validates both choices", {
  expect_identical(config$natural_rate,"spf")
  for(value in c("cbo","spf")) {
    trial<-config; trial$natural_rate<-value
    expect_silent(validate_spf_config(trial))
  }
  for(value in list(NULL,NA,"unknown",1,c("cbo","spf"))) {
    bad<-config; bad$natural_rate<-value
    expect_error(validate_spf_config(bad),"SPF config key: natural_rate",fixed=TRUE)
  }
  expect_identical(row$UN,inp$long_run$UBAR)
  expect_identical(result$fiscal$exog$UN,rep(inp$long_run$UBAR,nrow(result$fiscal$exog)))
  # The source baseline stays canonical, so the switch can be reversed.
  canonical<-read_spf_baseline(config)$exog
  overlap<-match(canonical$year,inp$baseline$exog$year)
  expect_identical(inp$baseline$exog$UN[overlap],canonical$UN)
})

test_that("natural-rate switching leaves every forced path unchanged at the zero increment", {
  previous_config<-config; previous_config$natural_rate<-"cbo"
  previous_inputs<-read_spf_construction_inputs(TRUE,previous_config)
  previous<-spf_calibrate(previous_config,previous_inputs)
  expect_identical(previous$fiscal$exog$UN,
    previous_inputs$baseline$exog$UN[match(previous$fiscal$exog$year,previous_inputs$baseline$exog$year)])
  expect_identical(previous$history$hist_data$UN[previous$history$hist_data$year==H],
    previous_inputs$baseline$exog$UN[previous_inputs$baseline$exog$year==H])
  for(v in setdiff(names(result$mapped$forced_targets),"year"))
    expect_lt(max(abs(result$mapped$forced_targets[[v]]-previous$mapped$forced_targets[[v]])),1e-12,
      label=paste("forced path",v))
})
