library(testthat)
source("calibration/R/spf_rate_analysis.R")
source("calibration/R/pgpf_tables.R")
result<-run_spf_calibration("calibration/config/spf_2026q3.yaml")
package<-build_spf_baseline_package(result)

test_that("a no-delta scenario reproduces calibrated paths and fiscal quantities", {
  # The suite's scenario check uses three periods; the builder also checks
  # the full window when it creates a package.
  run<-spf_package_scenario(package,list(id="reproduction",n_periods=3L))
  expect_true(all(run$solver_converged))
  expect_false(attr(run,"solver_summary")$forcing_active)
  expect_false(attr(run,"solver_summary")$user_deltas_active)
  gate<-spf_package_comparison(head(result$calibration$unforced,3L),run)
  for(i in seq_len(nrow(gate))) {
    error<-if(gate$comparison[i]=="absolute") gate$max_abs_difference[i] else gate$max_relative_difference[i]
    expect_lt(error,gate$tolerance[i],label=gate$variable[i])
  }
  expect_lt(package$calibration$max_abs_roundtrip_error,2e-8)
})

test_that("folding preserves channels and resets the feedback reference", {
  original<-result$calibration$unforced; baseline<-package$solution
  for(v in c("gstar","GDPstar","rfstar","rbar10","debt_proxy_user"))
    expect_lt(max(abs(original[[v]]-baseline[[v]])),1e-8,label=v)
  expect_lt(max(abs(baseline$debt_proxy_user-baseline$debt_proxy_base)),1e-10)
  expect_equal(baseline$LF_fb,rep(0,nrow(baseline)),tolerance=0)
  expect_equal(baseline$PROD_fb,rep(0,nrow(baseline)),tolerance=0)
  expect_identical(package$hist_data,result$mapped$hist_data)
  # A fresh LF scenario starts its accumulated spending feedback at zero.
  shock<-spf_package_scenario(package,list(id="new_lf",n_periods=3L,
    user_deltas=list(user_delta_lf=rep(0.1,3L))))
  source("model/v1_8/parameters.R",local=TRUE)
  p<-create_parameters_v1_8()
  expect_equal(shock$LF_fb,0.1*p$psi_1*seq_len(3L),tolerance=1e-12)
  expect_equal(shock$PROD_fb,rep(0,3L),tolerance=0)
  expect_equal(shock$rgfop_star-head(baseline$rgfop_star,3L),shock$LF_fb,tolerance=1e-12)
  expect_gt(max(abs(shock$rfstar-head(baseline$rfstar,3L))),0)
  bad<-result; bad$fiscal$exog$RG_base<-NULL
  expect_error(build_spf_baseline_package(bad),"calibration exog: RG_base",fixed=TRUE)
  bad<-result; i<-which(bad$mapped$hist_data$year==min(baseline$year)-1L)
  bad$mapped$hist_data$debt_proxy_base[i]<-bad$mapped$hist_data$debt_proxy_base[i]+1
  expect_error(build_spf_baseline_package(bad),"unequal history debt-proxy anchors",fixed=TRUE)
})

test_that("package CSVs can be read back and run without deltas or forcing", {
  directory<-tempfile(); on.exit(unlink(directory,recursive=TRUE),add=TRUE)
  built<-build_spf_baseline_package(result,directory)
  loaded<-lapply(c("baseline_exog","baseline_resid","hist_data"),function(v)
    read.csv(file.path(directory,paste0(v,".csv")),check.names=FALSE))
  names(loaded)<-c("baseline_exog","baseline_resid","hist_data")
  run<-spf_package_scenario(loaded,list(id="csv_package",n_periods=3L))
  gate<-spf_package_comparison(head(result$calibration$unforced,3L),run)
  expect_true(all(ifelse(gate$comparison=="absolute",gate$max_abs_difference,gate$max_relative_difference)<gate$tolerance))
  provenance<-read.csv(file.path(directory,"package_provenance.csv"))
  expect_setequal(provenance$column,names(built$baseline_exog))
  expect_true(all(nzchar(provenance$rule) & nzchar(provenance$source)))
})

