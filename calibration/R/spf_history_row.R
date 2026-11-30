# History anchoring and the full Q3 calibration workflow.
source("calibration/R/read_spf_medians.R")
source("model/v1_8/calibration.R")
source("calibration/R/spf_fiscal_rule.R")

# Canonical solution with the history file's row for year H ahead of it;
# columns the history file lacks are NA in that row.
spf_prepend_history_row <- function(canonical,history,H) {
  h<-history[history$year==H,,drop=FALSE]
  if(nrow(h)!=1L || any(canonical$year<=H) || min(canonical$year)!=H+1L) stop("History year ",H," must precede the canonical solution")
  if(any(!names(h) %in% names(canonical))) stop("Canonical solution missing history columns: ",paste(setdiff(names(h),names(canonical)),collapse=", "))
  top<-canonical[1,,drop=FALSE]
  for(v in names(top)) top[[v]]<-if(v %in% names(h)) h[[v]] else NA
  out<-rbind(top,canonical); rownames(out)<-NULL
  out
}

build_spf_history_row <- function(construction,config,root=find_calibration_root()) {
  H<-config$window$first_forecast_year-1L
  a<-construction$inputs$actuals_data
  if(is.null(a)) stop("Missing actuals_data for history anchor")
  actual<-function(v,fy=H) {
    x<-a$values$value[a$values$variable==v & a$values$fy==fy]
    if(length(x)!=1L || !is.finite(x)) stop("Missing actual ",v," FY",fy)
    x
  }
  base<-read_spf_baseline(config,root)
  # The canonical solution is the configured baseline's own run, read from
  # the directory that holds config$baseline_files.
  canonical_dir<-unique(dirname(unlist(config$baseline_files)))
  if(length(canonical_dir)!=1L || !identical(unname(basename(unlist(config$baseline_files[c("exog","resid","history")]))),
    c("blsmm_v1_8_forecast_exog.csv","blsmm_v1_8_forecast_resid.csv","blsmm_v1_8_historical.csv")))
    stop("config$baseline_files must name the three standard baseline files in one directory")
  canonical<-run_baseline_v1_8(verbose=FALSE,data_dir=file.path(root,canonical_dir))
  # A history year inside the canonical history (a build whose first forecast
  # year is the canonical first year) takes its canonical row from the history
  # file, ahead of the canonical solution, and replaces that row below.
  in_history<-any(base$history$year==H)
  if(in_history) {
    canonical$UN<-base$exog$UN[match(canonical$year,base$exog$year)]
    canonical<-spf_prepend_history_row(canonical,base$history,H)
  }
  i<-which(canonical$year==H); b<-which(base$exog$year==H); prior<-which(base$history$year==H-1L)
  if(length(i)!=1 || (!in_history && length(b)!=1) || length(prior)!=1) stop("Missing unique canonical history/baseline year ",H)
  canonical$UN<-base$exog$UN[match(canonical$year,base$exog$year)]
  if(in_history) canonical$UN[i]<-base$history$UN[base$history$year==H]
  if(any(!names(base$history) %in% names(canonical))) stop("Canonical solution missing history columns: ",paste(setdiff(names(base$history),names(canonical)),collapse=", "))
  row<-canonical[i,names(base$history),drop=FALSE]
  rules<-setNames(rep("canonical baseline solution",ncol(row)),names(row)); sources<-setNames(rep("run_baseline_v1_8()",ncol(row)),names(row))
  set<-function(name,value,rule,source) {
    row[[name]]<<-value; rules[name]<<-rule; sources[name]<<-source
  }
  for(v in c("GDP","PGDP","U","RF","R10","D")) {
    d<-a$values[a$values$variable==v & a$values$fy==H,]
    set(v,actual(v),d$rule,d$source)
  }
  set("year",H,"history year = first forecast FY - 1","config window")
  if(spf_natural_rate_name(config)=="spf") {
    spf_required(construction$inputs$long_run,"UBAR","SPF natural rate")
    set("UN",construction$inputs$long_run$UBAR,"constant survey UBAR; presim_block.R:120 reads anchor UN","SPF UBAR")
  }
  set("GDP$",actual("GDP_nominal"),"fiscal-year mean of quarterly nominal GDP SAAR","fy_actuals_nominal")
  set("PI",100*(actual("PGDP")/actual("PGDP",H-1L)-1),"current-vintage FY GDP price index growth","fy_actuals_jgdp")
  set("NI",actual("net_interest"),"MTS Table 9 Net Interest; budget function 900","fy_actuals_mts")
  set("BUD",-actual("deficit"),"negative MBR deficit; line 25","fy_actuals_mbr")
  set("BUDP",row$BUD+row$NI,"BUD + NI; equations.R:295-298","fy_actuals_mbr;fy_actuals_mts")
  set("RG",100*row$NI/(0.5*(actual("D",H-1L)+row$D)),"100*NI / average debt; equations.R:274","fy_actuals_debt;fy_actuals_mts")
  gap<-construction$rows$r50_hybrid_output_gap[construction$rows$year==H]
  if(length(gap)!=1L || !is.finite(gap)) stop("Missing construction history-year gap ",H)
  set("xgap",gap,if(spf_rule(config,"potential_anchor")) "-(actual U - survey UBAR) / config Okun coefficient" else "workbook backward step C50","FY actual unemployment;SPF UBAR;config constants.okun")
  set("GDPstar",row$GDP/(1+row$xgap/100),"GDP / (1+xgap/100); equations.R:214-215","fy_actuals_gdph;SPF row 50")
  # Keep the model's GDPstar/(LQstar*CEstar) scale constant while changing
  # the real-potential anchor. The model accumulates these levels separately.
  factor<-row$GDPstar/canonical$GDPstar[i]
  set("LQstar",canonical$LQstar[i]*factor,"canonical LQstar times real re-anchor ratio; presim_block.R:39-68","canonical baseline;FY real GDP;SPF gap")
  set("GDP$star",row$GDPstar*row$PGDP/100,"GDPstar * PGDP / 100; equations.R:241-242","fy_actuals_jgdp;real potential anchor")
  set("GDP$star2",row[["GDP$star"]],"history anchor GDP$star2 = GDP$star","canonical FY history convention")
  set("rbudp_star",100*row$BUDP/row[["GDP$star"]],"100*BUDP/GDP$star; equations.R:266-267","MBR deficit;MTS net interest;nominal potential")
  for(v in c("debt_proxy_user","debt_proxy_base")) set(v,100*row$D/row[["GDP$"]],"history anchor 100*D/GDP$","Treasury debt;BEA nominal GDP;canonical history convention")
  path<-construction$rows$r78_ffr[match((H+1):(H+config$constants$term_horizon),construction$rows$year)]
  if(any(!is.finite(path))) stop("Missing funds-rate forward path for history MPE10")
  set("MPE10",mean(path),"mean RF(t+1)..RF(t+10); SPF row 93 next-year convention","SPF forward funds path")
  set("TP",row$R10-row$MPE10,"R10 - MPE10; SPF row 94","FY actual R10;SPF forward average")
  if(anyNA(row) || any(!is.finite(unlist(row)))) stop("FY history row has missing/nonfinite columns: ",paste(names(row)[!is.finite(unlist(row))],collapse=", "))
  history<-base$history
  # Distributed lags read only these four columns from earlier history.
  read_earlier<-c("R10","PIE","rbar10","rbudp_star")
  prior_table<-data.frame(column=names(history),read_by_model=names(history) %in% read_earlier,
    action="retain canonical; not read from prior year",stringsAsFactors=FALSE)
  prior_table$read_by_model[prior_table$column=="year"]<-TRUE
  prior_table$action[prior_table$read_by_model]<-"retain canonical distributed-lag input"
  prior_table$action[prior_table$column=="year"]<-"calendar identifier used to locate historical rows"
  history$R10[prior]<-actual("R10",H-1L)
  prior_table$action[prior_table$column=="R10"]<-"current-vintage Treasury-yield FY mean"
  # Treasury debt is explicitly required for the history NI identity even
  # though the solver does not read prior-year D when initialized at H.
  history$D[prior]<-actual("D",H-1L)
  prior_table$action[prior_table$column=="D"]<-"Treasury end-year debt for H net-interest identity; not a solver lag"
  if(in_history) {
    h<-which(history$year==H)
    if(length(h)!=1L || nrow(history)!=h) stop("History year ",H," must be the last canonical history row")
    rules[]<-sub("^canonical baseline solution$","canonical history row",rules)
    sources[]<-sub("^run_baseline_v1_8\\(\\)$",config$baseline_files$history,sources)
    history[h,]<-row
  } else history<-rbind(history,row)
  table<-data.frame(column=names(row),value=as.numeric(row[1,]),rule=unname(rules),source=unname(sources))
  list(hist_data=history,field_table=table,prior_year_reads=prior_table,canonical=canonical)
}

