# Rate-only fiscal comparisons on the packaged PGPF baseline.
source("calibration/R/spf_baseline_package.R")

spf_feb_cbo_rates <- function(years,root=find_calibration_root()) {
  path<-file.path(root,"data/baselines/cbo_2026_02/scenario_results_baseline.csv")
  if(!file.exists(path)) stop("Missing February CBO rate path: ",path)
  canonical<-read.csv(path,check.names=FALSE)
  columns<-c("RF","MPE10","TP")
  spf_required(canonical,c("year",columns),"canonical February CBO rates")
  if(anyDuplicated(canonical$year)) stop("Duplicate years in February CBO rate path")
  rates<-canonical[match(years,canonical$year),c("year",columns),drop=FALSE]
  tail_years<-years[years>max(canonical$year)]
  if(length(tail_years)) {
    ext<-build_ltbo_calibration_inputs(end_year=max(years),root=root)$forced_targets
    i<-match(tail_years,ext$year)
    if(anyNA(i)) stop("Missing LTBO February CBO rate extension years")
    rates[years %in% tail_years,]<-ext[i,c("year",columns),drop=FALSE]
  }
  spf_required(rates,c("year",columns),"February CBO rates")
  if(!identical(as.integer(rates$year),as.integer(years))) stop("February CBO rate years differ")
  rownames(rates)<-NULL
  rates
}

run_spf_rate_analysis <- function(package,config,output_dir,root=find_calibration_root()) {
  if(missing(config) || is.null(config$rate_benchmark)) stop("Missing SPF config section: rate_benchmark")
  sensitivity_pp<-1
  baseline<-spf_package_scenario(package,list(id="rate_reference"))
  years<-baseline$year; n<-length(years)
  targets<-baseline[c("year","xgap","U","PI","RF","MPE10","TP")]
  rates<-spf_feb_cbo_rates(years,root)
  paths<-list(feb_cbo=targets,plus_1pp=targets,minus_1pp=targets)
  for(v in c("RF","MPE10","TP")) paths$feb_cbo[[v]]<-rates[[v]]
  for(name in c("plus_1pp","minus_1pp")) {
    shift<-if(name=="plus_1pp") sensitivity_pp else -sensitivity_pp
    paths[[name]]$RF<-targets$RF+shift; paths[[name]]$MPE10<-targets$MPE10+shift
  }
  runs<-list(); tables<-list()
  for(name in names(paths)) {
    fs<-build_ltbo_forcing_spec(paths[[name]],create_forcing_spec,
      forced=c("xgap","U","PI","RF","MPE10","TP"))
    run<-spf_package_scenario(package,list(id=name,forcing_spec=fs))
    if(!all(run$solver_converged)) stop("Rate solve failed: ",name)
    for(v in c("xgap","U","PI"))
      if(max(abs(run[[v]]-baseline[[v]]))>=1e-6) stop("Rate analysis moves fixed macro path ",v,": ",name)
    runs[[name]]<-run
    # The prior-release effect is SPF minus February CBO; sensitivity runs
    # are the changed-rate solution minus SPF. BUD is reported as a deficit.
    a<-if(name=="feb_cbo") baseline else run
    b<-if(name=="feb_cbo") run else baseline
    comparison<-if(name=="feb_cbo") "spf_minus_feb_cbo" else name
    annual<-data.frame(comparison=comparison,aggregation="annual",year=years,
      NI=a$NI-b$NI,BUD=b$BUD-a$BUD,D=a$D-b$D,
      D_pct_GDP=a$D_pct_GDP-b$D_pct_GDP,RG=a$RG-b$RG,
      RF=a$RF-b$RF,MPE10=a$MPE10-b$MPE10,TP=a$TP-b$TP,R10=a$R10-b$R10)
    cumulative<-tail(annual,1); cumulative$aggregation<-"FY2027-2036 cumulative flows; terminal stocks and rates"
    cumulative$NI<-sum(annual$NI); cumulative$BUD<-sum(annual$BUD)
    tables[[name]]<-rbind(annual,cumulative)
  }
  table<-do.call(rbind,tables); rownames(table)<-NULL
  table$dollar_unit<-"billions of current dollars"
  table$rate_unit<-"percentage points"
  table$BUD_definition<-"change in deficit = negative change in model BUD balance"
  wide<-spf_rate_analysis_wide(table)
  notes<-spf_rate_benchmark(table,config,sensitivity_pp)
  if(!missing(output_dir)) {
    dir.create(output_dir,recursive=TRUE,showWarnings=FALSE)
    write.csv(wide,file.path(output_dir,"rate_analysis.csv"),row.names=FALSE,na="")
    write.csv(notes,file.path(output_dir,"rate_analysis_notes.csv"),row.names=FALSE,na="")
  }
  list(table=table,wide=wide,notes=notes,baseline=baseline,runs=runs,feb_cbo_rates=rates)
}