test_that("a new productivity delta has the same incremental effects with and without packaging", {
  # Shock minus no-shock on the package must equal the same delta added to
  # the Q3 user deltas on the unpackaged calibration inputs. A lost or
  # double-counted folded channel (debt proxy, neutral rate) breaks this.
  # The full window is used because the three-period RG increment (about
  # 2e-5) is too small to test against the 1e-5 tolerance.
  n<-nrow(result$fiscal$exog); delta<-rep(0.1,n)
  q3<-lapply(result$mapped$user_deltas,function(x) head(x,n))
  expect_true("user_delta_prod" %in% names(q3))
  unpackaged<-function(deltas) run_scenario(list(id="unpackaged",n_periods=n,
    baseline_exog=result$fiscal$exog,baseline_resid=result$calibration$calibrated_resid,
    hist_data=result$mapped$hist_data,user_deltas=deltas))
  shocked<-q3; shocked$user_delta_prod<-shocked$user_delta_prod+delta
  u0<-unpackaged(q3); u1<-unpackaged(shocked)
  p0<-spf_package_scenario(package,list(id="package_base",n_periods=n))
  p1<-spf_package_scenario(package,list(id="package_prod",n_periods=n,user_deltas=list(user_delta_prod=delta)))
  for(run in list(u0,u1,p0,p1)) expect_true(all(run$solver_converged))
  for(v in c("RG","NI","D_pct_GDP","rfstar")) {
    expect_gt(max(abs(u1[[v]]-u0[[v]])),0,label=paste("unpackaged increment",v))
    expect_lt(max(abs((p1[[v]]-p0[[v]])-(u1[[v]]-u0[[v]]))),1e-5,label=paste("incremental gap",v))
  }
})

analysis<-run_spf_rate_analysis(package,result$config)
test_that("rate-only runs fix macro paths and higher rates raise interest and deficits", {
  baseline<-analysis$baseline
  for(name in names(analysis$runs)) {
    run<-analysis$runs[[name]]
    for(v in c("xgap","U","PI","GDP","PGDP","BUDP","rgfr_star","rgfop_star"))
      expect_lt(max(abs(run[[v]]-baseline[[v]])),1e-5,label=paste(name,v))
  }
  for(name in c("plus_1pp","minus_1pp")) {
    sign<-if(name=="plus_1pp") 1 else -1
    run<-analysis$runs[[name]]
    expect_true(all(sign*(run$NI-baseline$NI)>0))
    expect_true(all(sign*(baseline$BUD-run$BUD)>0))
    expect_equal(run$RF-baseline$RF,rep(sign,nrow(run)),tolerance=1e-6)
    expect_equal(run$R10-baseline$R10,rep(sign,nrow(run)),tolerance=1e-6)
    expect_equal(run$TP,baseline$TP,tolerance=1e-6)
  }
  prior<-analysis$runs$feb_cbo
  expect_gt(baseline$RF[1]-prior$RF[1],0)
  expect_gt(baseline$R10[1]-prior$R10[1],0)
  expect_gt(baseline$NI[1]-prior$NI[1],0)
  expect_lt(tail(baseline$R10-prior$R10,1),0)
  expect_lt(tail(baseline$NI-prior$NI,1),0)
  canonical<-read.csv("data/baselines/cbo_2026_02/scenario_results_baseline.csv",check.names=FALSE)
  years<-intersect(baseline$year,canonical$year)
  for(v in c("RF","MPE10","TP"))
    expect_identical(analysis$feb_cbo_rates[[v]][match(years,baseline$year)],canonical[[v]][match(years,canonical$year)])
  extension<-build_ltbo_calibration_inputs(end_year=max(baseline$year))$forced_targets
  for(v in c("RF","MPE10","TP"))
    expect_identical(tail(analysis$feb_cbo_rates[[v]],1),extension[[v]][extension$year==max(baseline$year)])
})