# Construction, history row, fiscal rule, and residual calibration for given inputs.
# `gates=FALSE` is for labor-force solve trials only: the round-trip and
# forced-path checks are recorded but do not stop. Every delivered solve,
# including the final solve at the root, runs with `gates=TRUE`.
# `roundtrip_tolerance` (the round-trip and unforced-rerun guards, the same
# replay measured two ways) is for the what-changed productivity-start
# diagnostic only, which uses 1e-5; every other caller
# keeps 2e-8.
spf_calibrate <- function(config,inputs,root=find_calibration_root(),gates=TRUE,roundtrip_tolerance=2e-8) {
  if(length(roundtrip_tolerance)!=1L || !is.numeric(roundtrip_tolerance) || !is.finite(roundtrip_tolerance) || roundtrip_tolerance<=0 || roundtrip_tolerance>1e-5)
    stop("roundtrip_tolerance must be one positive number no larger than 1e-5")
  construction<-construct_spf(inputs); history<-build_spf_history_row(construction,config,root)
  mapped<-map_spf_to_blsmm(construction,inputs$baseline$exog,history$hist_data,config$mapping,create_forcing_spec,create_user_deltas)
  years<-config$window$first_forecast_year:config$window$end_year
  b<-match(years,inputs$baseline$exog$year); r<-match(years,inputs$baseline$resid$year)
  if(anyNA(b) || anyNA(r)) stop("Missing exogenous/residual forecast years")
  exog<-inputs$baseline$exog[b,,drop=FALSE]; resid<-inputs$baseline$resid[r,,drop=FALSE]
  if(spf_natural_rate_name(config)=="spf") {
    spf_required(inputs$long_run,"UBAR","SPF natural rate")
    exog$UN<-rep(inputs$long_run$UBAR,length(years))
  }
  H<-config$window$first_forecast_year-1L
  anchor<-history$hist_data$GDPstar[history$hist_data$year==H]
  canonical<-history$canonical$GDPstar[history$canonical$year==H]
  if(length(anchor)!=1L || length(canonical)!=1L || any(!is.finite(c(anchor,canonical))) || anchor<=0 || canonical<=0)
    stop("Missing/invalid history real potential for fiscal rule FY",H)
  # q depends only on history-year real potential, before residual calibration.
  split<-data.frame(year=c(H,years),definitional_factor=anchor/canonical)
  cbo_potential<-spf_cbo_potential(history$canonical,inputs$baseline$exog,config,root)
  split$cbo_nominal_potential<-cbo_potential[["GDP$star"]][match(split$year,cbo_potential$year)]
  fiscal<-apply_spf_fiscal_rule(exog,mapped$forced_targets,inputs$cbo$gap,split,config,root)
  calibration<-calibrate_residuals_v1_8(fiscal$exog,resid,mapped$hist_data,mapped$forcing_spec,mapped$user_deltas,n_periods=length(years),verbose=FALSE)
  if(!all(calibration$forced$solver_converged) || !all(calibration$unforced$solver_converged)) stop("Q3 forced/unforced solve failed to converge")
  forced_vars<-setdiff(names(mapped$forced_targets),"year")
  calibration$max_abs_forced_path_error<-max(vapply(forced_vars,function(v) max(abs(calibration$unforced[[v]]-mapped$forced_targets[[v]])),numeric(1)))
  if(gates) {
    if(calibration$max_abs_roundtrip_error>=roundtrip_tolerance) stop("Q3 round-trip maximum error ",calibration$max_abs_roundtrip_error," exceeds ",format(roundtrip_tolerance))
    for(v in forced_vars) if(max(abs(calibration$unforced[[v]]-mapped$forced_targets[[v]]))>=roundtrip_tolerance) stop("Unforced rerun misses forced path ",v)
  }
  anchor_gdp<-history$hist_data$GDP[history$hist_data$year==config$window$first_forecast_year-1L]
  for(run in c("forced","unforced")) {
    gdp<-calibration[[run]]$GDP
    calibration[[run]]$real_gdp_growth<-100*(gdp/c(anchor_gdp,head(gdp,-1L))-1)
  }
  list(config=config,inputs=inputs,construction=construction,history=history,mapped=mapped,calibration=calibration,fiscal=fiscal)
}

