library(testthat)
source("calibration/R/read_spf_medians.R")
source("model/v1_8/calibration.R")

config <- load_spf_config("calibration/config/spf_2026q1.yaml")
golden <- read.csv("calibration/golden/spf_construction_q1.csv",check.names=FALSE)
inputs <- spf_inputs_from_golden(golden,config)
construction <- construct_spf(inputs)
base <- read_spf_baseline(config)
mapped <- map_spf_to_blsmm(construction,base$exog,base$history,config$mapping,
                           create_forcing_spec,create_user_deltas)
model_golden <- read.csv("calibration/golden/spf_model.csv")
user_golden <- read.csv("calibration/golden/spf_user_deltas.csv")
formula_cells <- golden[golden$sheet=="spf_26q1" & golden$formula!="",]

# Absolute comparisons for the construction and mapping gates. The solution
# gate below retains the existing residual-calibration test's expect_equal API.
test_that("every computed construction cell matches the independent Excel cache", {
  actual <- construction$cells[formula_cells$cell]
  expect_false(anyNA(actual))
  expect_lte(max(abs(actual-as.numeric(formula_cells$value))),1e-10)
  expect_false(any(formula_cells$formula=="="))
  expect_equal(nrow(golden[golden$sheet=="Haver",]),5L)
  config_build <- construct_spf(read_spf_construction_inputs(FALSE,config))
  expect_lte(max(abs(config_build$cells[formula_cells$cell]-as.numeric(formula_cells$value))),1e-10)
})

test_that("both explicit Solver objectives can be refitted without new bounds", {
  fit <- fit_spf_parameters(inputs)
  for (objective in c("S50","S64")) {
    excel <- as.numeric(golden$value[golden$sheet=="spf_26q1" & golden$cell==objective])
    expect_lte(fit$diagnostics[[objective]]$objective,excel)
  }
  expect_lte(max(abs(fit$construction$cells[formula_cells$cell]-as.numeric(formula_cells$value))),1e-6)
  for (key in c("gap","pce"))
    expect_lte(max(abs(unlist(fit$inputs$parameters[[key]])-unlist(inputs$parameters[[key]]))),1e-6)
})

test_that("mapping reproduces flags, targets, user deltas, and the typed history anchor", {
  suffix <- c(xgap="xgap",U="u",PI="pi",PIE="pie",RF="rf",MPE10="mpe",TP="tp",RG="rg")
  for (v in names(suffix)) {
    flags <- model_golden$value[model_golden$section=="force_flag" & model_golden$variable==v]
    expect_equal(mapped$forcing_spec[[paste0("force_",suffix[[v]])]],flags)
    target <- model_golden$value[model_golden$section=="forced_value" & model_golden$variable==v]
    if (any(flags==1)) expect_lte(max(abs(mapped$forcing_spec[[paste0("forced_",suffix[[v]])]][flags==1]-target[flags==1])),1e-9)
  }
  for (v in unique(user_golden$variable))
    expect_lte(max(abs(mapped$user_deltas[[v]]-user_golden$value[user_golden$variable==v])),1e-9)
  h <- mapped$hist_data[mapped$hist_data$year==config$window$first_forecast_year-1L,]
  # Model O119 = 100*(O118/O117-1); O107=O117; O108=O143;
  # O143=O124=O117*O122/100; O171 indexes O124.
  expect_lte(abs(h$xgap-0.10061019543394778),1e-9)
  expect_lte(abs(h$GDPstar-23709.29),1e-9)
  expect_lte(abs(h[["GDP$star2"]]-30335.68091565),1e-9)
  expect_lte(abs(h[["GDP$star"]]-30335.68091565),1e-9)
})

test_that("full SPF solution matches at the existing solution test tolerance", {
  calibration <- calibrate_residuals_v1_8(base$exog,base$resid,mapped$hist_data,mapped$forcing_spec,
                                         user_deltas=mapped$user_deltas,verbose=FALSE)
  for (v in unique(model_golden$variable[model_golden$section=="solution"])) {
    expected <- model_golden$value[model_golden$section=="solution" & model_golden$variable==v]
    # Same per-variable scaled expect_equal comparison as the existing test,
    # now covering every variable in the solution section, including dollars.
    expect_equal(calibration$forced[[v]],expected,tolerance=2e-6)
    expect_equal(calibration$unforced[[v]],expected,tolerance=2e-6)
  }
  expect_lt(calibration$max_abs_roundtrip_error,2e-8)
  expect_true(all(calibration$forced$solver_converged))
  expect_true(all(calibration$unforced$solver_converged))
})