test_that("a separate effective-rate and debt recursion reproduces sensitivity magnitudes", {
  source("model/v1_8/parameters.R",local=TRUE)
  p<-create_parameters_v1_8(); base<-analysis$baseline
  anchor<-package$hist_data[package$hist_data$year==min(base$year)-1L,]
  for(name in names(analysis$runs)) {
    run<-analysis$runs[[name]]
    market<-p$delta_2*(run$RF-base$RF)+(1-p$delta_2)*(run$R10-base$R10)
    change<-numeric(nrow(base))
    lag<-0
    for(i in seq_along(change)) {
      change[i]<-p$delta_1*lag+(1-p$delta_1)*market[i]; lag<-change[i]
    }
    expect_lt(max(abs(change-(run$RG-base$RG))),1e-6)
    debt<-anchor$D; interest<-numeric(nrow(base))
    for(i in seq_along(interest)) {
      # Use the solved rate for the dollar identity. The separate recurrence
      # above checks its structural value; its numerical error compounds
      # when multiplied by the debt stock over ten periods.
      rate<-run$RG[i]/100
      interest[i]<-rate*(debt-base$BUDP[i]/2)/(1-rate/2)
      debt<-debt-base$BUDP[i]+interest[i]
    }
    expect_lt(max(abs(interest-run$NI)),1e-5)
    expect_lt(abs(debt-tail(run$D,1)),1e-5)
  }
  high<-analysis$runs$plus_1pp
  expect_equal(high$RG-base$RG,1-p$delta_1^seq_len(nrow(base)),tolerance=1e-6)
  for(name in unique(analysis$table$comparison)) {
    rows<-analysis$table[analysis$table$comparison==name,]
    annual<-rows[rows$aggregation=="annual",]; cumulative<-rows[rows$aggregation!="annual",]
    expect_equal(cumulative$NI,sum(annual$NI),tolerance=1e-9)
    expect_equal(cumulative$BUD,sum(annual$BUD),tolerance=1e-9)
    for(v in c("D","D_pct_GDP","RG")) expect_equal(cumulative[[v]],tail(annual[[v]],1),tolerance=0)
  }
})

tables<-build_pgpf_tables(result,package)
test_that("PGPF concepts cover the requested rows with finite modeled values", {
  table<-tables$table
  requested<-c("Total revenues","Revenues by major source","Discretionary outlays, defense",
    "Discretionary outlays, nondefense","Mandatory outlays by major program","Total outlays",
    "Primary outlays","Total deficit","Primary deficit","Net interest","Debt held by the public",
    "Gross debt","Real GDP growth","Nominal GDP growth","Population growth","Labor force participation rate",
    "Life expectancy","3-month Treasury bill rate","10-year Treasury note rate","PCE inflation","CPI-U inflation",
    "GDP-price inflation","Productivity growth","Unemployment rate","Output gap","10-year cumulative deficit")
  expect_true(all(requested %in% table$concept))
  modeled<-table$status %in% c("actual","modeled","derived")
  expect_false(anyNA(table$value[modeled])); expect_true(all(is.finite(table$value[modeled])))
  expect_true(all(nzchar(table$unit))); expect_true(all(nzchar(table$note)))
  for(v in setdiff(requested,"10-year cumulative deficit"))
    expect_setequal(table$year[table$concept==v],2026:2036)
  absent<-table[table$status=="not modeled",]
  expect_true(all(is.na(absent$value)))
  # A missing historical CPI input is disclosed, never replaced by a forecast.
  missing<-table[table$status=="unavailable actual",]
  expect_identical(missing$concept,"CPI-U inflation")
  expect_equal(missing$year,2026)
  expect_true(is.na(missing$value))
  expect_match(missing$note,"absent from pinned inputs",fixed=TRUE)
})