# Mean real GDP growth over the RGDP10 window: the FY actual (row 41) in the
# history year, then the model's solved growth. `run` selects the forced
# solution, which does not depend on the fiscal rule or tariff switches, or
# the unforced rerun, which reproduces it within the round-trip tolerance.
spf_window_growth <- function(result,run="forced") {
  s<-spf_rgdp10_window(result$config); rows<-result$construction$rows
  history<-rows$r41_calculated_real_gdp_growth[rows$year==s$first_year]
  sol<-result$calibration[[run]]; years<-(s$first_year+1L):s$end_year
  model<-sol$real_gdp_growth[match(years,sol$year)]
  if(length(history)!=1L || any(!is.finite(c(history,model)))) stop("Missing real GDP growth in the labor-force solve window")
  mean(c(history,model))
}

# The constant labor-force increment at which the solve-window mean of real
# GDP growth equals SPF RGDP10. Each trial reruns construction and calibration
# without the round-trip and forced-path gates and records both errors in
# `trials`; the caller's solve at the returned root applies the gates.
spf_solve_lf_increment_trials <- function(config,inputs,root=find_calibration_root()) {
  s<-spf_lf_solve_settings(config); target<-inputs$long_run$RGDP10
  if(length(target)!=1L || !is.finite(target)) stop("Missing long_run$RGDP10 for the labor-force solve")
  trials<-list()
  f<-function(d) {
    trial<-inputs; trial$lf_increment_solved<-d; r<-spf_calibrate(config,trial,root,gates=FALSE)
    gap<-spf_window_growth(r)-target
    trials[[length(trials)+1L]]<<-data.frame(trial=length(trials)+1L,lf_increment=d,growth_minus_target=gap,
      max_abs_roundtrip_error=r$calibration$max_abs_roundtrip_error,max_abs_forced_path_error=r$calibration$max_abs_forced_path_error)
    gap
  }
  lower<-f(s$bracket[1]); upper<-f(s$bracket[2])
  if(lower*upper>0) stop("lf_increment_no_root: mean real GDP growth FY",s$first_year,"-",s$end_year,
    " less RGDP10 has the same sign at increments ",s$bracket[1]," and ",s$bracket[2]," (",lower,", ",upper,")")
  root_value<-if(lower==0) s$bracket[1] else if(upper==0) s$bracket[2] else
    uniroot(f,s$bracket,f.lower=lower,f.upper=upper,tol=1e-12)$root
  list(root=root_value,trials=do.call(rbind,trials))
}
spf_solve_lf_increment <- function(config,inputs,root=find_calibration_root()) spf_solve_lf_increment_trials(config,inputs,root)$root