# One row per comparison and measure, fiscal years across. The cumulative
# column sums flows only; the FY2036 column already holds the end-of-window
# change in debt, debt/GDP, and the effective rate.
spf_rate_analysis_wide <- function(table) {
  measures<-data.frame(column=c("NI","BUD","D","D_pct_GDP","RG"),
    measure=c("net interest","deficit","debt held by the public","debt/GDP","effective interest rate on debt (RG)"),
    unit=c(rep("billions of current dollars",3),"percentage points of GDP","percentage points"),
    flow=c(TRUE,TRUE,FALSE,FALSE,FALSE),stringsAsFactors=FALSE)
  annual<-table[table$aggregation=="annual",]; years<-sort(unique(annual$year))
  window<-paste0("FY",min(years),"-",max(years)," cumulative")
  rows<-list()
  for(name in unique(table$comparison)) for(i in seq_len(nrow(measures))) {
    a<-annual[annual$comparison==name,]
    if(!identical(as.integer(a$year),as.integer(years))) stop("Rate analysis years differ: ",name)
    values<-a[[measures$column[i]]]
    row<-data.frame(comparison=name,measure=measures$measure[i],unit=measures$unit[i],stringsAsFactors=FALSE)
    for(j in seq_along(years)) row[[paste0("FY",years[j])]]<-values[j]
    row[[window]]<-if(measures$flow[i]) sum(values) else NA_real_
    rows[[length(rows)+1L]]<-row
  }
  out<-do.call(rbind,rows); rownames(out)<-NULL
  out
}

# CBO's 0.1-point rule of thumb, scaled linearly to the sensitivity shift,
# against the +1-point run. Reported only; no gate depends on the ratio.
spf_rate_benchmark <- function(table,config,sensitivity_pp) {
  b<-config$rate_benchmark
  text<-c("citation","scenario","not_comparable")
  numbers<-c("rate_change_pp","first_year","end_year","cumulative_deficit_increase_billions","end_year_deficit_increase_billions")
  for(k in c(text,numbers)) if(is.null(b[[k]]) || length(b[[k]])!=1L) stop("Missing SPF config key: rate_benchmark.",k)
  for(k in text) if(!is.character(b[[k]]) || !nzchar(b[[k]])) stop("Invalid SPF config key: rate_benchmark.",k)
  for(k in numbers) if(!is.numeric(b[[k]]) || !is.finite(b[[k]]) || b[[k]]<=0) stop("Invalid SPF config key: rate_benchmark.",k)
  plus<-table[table$comparison=="plus_1pp" & table$aggregation=="annual",]
  if(!identical(as.integer(range(plus$year)),as.integer(c(b$first_year,b$end_year))))
    stop("Rate benchmark window FY",b$first_year,"-",b$end_year," differs from the run window FY",min(plus$year),"-",max(plus$year))
  scale<-sensitivity_pp/b$rate_change_pp
  window<-paste0("FY",b$first_year,"-",b$end_year)
  cbo<-c(b$cumulative_deficit_increase_billions,b$end_year_deficit_increase_billions)
  blsmm<-c(sum(plus$BUD),plus$BUD[plus$year==b$end_year])
  scaled<-scale*cbo
  dollars<-"billions of current dollars"
  data.frame(
    item=c(paste0("CBO deficit increase, ",window," cumulative, rates +",b$rate_change_pp," pp"),
      paste0("CBO deficit increase, FY",b$end_year,", rates +",b$rate_change_pp," pp"),
      "Linear scaling factor to the sensitivity shift",
      paste0("Scaled CBO deficit increase, ",window," cumulative, rates +",sensitivity_pp," pp"),
      paste0("Scaled CBO deficit increase, FY",b$end_year,", rates +",sensitivity_pp," pp"),
      paste("BLSMM plus_1pp deficit increase,",window,"cumulative"),
      paste0("BLSMM plus_1pp deficit increase, FY",b$end_year),
      paste("BLSMM / scaled CBO,",window,"cumulative"),
      paste0("BLSMM / scaled CBO, FY",b$end_year),
      "CBO scenario","Comparability","Deficit sign","Fixed paths","Cumulative column"),
    value=c(cbo,scale,scaled,blsmm,blsmm/scaled,rep(NA_real_,5)),
    unit=c(dollars,dollars,"ratio",dollars,dollars,dollars,dollars,"ratio","ratio",rep("",5)),
    note=c(b$citation,b$citation,paste(sensitivity_pp,"/",b$rate_change_pp),
      "CBO amount times the scaling factor","CBO amount times the scaling factor",
      "Sum of annual deficit changes in rate_analysis.csv","Annual deficit change in rate_analysis.csv",
      "Computed from this run","Computed from this run",b$scenario,b$not_comparable,
      "Deficit change is the negative of the change in the model BUD balance; positive means a larger deficit",
      "xgap, unemployment, and GDP-price inflation are held at baseline paths; the February CBO comparison swaps RF, MPE10, and TP; sensitivity runs shift RF and MPE10 with TP unchanged",
      paste0("Sums flows (net interest, deficit); blank for debt, debt/GDP, and RG, whose FY",b$end_year," column is the end-of-window change")),
    stringsAsFactors=FALSE)
}
