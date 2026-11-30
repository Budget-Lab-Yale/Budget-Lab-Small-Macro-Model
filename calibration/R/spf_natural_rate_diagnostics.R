# Natural-rate switch diagnostics: the selected SPF-natural-rate calibration
# against a CBO-natural-rate calibration of the same inputs. Differences are
# SPF minus CBO. Under rules.labor_force solve, each run solves its own
# increment, and a third run holds the SPF calibration at the CBO run's
# increment. Under derived both increments are zero, so every forced path,
# xgap included, must be unchanged, and mean growth over the RGDP10 window is
# reported in the settings table rather than gated.
source("calibration/R/spf_history_row.R")

spf_natural_rate_diagnostics <- function(result,output_dir,root=find_calibration_root()) {
  config<-result$config
  if(spf_natural_rate_name(config)!="spf") stop("Natural-rate diagnostics require natural_rate: spf in the selected config")
  rule<-config$rules$labor_force
  if(!rule %in% c("solve","derived")) stop("Natural-rate diagnostics require rules.labor_force: solve or derived")
  solve<-rule=="solve"
  cbo_config<-config; cbo_config$natural_rate<-"cbo"
  cbo_inputs<-read_spf_construction_inputs(TRUE,cbo_config,root)
  if(solve) cbo_inputs$lf_increment_solved<-spf_solve_lf_increment(cbo_config,cbo_inputs,root)
  cbo<-spf_calibrate(cbo_config,cbo_inputs,root)
  # The held run is a diagnostic of the increment's effect, not a baseline.
  if(solve) {
    held_inputs<-result$inputs; held_inputs$lf_increment_solved<-cbo$construction$derived$lf_increment
    held<-spf_calibrate(config,held_inputs,root)
  }
  change<-function(old,new,variables) {
    if(!identical(old$year,new$year)) stop("Natural-rate diagnostic years differ")
    spf_required(old,variables,"CBO natural-rate run"); spf_required(new,variables,"SPF natural-rate run")
    out<-data.frame(year=new$year)
    for(v in variables) out[[v]]<-new[[v]]-old[[v]]
    out
  }
  forced_vars<-setdiff(names(result$mapped$forced_targets),"year")
  forced<-change(cbo$mapped$forced_targets,result$mapped$forced_targets,forced_vars)
  residuals<-change(cbo$calibration$calibrated_resid,result$calibration$calibrated_resid,
    setdiff(names(result$calibration$calibrated_resid),"year"))
  fiscal<-change(cbo$calibration$unforced,result$calibration$unforced,c("RG","NI","BUD","D","D_pct_GDP","GDP$"))
  runs<-if(solve) list(cbo=cbo,spf_old_increment_diagnostic=held,spf_resolved=result) else list(cbo=cbo,spf=result)
  settings<-data.frame(run=names(runs),
    natural_rate=c("cbo",rep("spf",length(runs)-1L)),
    lf_increment=vapply(runs,function(x) x$construction$derived$lf_increment,numeric(1)),
    mean_real_growth=vapply(runs,spf_window_growth,numeric(1)),
    roundtrip=vapply(runs,function(x) x$calibration$max_abs_roundtrip_error,numeric(1)),
    stringsAsFactors=FALSE)
  rownames(settings)<-NULL
  verification<-if(solve) {
    target<-result$inputs$long_run$RGDP10
    if(length(target)!=1L || !is.finite(target)) stop("Missing long_run$RGDP10 for natural-rate diagnostics")
    data.frame(
      check=c("forced paths other than xgap unchanged","held increment reproduces CBO-run xgap","mean real growth equals RGDP10"),
      value=c(max(abs(as.matrix(forced[setdiff(forced_vars,"xgap")]))),
        max(abs(held$mapped$forced_targets$xgap-cbo$mapped$forced_targets$xgap)),
        abs(spf_window_growth(result)-target)),
      tolerance=c(1e-12,1e-12,1e-5),type=c("regression","regression","identity"),stringsAsFactors=FALSE)
  } else data.frame(check="forced paths unchanged, xgap included",
    value=max(abs(as.matrix(forced[forced_vars]))),tolerance=1e-12,type="regression",stringsAsFactors=FALSE)
  failed<-verification$check[verification$value>=verification$tolerance]
  if(length(failed)) stop("Natural-rate diagnostic failed: ",paste(failed,collapse="; "))
  out<-list(settings=settings,cbo_forced_paths=cbo$mapped$forced_targets,forced_changes=forced,
    residuals_changes=residuals,fiscal_changes=fiscal,verification=verification)
  if(!missing(output_dir)) {
    dir.create(output_dir,recursive=TRUE,showWarnings=FALSE)
    for(v in names(out)) write.csv(out[[v]],file.path(output_dir,paste0("natural_rate_",v,".csv")),row.names=FALSE)
  }
  out
}