run_spf_calibration <- function(config_path,output_dir,root=find_calibration_root()) {
  config<-load_spf_config(config_path); inputs<-read_spf_construction_inputs(TRUE,config,root)
  trials<-NULL
  if(config$rules$labor_force=="solve") {
    solve<-spf_solve_lf_increment_trials(config,inputs,root)
    inputs$lf_increment_solved<-solve$root; trials<-solve$trials
  }
  result<-spf_calibrate(config,inputs,root)
  result$lf_solve_trials<-trials
  calibration<-result$calibration; mapped<-result$mapped; history<-result$history
  construction<-result$construction; fiscal<-result$fiscal
  years<-config$window$first_forecast_year:config$window$end_year
  if(!missing(output_dir)) {
    dir.create(output_dir,recursive=TRUE,showWarnings=FALSE)
    write.csv(calibration$unforced,file.path(output_dir,"q3_solution.csv"),row.names=FALSE)
    if(!is.null(trials)) write.csv(trials,file.path(output_dir,"q3_lf_solve_trials.csv"),row.names=FALSE)
    write.csv(mapped$forced_targets,file.path(output_dir,"q3_forced_paths.csv"),row.names=FALSE)
    write.csv(data.frame(year=years,mapped$user_deltas),file.path(output_dir,"q3_user_deltas.csv"),row.names=FALSE)
    write.csv(calibration$calibrated_resid,file.path(output_dir,"q3_residuals.csv"),row.names=FALSE)
    write.csv(history$field_table,file.path(output_dir,"fy2026_history_row.csv"),row.names=FALSE)
    write.csv(spf_potential_split(result,root),file.path(output_dir,"q3_potential_split.csv"),row.names=FALSE)
    write.csv(history$prior_year_reads,file.path(output_dir,"prior_year_reads.csv"),row.names=FALSE)
    write.csv(inputs$survey_data$provenance,file.path(output_dir,"q3_survey_inputs.csv"),row.names=FALSE)
    if(!is.null(construction$pce_quarterly_path))
      write.csv(construction$pce_quarterly_path,file.path(output_dir,"q3_pce_quarterly_path.csv"),row.names=FALSE)
    write.csv(fiscal$shares,file.path(output_dir,"q3_fiscal_shares.csv"),row.names=FALSE)
    write.csv(fiscal$tariff,file.path(output_dir,"q3_tariff_adjustment.csv"),row.names=FALSE)
    write.csv(spf_cpi_line(result),file.path(output_dir,"q3_cpi_derived.csv"),row.names=FALSE)
    write.csv(spf_ngdp_crosscheck(result),file.path(output_dir,"q3_ngdp_crosscheck.csv"),row.names=FALSE)
    write_spf_diagnostics(result,output_dir,root)
    if(config$tariff_adjustment$enabled) write_spf_effects(result,config_path,output_dir,root)
  }
  result
}

# Weights of calendar years y-1 and y in fiscal-year y inflation under the
# quarterly-levels PCE conversion. FY y growth of four-quarter mean levels
# (Q4 of y-1 through Q3 of y) weights the quarterly growth rates of Q1 of y-1
# through Q3 of y by 1,2,3,4,3,2,1 quarters out of 4. A calendar Q4/Q4 rate
# spread evenly over its four quarters (the path's within-year rule) therefore
# enters with weight (1+2+3+4)/16 for y-1 and (3+2+1)/16 for y, exact in log
# growth.
spf_fy_weights_q4q4 <- function() c(previous=sum(1:4)/16,current=sum(3:1)/16)