test_that("public survey reads quote actual stored values on every consumed sheet", {
  p <- read_spf_medians("2026Q1",config)
  # medianLevel row 231: annual column I for the first five sheets;
  # long-run column C; UBAR uses row 229 (2025Q3) explicitly, never carry-forward.
  expect_equal(unname(p$annual$RGDP[1]),24464.9112)
  expect_equal(unname(p$annual$UNEMP[1]),4.4656)
  expect_equal(unname(p$annual$TBILL[1]),3.4383)
  expect_equal(unname(p$annual$TBOND[1]),4.0688)
  expect_equal(unname(p$annual$PCE[1]),2.682)
  expect_equal(p$long_run[["RGDP10"]],2.1)
  expect_equal(p$long_run[["PROD10"]],1.8)
  expect_equal(p$long_run[["PCE10"]],2.2)
  expect_equal(p$long_run[["BILL10"]],3.0)
  expect_equal(p$long_run[["BOND10"]],4.0)
  expect_equal(p$long_run[["PCE5YR"]],2.2)
  expect_equal(p$long_run[["UBAR"]],4.25)
  # medianGrowth RGDP C231 is quarterly annualized growth, not annual growth.
  expect_equal(p$quarterly_rgdp_growth[1],2.65)
  expect_match(p$units[["PCE"]],"Q4/Q4")
  expect_match(p$unavailable,"Annual real-GDP growth medians are absent")
  expect_equal(construct_spf(read_spf_construction_inputs(TRUE,config))$inputs$annual$RGDP[["2026"]],2.5)
  expect_error(read_spf_medians("1900Q1",config),"1900Q1.*RGDP")
  path <- resolve_manifest_source(config$sources$median_level)
  expect_error(read_spf_survey_sheet(path,"missing_sheet","2026Q1"),"missing_sheet")
  unavailable <- config; unavailable$nairu_survey <- "2026Q1"
  expect_error(read_spf_medians("2026Q1",config=unavailable),"2026Q1.*UBAR")
})

test_that("input omissions and a changed input hash stop rather than substitute", {
  missing <- inputs; missing$annual$RGDP[["2026"]] <- NULL
  expect_error(construct_spf(missing),"2026")
  shifted <- inputs
  shifted$window <- lapply(shifted$window,function(y)y+1L)
  for (key in names(shifted$annual)) names(shifted$annual[[key]]) <- as.integer(names(shifted$annual[[key]]))+1L
  for (key in names(shifted$cbo)) names(shifted$cbo[[key]]) <- as.integer(names(shifted$cbo[[key]]))+1L
  shifted$last_survey_year <- lapply(shifted$last_survey_year,function(y)y+1L)
  shifted$tail <- lapply(shifted$tail,function(y)y+1L)
  shifted$survey <- "2027Q1"
  expect_equal(construct_spf(shifted)$rows$year,construction$rows$year+1L)
  expect_equal(construct_spf(shifted)$rows$r94_term_premium,construction$rows$r94_term_premium)
  dir <- tempfile("spf_bad_hash_"); dir.create(file.path(dir,"calibration"),recursive=TRUE)
  on.exit(unlink(dir,recursive=TRUE),add=TRUE)
  writeLines("changed source",file.path(dir,"changed.xlsx"))
  manifest <- read.csv("calibration/source_manifest.csv")
  manifest$path[manifest$source_id==config$sources$median_level] <- "changed.xlsx"
  write.csv(manifest,file.path(dir,"calibration/source_manifest.csv"),row.names=FALSE)
  expect_error(resolve_manifest_source(config$sources$median_level,dir,TRUE),"SHA-256 mismatch")
})

test_that("derived Q1 history and attribution trace the actual rule switches", {
  source("calibration/R/spf_history_row.R")
  result<-spf_q1_attribution("calibration/config/spf_2026q1.yaml")
  H<-config$window$first_forecast_year-1L
  expected<--(base$history$U[base$history$year==H]-result$inputs$long_run$UBAR)/config$constants$okun
  expect_equal(result$construction$rows$r50_hybrid_output_gap[result$construction$rows$year==H],expected,tolerance=1e-13)
  expect_equal(result$mapped$hist_data$GDPstar[result$mapped$hist_data$year==H],
    base$history$GDP[base$history$year==H]/(1+expected/100),tolerance=1e-13)
  # The derived potential_anchor switch, last in the bridge, moves every forward gap.
  gaps<-result$table[result$table$variable=="xgap",]
  expect_equal(gaps$year,config$window$first_forecast_year:config$window$end_year)
  expect_identical(gaps$cause,rep("history gap replaced by Okun on actual unemployment",nrow(gaps)))
  history<-result$table[result$table$variable=="history_xgap",]
  expect_equal(history$year,H)
  expect_equal(history$cause,"history gap replaced by Okun on actual unemployment")
})
