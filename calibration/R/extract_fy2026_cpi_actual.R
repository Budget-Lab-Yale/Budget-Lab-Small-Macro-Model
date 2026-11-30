# Fiscal-year CPI-U index means from a pinned monthly series, for the PGPF
# concept table's history-year CPI-U row. BLS published no October 2025 CPI
# (2025 lapse in appropriations); a month listed in cpi_actual.interpolated_months
# is the geometric mean of the adjacent months, BEA's treatment for October 2025
# PCE prices. Every other month must be published.
source("calibration/R/extract_fy2026_actuals.R")

spf_cpi_fy_means <- function(d,fy_years,interpolate=character()) {
  if(!identical(names(d),c("period","value")) || anyDuplicated(d$period)) stop("Invalid CPI period/value input")
  months<-function(fy) c(paste0(fy-1L,"-",month.abb[10:12]),paste0(fy,"-",month.abb[1:9]))
  period<-function(y,m) {y<-y+(m-1L)%/%12L; m<-(m-1L)%%12L+1L; paste0(y,"-",month.abb[m])}
  if(!all(interpolate %in% unlist(lapply(fy_years,months)))) stop("Interpolated CPI month outside the fiscal years: ",paste(interpolate,collapse=", "))
  means<-numeric(0); rules<-character(0)
  for(fy in fy_years) {
    p<-months(fy); v<-d$value[match(p,d$period)]
    gap<-intersect(interpolate,p)
    for(m in gap) {
      k<-match(m,p)
      if(is.finite(v[k])) stop("Interpolated CPI month is published: ",m)
      y<-as.integer(substr(m,1,4)); mo<-match(substr(m,6,8),month.abb)
      nb<-d$value[match(c(period(y,mo-1L),period(y,mo+1L)),d$period)]
      if(any(!is.finite(nb))) stop("Missing neighbours for interpolated CPI month ",m)
      v[k]<-sqrt(nb[1]*nb[2])
    }
    if(any(!is.finite(v))) stop("Missing CPI months for FY",fy,": ",paste(p[!is.finite(v)],collapse=", "))
    means[as.character(fy)]<-mean(v)
    rules[as.character(fy)]<-if(length(gap)) paste0("mean of 12 months; ",paste(gap,collapse=", "),
      " (not published by BLS) is the geometric mean of the adjacent months") else "mean of 12 published months"
  }
  list(means=means,rules=rules)
}

extract_fy_cpi_actual <- function(config,project_root,root=find_calibration_root(),output_path) {
  cfg<-config$cpi_actual
  required<-c("file","source","extracted_source","interpolated_months","unit")
  if(is.null(cfg) || any(!required %in% names(cfg))) stop("Missing cpi_actual config: ",paste(setdiff(required,names(cfg)),collapse=", "))
  H<-config$window$first_forecast_year-1L
  d<-read.csv(resolve_spf_private_source(cfg$source,project_root,root),stringsAsFactors=FALSE)
  m<-spf_cpi_fy_means(d,c(H-1L,H),unlist(cfg$interpolated_months))
  out<-data.frame(variable="CPI_U_index",fy=c(H-1L,H),value=unname(m$means),unit=cfg$unit,
    source=cfg$source,rule=unname(m$rules),stringsAsFactors=FALSE)
  stored_path<-file.path(root,cfg$file)
  if(file.exists(stored_path)) {
    stored<-read.csv(stored_path,stringsAsFactors=FALSE)
    if(!isTRUE(all.equal(stored,out,tolerance=1e-13,check.attributes=FALSE))) stop("Stale CPI actual extraction: ",stored_path)
  }
  if(!missing(output_path)) {dir.create(dirname(output_path),recursive=TRUE,showWarnings=FALSE); write.csv(out,output_path,row.names=FALSE)}
  out
}

read_fy_cpi_actual <- function(config,H,root=find_calibration_root()) {
  cfg<-config$cpi_actual
  path<-file.path(root,cfg$file)
  if(!file.exists(path)) stop("Missing CPI actual extraction: ",path)
  if(normalizePath(path,mustWork=TRUE)!=resolve_manifest_source(cfg$extracted_source,root,TRUE))
    stop("CPI actual extraction path differs from manifest: ",path)
  d<-read.csv(path,stringsAsFactors=FALSE)
  v<-function(fy) {x<-d$value[d$variable=="CPI_U_index" & d$fy==fy]; if(length(x)!=1L || !is.finite(x)) stop("Missing CPI_U_index FY",fy); x}
  list(growth=100*(v(H)/v(H-1L)-1),rule=d$rule[d$fy==H])
}

if(sys.nframe()==0L) {
  args<-commandArgs(TRUE)
  if(length(args)!=2L) stop("Usage: Rscript --vanilla calibration/R/extract_fy2026_cpi_actual.R CONFIG PROJECT_ROOT")
  config<-yaml::read_yaml(args[1])
  extract_fy_cpi_actual(config,project_root=args[2],output_path=config$cpi_actual$file)
}