# Calendar-year CPI-minus-PCE gaps from the survey: annual Q4/Q4 medians where
# both exist, CPI5YR-PCE5YR through the five-year horizon, and
# CPI05YF05-PCE05YF05 thereafter (held beyond its 2031-2035 horizon).
spf_cpi_pce_gaps <- function(survey_data,years) {
  sy<-as.integer(substr(survey_data$survey,1,4)); a<-survey_data$annual; lr<-survey_data$long_run
  for(s in c("CPI5YR","PCE5YR","CPI05YF05","PCE05YF05")) if(!s %in% names(lr) || !is.finite(lr[[s]])) stop("Missing SPF long-run median for the CPI line: ",s)
  if(is.null(a$CPI) || is.null(a$PCE)) stop("Missing SPF annual CPI/PCE medians for the CPI line")
  both<-intersect(names(a$CPI),names(a$PCE))
  out<-data.frame(year=years,gap=NA_real_,source=NA_character_)
  for(i in seq_along(years)) {
    y<-years[i]; key<-as.character(y)
    if(key %in% both) {
      k<-LETTERS[y-sy+1L]
      out$gap[i]<-a$CPI[[key]]-a$PCE[[key]]; out$source[i]<-paste0("CY",y," CPI",k,"-PCE",k," (Q4/Q4)")
    } else if(y<=sy+4L) {
      if(y<sy) stop("CPI line calendar year ",y," precedes the survey year")
      out$gap[i]<-lr[["CPI5YR"]]-lr[["PCE5YR"]]; out$source[i]<-paste0("CY",y," CPI5YR-PCE5YR (",sy,"-",sy+4L,")")
    } else {
      out$gap[i]<-lr[["CPI05YF05"]]-lr[["PCE05YF05"]]
      out$source[i]<-paste0("CY",y," CPI05YF05-PCE05YF05 (",sy+5L,"-",sy+9L,if(y>sy+9L) ", held" else "",")")
    }
  }
  if(any(!is.finite(out$gap)) || anyNA(out$source)) stop("Incomplete CPI-PCE gap path")
  out
}

# Fiscal-year CPI inflation = construction fiscal-year PCE inflation (row 64)
# + the survey CPI-PCE gap converted to fiscal years with the PCE weights.
spf_cpi_line <- function(result) {
  config<-result$config; rows<-result$construction$rows
  years<-config$window$first_forecast_year:config$window$end_year
  pce<-rows$r64_calculated_pce[match(years,rows$year)]
  if(length(pce)!=length(years) || any(!is.finite(pce))) stop("Missing fiscal-year PCE inflation for the CPI line")
  w<-spf_fy_weights_q4q4()
  cy<-spf_cpi_pce_gaps(result$inputs$survey_data,(min(years)-1L):max(years))
  prev<-match(years-1L,cy$year); cur<-match(years,cy$year)
  gap<-w[["previous"]]*cy$gap[prev]+w[["current"]]*cy$gap[cur]
  source<-paste0(w[["previous"]],"*[",cy$source[prev],"] + ",w[["current"]],"*[",cy$source[cur],"]")
  out<-data.frame(year=years,pce_fy=pce,cpi_pce_gap=gap,cpi_fy=pce+gap,gap_source=source)
  if(anyNA(out) || any(!is.finite(unlist(out[c("pce_fy","cpi_pce_gap","cpi_fy")])))) stop("Incomplete derived CPI line")
  out
}

# SPF nominal GDP medians against the solved nominal GDP. Reported only.
spf_ngdp_crosscheck <- function(result) {
  config<-result$config; H<-config$window$first_forecast_year-1L; F<-H+1L
  p<-result$inputs$survey_data; sy<-as.integer(substr(p$survey,1,4))
  q<-p$quarterly$NGDP; a<-p$annual$NGDP; w<-config$constants$fy_weight
  # BEA's last_quarter level is the history year's Q3. Its survey suffix is 2
  # in a third-quarter survey of that year and 1 in a fourth-quarter one; the
  # first forecast year's quarters follow it (spf_first_year_suffixes).
  base<-spf_history_last_quarter_suffix(p$survey,H)
  if(base<1L || base>6L) stop("Nominal GDP cross-check: survey ",p$survey," does not cover the history year's last quarter ",H,"Q3 (suffix ",base,")")
  fy<-spf_first_year_suffixes(p$survey,F)
  need<-as.character(c(base,fy))
  if(is.null(q) || any(!need %in% names(q)) || any(!is.finite(q[need]))) stop("Missing SPF quarterly NGDP",base,"-NGDP",fy[4]," for the nominal GDP cross-check")
  if(is.null(a) || any(!c(as.character(F-1L),as.character(F)) %in% names(a))) stop("Missing SPF annual NGDP for CY",F-1L,"-",F)
  bea<-result$inputs$actuals_data$boundary$last_quarter$gdp_nominal
  if(length(bea)!=1L || !is.finite(bea)) stop("Missing actuals.boundary.last_quarter.gdp_nominal")
  hist<-result$history$hist_data; sol<-result$calibration$unforced
  fy_actual<-hist[["GDP$"]][hist$year==H]
  model<-setNames(c(fy_actual,sol[["GDP$"]][match(c(F,F+1L),sol$year)]),c(H,F,F+1L))
  if(any(!is.finite(model))) stop("Missing model nominal GDP FY",H,"-",F+1L)
  spf_fy<-mean(bea*q[as.character(fy)]/q[[as.character(base)]])
  # Calendar year y is Q1-Q4 of y: three quarters of FY y and Q4 from FY y+1.
  cy<-function(y) w*model[[as.character(y)]]+(1-w)*model[[as.character(y+1L)]]
  out<-data.frame(comparison=c(paste0("FY",F),paste0("CY",F)),
    spf_level=c(spf_fy,a[[as.character(F)]]),spf_base_level=c(fy_actual,a[[as.character(F-1L)]]),
    model_level=c(model[[as.character(F)]],cy(F)),model_base_level=c(fy_actual,cy(H)),
    spf_method=c(paste0("BEA ",H,"Q3 nominal GDP x SPF NGDP",fy[1],"-NGDP",fy[4]," / NGDP",base,", mean of ",H,"Q4-",F,"Q3, over FY",H," actual"),
      paste0("SPF NGDP",LETTERS[F-sy+1L],"/NGDP",LETTERS[F-sy]," annual-average levels")),
    model_method=c(paste0("solved GDP$ FY",F," over FY",H," actual"),
      paste0("CY y level = ",w,"*FY y + ",1-w,"*FY y+1 solved GDP$ (FY",H," actual)")))
  out$spf_growth<-100*(out$spf_level/out$spf_base_level-1)
  out$model_growth<-100*(out$model_level/out$model_base_level-1)
  out$difference_pp<-out$model_growth-out$spf_growth
  out<-out[c("comparison","spf_level","spf_base_level","spf_growth","model_level","model_base_level","model_growth","difference_pp","spf_method","model_method")]
  if(anyNA(out) || any(!is.finite(unlist(out[sapply(out,is.numeric)])))) stop("Incomplete nominal GDP cross-check")
  out
}

