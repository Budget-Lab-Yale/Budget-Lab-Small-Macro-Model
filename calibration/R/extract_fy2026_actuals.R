# Staged actuals are immutable inputs. Every external read verifies its pin.
source("calibration/R/read_spf_medians.R")
source("calibration/R/spf_fiscal_rule.R")

resolve_spf_private_source <- function(source_id,project_root,root=find_calibration_root()) {
  if(missing(project_root) || !dir.exists(project_root)) stop("Missing project_root for private-source extraction")
  manifest<-read.csv(file.path(root,"calibration/source_manifest.csv"),stringsAsFactors=FALSE)
  entry<-manifest[manifest$source_id==source_id,,drop=FALSE]
  if(nrow(entry)!=1L) stop("Manifest must contain exactly one entry for ",source_id)
  if(!startsWith(entry$path,"../")) stop("Private manifest path must start with ../: ",entry$path)
  # The first ../ leaves the canonical clone and reaches project_root.
  path<-file.path(project_root,substring(entry$path,4L))
  if(!file.exists(path)) stop("Missing private source ",source_id,": ",path)
  if(digest::digest(path,algo="sha256",file=TRUE)!=entry$sha256) stop("SHA-256 mismatch: ",path)
  normalizePath(path,mustWork=TRUE)
}

