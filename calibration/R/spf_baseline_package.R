# Rebase the SPF calibration so subsequent user deltas start from PGPF paths.
source("calibration/R/spf_history_row.R")
source("scenarios/lib/run_scenario.R")

spf_package_scenario <- function(package,scenario) {
  for(v in c("baseline_exog","baseline_resid","hist_data")) {
    if(is.null(package[[v]])) stop("Missing package$",v)
    if(!is.null(scenario[[v]])) stop("Scenario already supplies ",v)
    scenario[[v]]<-package[[v]]
  }
  run_scenario(scenario)
}

spf_package_comparison <- function(reference,solution) {
  if(!identical(reference$year,solution$year)) stop("Package comparison years differ")
  forced<-c("xgap","U","PI","RF","MPE10","TP")
  fiscal<-c("RG","NI","BUD","D","D_pct_GDP","GDP$","receipts","primary_outlays")
  flows<-function(x) {
    x$receipts<-x$rgfr_star/100*x[["GDP$star"]]
    x$primary_outlays<-x$rgfop_star/100*x[["GDP$star"]]
    x
  }
  a<-flows(reference); b<-flows(solution)
  spf_required(a,c(forced,fiscal),"package reference")
  spf_required(b,c(forced,fiscal),"package solution")
  variables<-c(forced,fiscal)
  data.frame(variable=variables,
    max_abs_difference=vapply(variables,function(v) max(abs(b[[v]]-a[[v]])),numeric(1)),
    max_relative_difference=vapply(variables,function(v) {
      if(any(a[[v]]==0)) stop("Zero denominator in package relative comparison: ",v)
      max(abs((b[[v]]-a[[v]])/a[[v]]))
    },numeric(1)),
    tolerance=c(rep(1e-6,length(forced)),rep(1e-5,length(fiscal))),
    comparison=c(rep("absolute",length(forced)),rep("relative",length(fiscal))))
}