write_spf_diagnostics <- function(result,output_dir,root=find_calibration_root()) {
  q1_config<-load_spf_config(file.path(root,"calibration/config/spf_2026q1.yaml"))
  q1<-spf_q1_attribution(file.path(root,"calibration/config/spf_2026q1.yaml"),root)
  typed_q1<-construct_spf(read_spf_construction_inputs(FALSE,q1_config,root))
  typed_inputs<-result$inputs; typed_inputs$rules$pce_fy_conversion<-"typed"
  typed_q3<-construct_spf(typed_inputs)
  out<-result$construction
  tables<-list(q1_survey_inputs=q1$inputs$survey_data$provenance,
    q3_pce_parameters=data.frame(parameter=c("asymptote","amplitude","decay"),
      before=unname(typed_q3$derived$pce),after=unname(out$derived$pce)),
    q1_attribution=q1$table,q1_pce_trials=q1$construction$pce_fit$trials,
    q3_pce_trials=out$pce_fit$trials,q3_construction=out$rows,
    annual_level_growth=result$inputs$annual_level_growth,suffix_alignment=result$inputs$suffix_alignment)
  golden<-read.csv(file.path(root,"calibration/golden/spf_construction_q1.csv"))
  formulas<-golden[golden$sheet=="spf_26q1" & golden$formula!="",]
  values<-c(q1_typed_max_error=max(abs(typed_q1$cells[formulas$cell]-as.numeric(formulas$value))),
    q1_lf=q1$construction$derived$lf_increment,q1_plateau=q1$construction$derived$productivity_plateau,
    q1_asymptote=unname(q1$construction$derived$pce[1]),q1_amplitude=unname(q1$construction$derived$pce[2]),
    q1_decay=unname(q1$construction$derived$pce[3]),q1_pce_objective=q1$construction$objectives[["S64"]],
    q1_inflation_delta=q1$mapped$user_deltas$user_delta_pistar[1],
    q1_potential_anchor=q1$mapped$construction_implied_potential_anchor,
    q1_mean_growth=mean(q1$construction$rows$r52_growth_hybrid[match(q1$mapped$forced_targets$year,q1$construction$rows$year)]),
    q3_mean_growth=mean(out$rows$r52_growth_hybrid[-1]),
    roundtrip=result$calibration$max_abs_roundtrip_error,
    q3_pgdp_crosscheck=result$inputs$pgdp_boundary_crosscheck,
    q3_first_pi=result$calibration$unforced$PI[1],
    q3_lf_increment=out$derived$lf_increment,q3_productivity_decay=out$derived$productivity_decay,
    q3_rgdp10_target=result$inputs$long_run$RGDP10)
  # Under the solve rule this window mean equals RGDP10 by construction; under
  # the derived rule it is an independent check against the survey.
  values<-c(values,
    q3_rgdp10_window_growth_forced=spf_window_growth(result,"forced"),
    q3_rgdp10_window_growth_unforced=spf_window_growth(result,"unforced"))
  tables$summary<-data.frame(metric=names(values),value=unname(values))
  for(name in names(tables)) {
    if(is.null(tables[[name]])) stop("Missing SPF diagnostic table: ",name)
    write.csv(tables[[name]],file.path(output_dir,paste0(name,".csv")),row.names=FALSE)
  }
  invisible(names(tables))
}