extract_fy_actuals <- function(config, project_root, root = find_calibration_root(), output_path) {
  if(missing(project_root) || !dir.exists(project_root)) stop("Missing project_root for private-source extraction")
  resolve_private <- function(id) resolve_spf_private_source(id,project_root,root)
  a <- config$actuals
  if (is.null(a)) stop("Missing config actuals")
  required <- c("history_year","prior_year","missing_unemployment_month","nominal_source","mbr_source","mts_source","sources_note","fiscal","benchmarks")
  if (any(!required %in% names(a))) stop("Missing actuals config: ",paste(setdiff(required,names(a)),collapse=", "))
  H <- config$window$first_forecast_year-1L
  if (a$history_year!=H || a$prior_year!=H-1L) stop("Actuals history_year/prior_year mismatch")
  resolve_private(a$sources_note)
  data <- list(); result <- list()
  add <- function(variable,fy,value,unit,source,rule) {
    if(length(value)!=1L || !is.finite(value)) stop("Missing actual ",variable," FY",fy)
    result[[length(result)+1L]] <<- data.frame(variable,fy,value,unit,source,rule)
  }
  read_series <- function(s) {
    path <- resolve_private(paste0("fy_actuals_",s))
    d <- read.csv(path)
    if(!identical(names(d),c("period","value")) || anyDuplicated(d$period)) stop("Invalid period/value input: ",path)
    d
  }
  values <- spf_actual_values
  quarters <- function(fy) c(paste0(fy-1L,"-Q4"),paste0(fy,"-Q",1:3))
  months <- function(fy) c(paste0(fy-1L,"-",month.abb[10:12]),paste0(fy,"-",month.abb[1:9]))
  qs <- c(gdph="GDP",jgdp="PGDP",jc="PCE_index",lxnfa="NFB_index")
  for(s in c(names(qs),"lxeml","lxaml")) data[[s]] <- read_series(s)
  for(fy in c(a$prior_year,H)) {
    for(s in names(qs)) add(qs[[s]],fy,mean(values(data[[s]],quarters(fy),s)),
      if(s=="gdph") "billions chained 2017 dollars" else "2017=100",paste0("fy_actuals_",s),"mean of four fiscal-year quarters")
    employed <- values(data$lxeml,quarters(fy),"lxeml")-values(data$lxaml,quarters(fy),"lxaml")
    add("GDP_per_employed",fy,mean(values(data$gdph,quarters(fy),"gdph")/employed),
        "thousand chained 2017 dollars per civilian", "fy_actuals_gdph;fy_actuals_lxeml;fy_actuals_lxaml","mean of quarterly gdph/(lxeml-lxaml)")
  }
  for(s in c("lr","ffed","fcm10","ftbs3","pdipy")) {
    data[[s]] <- read_series(s)
    for(fy in c(a$prior_year,H)) {
      if(s=="pdipy") {
        add("gross_interest_reported",fy,values(data[[s]],paste0(fy,"-Sep"),s)/1000,"billions current dollars",paste0("fy_actuals_",s),"September FY-to-date; reported only")
      } else {
        miss <- if(s=="lr" && fy==H) a$missing_unemployment_month else character()
        v <- values(data[[s]],months(fy),s,miss)
        add(c(lr="U",ffed="RF",fcm10="R10",ftbs3="TBILL")[[s]],fy,mean(v),"percent",paste0("fy_actuals_",s),paste0("mean of ",length(v)," published months"))
      }
    }
  }
  nom <- read.csv(resolve_private(a$nominal_source))
  if(!identical(names(nom),c("observation_date","GDP"))) stop("Missing nominal GDP observation_date/GDP")
  nom$period <- paste0(substr(nom$observation_date,1,4),"-Q",(as.integer(substr(nom$observation_date,6,7))-1L)%/%3L+1L)
  nom$value <- nom$GDP
  for(fy in c(a$prior_year,H)) add("GDP_nominal",fy,mean(values(nom,quarters(fy),"GDP.csv")),"billions current dollars",a$nominal_source,"mean of four fiscal-year SAAR quarters")
  debt <- read.csv(resolve_private("fy_actuals_debt"))
  for(fy in c(a$prior_year,H)) {
    i <- which(debt$record_date==paste0(fy,"-09-30"))
    if(length(i)!=1L) stop("Missing Treasury September debt FY",fy)
    add("D",fy,as.numeric(debt$debt_held_public_amt[i])/1e9,"billions current dollars","fy_actuals_debt","September 30 debt held by the public / 1e9")
  }
  mbr <- readLines(resolve_private(a$mbr_source),warn=FALSE)
  for(v in names(a$fiscal)) {
    label <- c(receipts="^ Receipts +",outlays="^ Outlays +",deficit="^ Deficit",net_interest="^ Net Interest on the Public Debt")[[v]]
    i <- which(grepl(label,mbr))[1]
    if(is.na(i)) stop("Missing MBR label: ",v)
    tokens <- regmatches(mbr[i],gregexpr("[0-9]+(?:,[0-9]{3})*",mbr[i],perl=TRUE))[[1]]
    value <- as.numeric(gsub(",","",tokens[2]))
    if(!is.finite(value) || value!=a$fiscal[[v]]) stop("MBR benchmark miss ",v,": ",mbr[i])
    variable<-if(v=="net_interest") "mbr_agency_net_interest_reported" else v
    rule<-paste0("report.txt line ",i,": ",trimws(mbr[i]))
    if(v=="net_interest") rule<-paste0(rule,"; agency concept, different from function 900; reference only")
    add(variable,H,value,"billions current dollars",a$mbr_source,rule)
  }
  mts<-read.csv(resolve_private(a$mts_source),stringsAsFactors=FALSE)
  required<-c("record_date","classification_desc","current_fytd_rcpt_outly_amt","prior_fytd_rcpt_outly_amt","parent_id","classification_id","table_nbr")
  if(any(!required %in% names(mts))) stop("Missing MTS columns: ",paste(setdiff(required,names(mts)),collapse=", "))
  if(any(mts$record_date!=paste0(H,"-09-30")) || any(mts$table_nbr!=9L)) stop("MTS record_date/table_nbr mismatch")
  ni<-which(mts$classification_desc=="Net Interest")
  if(length(ni)!=1L) stop("Expected exactly one MTS Net Interest row")
  for(fy in c(a$prior_year,H)) {
    column<-if(fy==H) "current_fytd_rcpt_outly_amt" else "prior_fytd_rcpt_outly_amt"
    add("net_interest",fy,as.numeric(mts[[column]][ni])/1e9,"billions current dollars",a$mts_source,
      paste0("MTS Table 9 Net Interest; function 900; ",column," / 1e9"))
    for(v in c("outlays","receipts")) {
      parent<-which(mts$classification_desc==if(v=="outlays") "Net Outlays" else "Receipts")
      if(length(parent)!=1L) stop("Missing unique MTS parent: ",v)
      total<-which(mts$classification_desc=="Total" & mts$parent_id==mts$classification_id[parent])
      if(length(total)!=1L) stop("Missing unique MTS total: ",v)
      value<-as.numeric(mts[[column]][total])/1e9
      if(fy==H && abs(value-a$fiscal[[v]])>0.5) stop("MTS/MBR reconciliation miss ",v,": ",value," vs ",a$fiscal[[v]])
      add(paste0("mts_",v,"_reconciliation"),fy,value,"billions current dollars",a$mts_source,
        paste0("MTS Table 9 Total under ",mts$classification_desc[parent],"; ",column," / 1e9; reconciliation only"))
    }
  }
  cbo_ni<-read_spf_budget_series("cbo_budget","Table 1-1","Net interest",a$prior_year,root)
  prior_ni<-result[[which(vapply(result,function(x) x$variable=="net_interest" && x$fy==a$prior_year,logical(1)))]]$value
  if(abs(prior_ni-cbo_ni)>0.5) stop("MTS/CBO prior-year net interest benchmark miss: ",prior_ni," vs ",cbo_ni)
  add("cbo_prior_net_interest_benchmark",a$prior_year,cbo_ni,"billions current dollars","cbo_budget",
      "Table 1-1 Net interest in billions of dollars; independent check against MTS within 0.5")
  out <- do.call(rbind,result)
  # Pin only summaries needed by public construction, without exporting raw series.
  quarterly<-function(s,q) {
    current<-values(data[[s]],paste0(H,"-Q",q),s)
    previous<-values(data[[s]],if(q==1L) paste0(H-1L,"-Q4") else paste0(H,"-Q",q-1L),s)
    100*((current/previous)^4-1)
  }
  last_quarter<-lapply(data[c("gdph","jc","jgdp")],function(d) values(d,paste0(H,"-Q3"),"boundary"))
  # BEA nominal GDP level for the Q3 nominal GDP cross-check; not a solve input.
  last_quarter$gdp_nominal<-values(nom,paste0(H,"-Q3"),"GDP.csv")
  boundary<-list(last_quarter=last_quarter,
    prior_calendar_gdp=mean(values(data$gdph,paste0(H-1L,"-Q",1:4),"gdph")),
    suffix=list(PCE=vapply(1:3,function(q) quarterly("jc",q),numeric(1)),
      UNEMP=vapply(1:3,function(q) mean(values(data$lr,paste0(H,"-",month.abb[(3*q-2):(3*q)]),"lr")),numeric(1))))
  if(is.null(a$boundary)) stop("Missing actuals.boundary summaries; extracted values must be pinned in config")
  if(!isTRUE(all.equal(unlist(a$boundary),unlist(boundary),tolerance=1e-13,check.attributes=FALSE))) stop("Actuals boundary summaries differ from config")
  for(v in names(a$benchmarks)) {
    value <- out$value[out$variable==v & out$fy==H]
    if(length(value)!=1 || abs(value-a$benchmarks[[v]])>0.005) stop("FY actuals benchmark miss ",v,": ",value," vs ",a$benchmarks[[v]])
  }
  stored_path<-file.path(root,config$actuals_file)
  if(file.exists(stored_path)) {
    stored<-read.csv(stored_path,stringsAsFactors=FALSE)
    if(!isTRUE(all.equal(stored,out,tolerance=1e-13,check.attributes=FALSE))) stop("Stale actuals extraction: ",stored_path)
  }
  if(!missing(output_path)) {dir.create(dirname(output_path),recursive=TRUE,showWarnings=FALSE); write.csv(out,output_path,row.names=FALSE)}
  list(values=out,boundary=boundary)
}

if(sys.nframe()==0L) {
  args <- commandArgs(TRUE)
  if(length(args)!=2L) stop("Usage: Rscript --vanilla calibration/R/extract_fy2026_actuals.R CONFIG PROJECT_ROOT")
  config <- yaml::read_yaml(args[1])
  extract_fy_actuals(config,project_root=args[2],output_path=config$actuals_file)
}