build_spf_baseline_package <- function(result,output_dir) {
  source("model/v1_8/parameters.R",local=TRUE)
  params<-create_parameters_v1_8()
  original<-result$fiscal$exog; sol<-result$calibration$unforced
  if(!identical(original$year,sol$year)) stop("Calibration exog and solution years differ")
  spf_required(original,c("glfstar","glqstar","RG_base","rfstar","rbar10","rbudp_star"),"calibration exog")
  spf_required(sol,c("glfstar","glqstar","rgfr_star","rgfop_star","rbudp_star","PISTAR",
    "gstar","rfstar","rbar10","debt_proxy_user","debt_proxy_base","UN_path"),"calibration solution")
  history<-result$mapped$hist_data; H<-min(original$year)-1L
  anchor<-history[history$year==H,,drop=FALSE]
  if(nrow(anchor)!=1L) stop("Missing unique package history anchor FY",H)
  spf_required(anchor,c("debt_proxy_user","debt_proxy_base"),"package history anchor")
  if(anchor$debt_proxy_user!=anchor$debt_proxy_base)
    stop("Cannot fold unequal history debt-proxy anchors without changing history")
  # Preserve the growth-adjusted CHI recursion by moving its rate component
  # into RG_base; with no new deltas both proxies then follow the old user path.
  growth_lr<-params$kappa_1*(sol$glfstar-original$glfstar)+
    params$kappa_2*(sol$glqstar-original$glqstar)
  debt_growth<-(1-params$delta_1)*pmin(1/(1-params$delta_1),seq_len(nrow(original)))*growth_lr
  exog<-original
  for(v in c("glqstar","glfstar","rgfr_star","rgfop_star","rbudp_star","gstar","rfstar","rbar10"))
    exog[[v]]<-sol[[v]]
  exog$pistar<-sol$PISTAR; exog$UN<-sol$UN_path
  exog$RG_base<-original$RG_base+debt_growth
  if(max(abs(exog$rbudp_star-exog$rgfr_star+exog$rgfop_star))>1e-10)
    stop("Cannot package a primary-budget override as fiscal shares")
  provenance<-data.frame(column=names(exog),rule="retain calibrated exogenous path",
    source="result$fiscal$exog",stringsAsFactors=FALSE)
  set<-function(column,rule,source) {
    i<-match(column,provenance$column); provenance$rule[i]<<-rule; provenance$source[i]<<-source
  }
  set("glqstar","original + user_delta_prod","model/v1_8/user_deltas.R:59")
  set("glfstar","original + user_delta_lf","model/v1_8/user_deltas.R:60")
  set("rgfr_star","original + user_delta_rgfr (zero in Q3)","model/v1_8/user_deltas.R:65")
  set("rgfop_star","original + cumulative LF_fb + PROD_fb + user_delta_rgfop (zero in Q3)","model/v1_8/user_deltas.R:78-92")
  set("rbudp_star","folded rgfr_star - folded rgfop_star","model/v1_8/user_deltas.R:100-108")
  set("pistar","original + user_delta_pistar","model/v1_8/user_deltas.R:123")
  set("UN","selected natural-rate path","model/v1_8/user_deltas.R:118")
  set("gstar","potential growth from folded growth paths and natural-rate ratio","model/v1_8/presim_block.R:36-38")
  set("RG_base","original + (1-delta_1)*min(1/(1-delta_1),t)*GR_LR; preserve CHI_user",
    "model/v1_8/debt_proxy.R:43-64;100-109")
  set("rfstar","original + kappa_3*(proxy_user-proxy_base) + min(t/10,1)*GR_LR + direct delta",
    "model/v1_8/neutral_rate.R:39-70")
  set("rbar10","original + rfstar gap + tp_0 gap + theta_sigma_ratio*rbudp gap",
    "model/v1_8/neutral_rate.R:125-155")
  # Back out residuals through the public calibration API, never by hand.
  calibration<-calibrate_residuals_v1_8(exog,result$calibration$calibrated_resid,
    history,result$mapped$forcing_spec,n_periods=nrow(exog),verbose=FALSE)
  if(!all(calibration$forced$solver_converged) || !all(calibration$unforced$solver_converged))
    stop("Package calibration failed to converge")
  if(calibration$max_abs_roundtrip_error>=2e-8)
    stop("Package round trip exceeds 2e-8: ",calibration$max_abs_roundtrip_error)
  package<-list(baseline_exog=exog,baseline_resid=calibration$calibrated_resid,
    hist_data=history,provenance=provenance,calibration=calibration)
  package$solution<-spf_package_scenario(package,list(id="pgpf_baseline"))
  if(!all(package$solution$solver_converged)) stop("Package scenario failed to converge")
  # Check folded channels before the reproduction gate so a miss names its cause.
  for(v in c("gstar","rfstar","rbar10","debt_proxy_user"))
    if(max(abs(package$solution[[v]]-sol[[v]]))>=1e-8) stop("Package cannot reproduce folded channel: ",v)
  gate<-spf_package_comparison(sol,package$solution)
  errors<-ifelse(gate$comparison=="absolute",gate$max_abs_difference,gate$max_relative_difference)
  if(any(errors>=gate$tolerance)) stop("Package reproduction failed: ",paste(gate$variable[errors>=gate$tolerance],collapse=", "))
  package$gate<-gate
  if(!missing(output_dir)) {
    dir.create(output_dir,recursive=TRUE,showWarnings=FALSE)
    for(v in c("baseline_exog","baseline_resid","hist_data"))
      write.csv(package[[v]],file.path(output_dir,paste0(v,".csv")),row.names=FALSE)
    write.csv(provenance,file.path(output_dir,"package_provenance.csv"),row.names=FALSE)
  }
  package
}

spf_package_gate_failures <- function(gate) {
  errors<-ifelse(gate$comparison=="absolute",gate$max_abs_difference,gate$max_relative_difference)
  gate$variable[errors>=gate$tolerance]
}

# Reload the written package CSVs and rerun the full window with no deltas or
# forcing; the result must reproduce the calibrated solution.
spf_package_csv_check <- function(package_dir,reference) {
  files<-c("baseline_exog","baseline_resid","hist_data")
  loaded<-lapply(files,function(v) {
    path<-file.path(package_dir,paste0(v,".csv"))
    if(!file.exists(path)) stop("Missing package CSV: ",path)
    read.csv(path,check.names=FALSE)
  })
  names(loaded)<-files
  run<-spf_package_scenario(loaded,list(id="csv_package"))
  if(!all(run$solver_converged)) stop("Package CSV scenario failed to converge")
  gate<-spf_package_comparison(reference,run)
  failed<-spf_package_gate_failures(gate)
  if(length(failed)) stop("Package CSV reproduction failed: ",paste(failed,collapse=", "))
  gate
}