spf_effect_tables <- function(before,after) {
  b<-before$calibration$unforced; a<-after$calibration$unforced
  if(!identical(b$year,a$year)) stop("Fiscal effect comparison years differ")
  flows<-function(sol,version) {
    receipts<-sol$rgfr_star/100*sol[["GDP$star"]]
    outlays<-sol$rgfop_star/100*sol[["GDP$star"]]
    data.frame(year=sol$year,version=version,rgfr_star=sol$rgfr_star,rgfop_star=sol$rgfop_star,
      receipts_B=receipts,receipts_pct_GDP=100*receipts/sol[["GDP$"]],
      primary_outlays_B=outlays,primary_outlays_pct_GDP=100*outlays/sol[["GDP$"]],
      primary_balance_B=sol$BUDP,NI_B=sol$NI,BUD_B=sol$BUD,D_pct_GDP=sol$D_pct_GDP)
  }
  effects<-rbind(flows(a,"after"),flows(b,"before"))
  effects<-effects[order(effects$year,effects$version),]
  rownames(effects)<-NULL
  cumulative<-data.frame(version=c("before","after"),primary_balance_B=c(sum(b$BUDP),sum(a$BUDP)),
    deficit_B=c(-sum(b$BUD),-sum(a$BUD)))
  br<-before$calibration$calibrated_resid; ar<-after$calibration$calibrated_resid
  residuals<-data.frame(year=ar$year,epsxgap_before=br$epsxgap,epsxgap_after=ar$epsxgap,
    epsxgap_change=ar$epsxgap-br$epsxgap)
  for(v in setdiff(names(ar),c("year","epsxgap"))) residuals[[paste0(v,"_change")]]<-ar[[v]]-br[[v]]
  psi<-a$LF_fb+a$PROD_fb; s<-after$fiscal$shares
  psi_difference<-psi*(1-1/s$q)
  psi_table<-data.frame(year=a$year,psi=psi,psi_not_divided_difference_pp=psi_difference,
    outlay_difference_B=psi_difference/100*a[["GDP$star"]])
  static_balance<-(s$rgfr_star_SPF-(s$rgfop_star_CBO+psi)/s$q)/100*a[["GDP$star"]]
  difference<-a$BUDP-static_balance
  static<-data.frame(year=a$year,static_primary_balance_B=static_balance,solved_primary_balance_B=a$BUDP,
    difference_B=difference,psi_contribution_B=-psi_table$outlay_difference_B,
    remaining_B=difference+psi_table$outlay_difference_B,NI_before_B=b$NI,NI_after_B=a$NI)
  list(effects=effects,cumulative=cumulative,residual_changes=residuals,
    psi_difference=psi_table,static_comparison=static)
}

write_spf_effects <- function(result,config_path,output_dir,root=find_calibration_root()) {
  path<-tempfile(fileext=".yaml"); on.exit(unlink(path),add=TRUE)
  # Retain numeric literals when changing switches for the comparison runs.
  disabled<-sub("^  enabled: true$","  enabled: false",readLines(config_path))
  config<-yaml::read_yaml(text=paste(disabled,collapse="\n"))
  if(config$tariff_adjustment$enabled || config$fiscal_rule!="R4_O1") stop("Effect comparison requires R4_O1 with tariffs disabled")
  writeLines(disabled,path)
  r4<-run_spf_calibration(path,root=root)
  current_config<-sub("^fiscal_rule: R4_O1$","fiscal_rule: current_block",disabled)
  if(yaml::read_yaml(text=paste(current_config,collapse="\n"))$fiscal_rule!="current_block") stop("Effect comparison requires current_block")
  writeLines(current_config,path)
  current<-run_spf_calibration(path,root=root)
  comparisons<-list(fiscal_rule=spf_effect_tables(current,r4),tariff=spf_effect_tables(r4,result))
  written<-character()
  for(comparison in names(comparisons)) for(table in names(comparisons[[comparison]])) {
    name<-paste0("effect_",comparison,"_",table,".csv")
    write.csv(comparisons[[comparison]][[table]],file.path(output_dir,name),row.names=FALSE)
    written<-c(written,name)
  }
  old<-list.files(output_dir,pattern="^step4c_.*\\.csv$",full.names=TRUE)
  if(length(old) && any(!file.remove(old))) stop("Could not remove old step4c effect files")
  cat("Effect files written:",paste(written,collapse=", "),"\n")
  invisible(written)
}

spf_cbo_potential <- function(base,ex,config,root=find_calibration_root()) {
  source("model/v1_8/presim_block.R",local=TRUE)
  H<-config$window$first_forecast_year-1L; E<-config$window$end_year
  extended<-build_ltbo_calibration_inputs(end_year=E,root=root)
  for(y in seq.int(max(base$year)+1L,E)) {
    lag<-base[base$year==y-1L,,drop=FALSE]; b<-ex[ex$year==y,,drop=FALSE]
    if(nrow(lag)!=1L || nrow(b)!=1L) stop("Missing potential extension year ",y)
    pre<-compute_presim_deterministic_v1_8(list(glqstar=b$glqstar,glfstar=b$glfstar,UN_path=b$UN,PISTAR=b$pistar),
      list(UN_lag=lag$UN,LFstar_lag=lag$LFstar,LQstar_lag=lag$LQstar,GDPstar_lag=lag$GDPstar,`GDP$star2_lag`=lag[["GDP$star2"]]))
    pi<-extended$forced_targets$PI[extended$forced_targets$year==y]
    nextrow<-lag; nextrow$year<-y; nextrow$GDPstar<-pre$GDPstar; nextrow$UN<-b$UN
    nextrow$PGDP<-lag$PGDP*(1+pi/100); nextrow[["GDP$star"]]<-nextrow$GDPstar*nextrow$PGDP/100
    nextrow$LFstar<-pre$LFstar; nextrow$LQstar<-pre$LQstar; nextrow[["GDP$star2"]]<-pre[["GDP$star2"]]
    base<-rbind(base,nextrow)
  }
  base[match(H:E,base$year),]
}