test_that("PGPF units, actual benchmarks and fiscal accounting reconcile", {
  table<-tables$table
  value<-function(concept,unit) table$value[table$concept==concept & table$unit==unit]
  dollars<-"billions of current dollars"
  # Construction identities: FY2026 rows copy the staged MBR actuals.
  expect_equal(value("Total revenues",dollars)[1],5403,tolerance=0)
  expect_equal(value("Total outlays",dollars)[1],7396,tolerance=0)
  expect_equal(value("Total deficit",dollars)[1],1993,tolerance=0)
  expect_equal(value("Net interest",dollars)[1],1051.75396931111,tolerance=1e-8)
  expect_lt(max(abs(value("Total outlays",dollars)-value("Total revenues",dollars)-value("Total deficit",dollars))),1e-5)
  expect_lt(max(abs(value("Primary deficit",dollars)+value("Net interest",dollars)-value("Total deficit",dollars))),1e-5)
  nominal<-c(result$inputs$actuals_data$values$value[result$inputs$actuals_data$values$variable=="GDP_nominal" &
    result$inputs$actuals_data$values$fy==2026],package$solution[["GDP$"]])
  for(v in c("Total revenues","Total outlays","Primary outlays","Total deficit","Primary deficit","Net interest","Debt held by the public"))
    expect_lt(max(abs(value(v,"percent of GDP")*nominal/100-value(v,dollars))),1e-8)
  expect_equal(value("10-year cumulative deficit",dollars),sum(-package$solution$BUD),tolerance=1e-9)
  # Regression guards: these compare rows with the functions that produced
  # them, so they catch a wiring change, not a wrong CPI or productivity path.
  cpi<-table[table$concept=="CPI-U inflation" & table$year>2026,]
  expect_true(all(cpi$status=="derived")); expect_equal(cpi$value,spf_cpi_line(result)$cpi_fy,tolerance=0)
  expect_equal(tail(value("Productivity growth","percent per fiscal year"),10),
    result$construction$rows$r56_productivity_nfb[-1],tolerance=0)
})

test_that("the wide concept table matches the long table in PGPF outline order", {
  wide<-tables$wide; long<-tables$table
  years<-2026:2036; columns<-c("FY2026 actual",paste0("FY",2027:2036))
  expect_identical(names(wide),c("section","concept","unit",columns,"status","note"))
  expect_identical(unique(wide$section),c("budget","economic"))
  modeled<-wide[wide$status!="not modeled" & !startsWith(wide$concept,"Cumulative deficit"),]
  for(i in seq_len(nrow(modeled))) {
    x<-long[long$concept==modeled$concept[i] & long$unit==modeled$unit[i],]
    expect_equal(unname(unlist(modeled[i,columns])),x$value[match(years,x$year)],tolerance=0,label=modeled$concept[i])
  }
  absent<-wide[wide$status=="not modeled",]
  expect_setequal(absent$concept,unique(long$concept[long$status=="not modeled"]))
  expect_false(anyDuplicated(absent$concept)>0)
  expect_true(all(is.na(as.matrix(absent[columns]))))
  expect_true(all(nzchar(absent$note)))
  expect_identical(wide$status[wide$concept=="CPI-U inflation"],"derived")
  cumulative<-wide[startsWith(wide$concept,"Cumulative deficit"),]
  expect_equal(nrow(cumulative),1L)
  expect_equal(cumulative[["FY2036"]],long$value[long$concept=="10-year cumulative deficit"],tolerance=1e-9)
  expect_true(is.na(cumulative[["FY2026 actual"]]))
  expect_equal(nrow(wide[wide$concept=="Debt held by the public" & wide$unit=="percent of GDP",]),1L)
  notes<-paste(tables$notes$note,collapse=" ")
  expect_match(notes,paste0("configured ",formatC(result$config$parameters$funds_bill_spread,format="f",digits=2)),fixed=TRUE)
  expect_match(notes,result$config$pgpf$data_cutoff,fixed=TRUE)
})