spf_potential_split <- function(result,root=find_calibration_root()) {
  H<-result$config$window$first_forecast_year-1L; E<-result$config$window$end_year
  years<-H:E
  cb<-spf_cbo_potential(result$history$canonical,result$inputs$baseline$exog,result$config,root)
  anchor<-result$history$hist_data[result$history$hist_data$year==H,]; sp<-result$calibration$unforced
  real<-c(anchor$GDPstar,sp$GDPstar); nominal<-c(anchor[["GDP$star"]],sp[["GDP$star"]])
  ratio<-real/cb$GDPstar; definition<-rep(ratio[1],length(years))
  data.frame(year=years,cbo_real_potential=cb$GDPstar,spf_real_potential=real,ratio=ratio,
    definitional_factor=definition,behavioral_factor=ratio/definition,
    cbo_nominal_potential=cb[["GDP$star"]],spf_nominal_potential=nominal,
    cbo_price_index=cb$PGDP,spf_price_index=c(anchor$PGDP,sp$PGDP))
}

spf_q1_attribution <- function(config_path,root=find_calibration_root()) {
  config<-load_spf_config(config_path); base<-read_spf_baseline(config,root)
  snapshot<-function(cfg) {
    inp<-read_spf_construction_inputs(TRUE,cfg,root); out<-construct_spf(inp)
    mapped<-map_spf_to_blsmm(out,base$exog,base$history,cfg$mapping,create_forcing_spec,create_user_deltas)
    list(inputs=inp,construction=out,mapped=mapped)
  }
  current<-snapshot(config); causes<-list()
  for(group in c("forced_targets","user_deltas")) {
    causes[[group]]<-lapply(current$mapped[[group]],function(x) rep("source rounding",length(x)))
  }
  labels<-c(labor_force="labor-force fit increment replaced by zero rule",
    productivity="typed productivity plateau replaced by PROD10 mean rule",
    pce_tail="typed PCE tail replaced by survey-asymptote fit rule",
    inflation_anchor="typed inflation anchor replaced by survey long-run rule",
    output_gap="solver tail replaced by LTBO decay rule",
    potential_anchor="history gap replaced by Okun on actual unemployment")
  derived<-config
  # A sequential bridge records the last rule that actually moves each output.
  # Upstream rule effects remain in the resulting level; labels identify the
  # rule responsible for the final difference, rather than a year lookup.
  for(rule in names(labels)) {
    derived$rules[[rule]]<-"derived"; next_result<-snapshot(derived)
    for(group in c("forced_targets","user_deltas")) for(v in names(causes[[group]])) {
      moved<-abs(next_result$mapped[[group]][[v]]-current$mapped[[group]][[v]])>1e-12
      causes[[group]][[v]][moved]<-labels[[rule]]
    }
    current<-next_result
  }
  inp<-current$inputs; out<-current$construction; m<-current$mapped
  mg<-read.csv(file.path(root,"calibration/golden/spf_model.csv")); ug<-read.csv(file.path(root,"calibration/golden/spf_user_deltas.csv"))
  rows<-list()
  add<-function(variable,year,value,typed,cause) {
    rows[[length(rows)+1L]]<<-data.frame(variable,year,derived=value,typed,difference=value-typed,cause=ifelse(value==typed,"unchanged",cause))
  }
  years<-m$forced_targets$year
  for(v in setdiff(names(m$forced_targets),"year")) {
    g<-mg[mg$section=="forced_value" & mg$variable==v,]
    if(!identical(as.integer(g$year),as.integer(years))) stop("Q1 attribution golden years mismatch: ",v)
    add(v,years,m$forced_targets[[v]],g$value,causes$forced_targets[[v]])
  }
  for(v in names(m$user_deltas)) {
    g<-ug[ug$variable==v,]
    if(!identical(as.integer(g$year),as.integer(years))) stop("Q1 attribution golden delta years mismatch: ",v)
    add(v,years,m$user_deltas[[v]],g$value,causes$user_deltas[[v]])
  }
  H<-config$window$first_forecast_year-1L
  typed<-construct_spf(read_spf_construction_inputs(FALSE,config,root))
  add("history_xgap",H,out$rows$r50_hybrid_output_gap[out$rows$year==H],
    typed$rows$r50_hybrid_output_gap[typed$rows$year==H],labels[["potential_anchor"]])
  list(table=do.call(rbind,rows),inputs=inp,construction=out,mapped=m)
}

if(sys.nframe()==0L) {
  args<-commandArgs(TRUE)
  if(length(args)!=2L) stop("Usage: Rscript --vanilla calibration/R/spf_history_row.R CONFIG OUTPUT_DIR")
  result<-run_spf_calibration(args[1],args[2])
  cat("Maximum endogenous round-trip error:",format(result$calibration$max_abs_roundtrip_error,digits=16),"\n")
}