test_that("the CBO rule-of-thumb comparison reads the config and the +1pp run", {
  notes<-analysis$notes; b<-result$config$rate_benchmark
  value<-function(prefix) notes$value[startsWith(notes$item,prefix)]
  plus<-analysis$table[analysis$table$comparison=="plus_1pp" & analysis$table$aggregation=="annual",]
  expect_equal(value("CBO deficit increase, FY2027-2036"),b$cumulative_deficit_increase_billions,tolerance=0)
  expect_equal(value("CBO deficit increase, FY2036"),b$end_year_deficit_increase_billions,tolerance=0)
  expect_equal(value("Scaled CBO deficit increase, FY2027-2036"),10*b$cumulative_deficit_increase_billions,tolerance=1e-12)
  expect_equal(value("Scaled CBO deficit increase, FY2036"),10*b$end_year_deficit_increase_billions,tolerance=1e-12)
  expect_equal(value("BLSMM / scaled CBO, FY2027-2036"),sum(plus$BUD)/(10*b$cumulative_deficit_increase_billions),tolerance=1e-12)
  expect_equal(value("BLSMM / scaled CBO, FY2036"),tail(plus$BUD,1)/(10*b$end_year_deficit_increase_billions),tolerance=1e-12)
  expect_match(notes$note[notes$item=="Comparability"],"62758",fixed=TRUE)
  bad<-result$config; bad$rate_benchmark$cumulative_deficit_increase_billions<-NULL
  expect_error(spf_rate_benchmark(analysis$table,bad,1),"rate_benchmark.cumulative_deficit_increase_billions",fixed=TRUE)
  wide<-analysis$wide
  expect_identical(names(wide),c("comparison","measure","unit",paste0("FY",2027:2036),"FY2027-2036 cumulative"))
  expect_identical(unique(wide$comparison),c("spf_minus_feb_cbo","plus_1pp","minus_1pp"))
  for(name in unique(wide$comparison)) {
    annual<-analysis$table[analysis$table$comparison==name & analysis$table$aggregation=="annual",]
    rows<-wide[wide$comparison==name,]
    expect_equal(unname(unlist(rows[rows$measure=="deficit",paste0("FY",2027:2036)])),annual$BUD,tolerance=0)
    expect_equal(rows[rows$measure=="deficit","FY2027-2036 cumulative"],sum(annual$BUD),tolerance=1e-9)
    expect_true(all(is.na(rows[!rows$measure %in% c("net interest","deficit"),"FY2027-2036 cumulative"])))
  }
})

test_that("PGPF output files are written in the four-folder layout", {
  directory<-tempfile(); on.exit(unlink(directory,recursive=TRUE),add=TRUE)
  written<-write_pgpf_outputs(result,directory)
  expected<-c("analysis/rate_analysis.csv","analysis/rate_analysis_notes.csv",
    "checks/csv_reproduction_checks.csv","checks/reproduction_checks.csv",
    paste0("checks/natural_rate_",c("cbo_forced_paths","fiscal_changes","forced_changes","residuals_changes","settings","verification"),".csv"),
    "deliverable/pgpf_baseline_data.xlsx","deliverable/pgpf_concept_table.csv",
    paste0("package/",c("baseline_exog","baseline_resid","hist_data","package_provenance"),".csv"))
  expect_setequal(list.files(directory,recursive=TRUE),expected)
  csv<-read.csv(file.path(directory,"deliverable/pgpf_concept_table.csv"),check.names=FALSE)
  expected_csv<-written$tables$wide[setdiff(names(written$tables$wide),"section")]
  expect_equal(csv,expected_csv,tolerance=1e-10)
  expect_identical(openxlsx::getSheetNames(file.path(directory,"deliverable/pgpf_baseline_data.xlsx")),
    c("Budget","Economy","Not modeled","Notes"))
  budget<-openxlsx::read.xlsx(file.path(directory,"deliverable/pgpf_baseline_data.xlsx"),"Budget",check.names=FALSE)
  expect_identical(budget$concept,written$tables$wide$concept[written$tables$wide$section=="budget" & written$tables$wide$status!="not modeled"])
  rates<-read.csv(file.path(directory,"analysis/rate_analysis.csv"),check.names=FALSE)
  expect_equal(rates,written$rates$wide,tolerance=1e-10)
  rate_notes<-read.csv(file.path(directory,"analysis/rate_analysis_notes.csv"),check.names=FALSE)
  expect_equal(rate_notes$value,written$rates$notes$value,tolerance=1e-10)
  for(f in c("reproduction_checks","csv_reproduction_checks")) {
    gate<-read.csv(file.path(directory,"checks",paste0(f,".csv")))
    expect_true(all(ifelse(gate$comparison=="absolute",gate$max_abs_difference,gate$max_relative_difference)<gate$tolerance),label=f)
  }
  verification<-read.csv(file.path(directory,"checks/natural_rate_verification.csv"))
  expect_true(all(verification$value<verification$tolerance))
})
