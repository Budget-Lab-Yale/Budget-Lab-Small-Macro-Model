# History-year (FY2025) actuals for builds whose first forecast year is FY2026,
# in two vintages. Both files use the fy2026_actuals.csv schema.
#
# spring: the vintage available for the 2026 Q1 SPF. Quarterly BEA national
#   accounts series and BLS productivity and employment series, retrieved
#   through Haver Analytics, come from the sheet named Haver in the spring SPF
#   construction workbook (manifest spf_construction); the fiscal-year levels the
#   series do not cover (unemployment, rates, debt, nominal GDP, net interest,
#   deficit) come from the canonical history, data/baselines/cbo_2026_02/blsmm_v1_8_historical.csv.
# current: the November 2026 vintage, from the same staged sources as
#   fy2026_actuals.csv (BEA, BLS, Federal Reserve Board H.15, Treasury, MBR, MTS).
#
# Each run recomputes from the hash-verified sources and stops if a stored
# extraction or the spring config's boundary summaries differ.
source("calibration/R/extract_fy2026_actuals.R")

spf_haver_spring_quarters <- function(project_root,root=find_calibration_root()) {
  path<-resolve_spf_private_source("spf_construction",project_root,root)
  d<-read_cached_sheet(path,"Haver")
  codes<-c(gdph="GDPH@USECON",jgdp="JGDP@USECON",jc="JC@USECON",lxnfa="LXNFA@USECON",lxeml="LXEML@USECON",lxaml="LXAML@USECON")
  header<-which(apply(d,1,function(r) any(r %in% codes)))
  if(length(header)!=1L) stop("Missing unique Haver code header row in ",path)
  periods<-as.character(d[[2]])
  out<-list()
  for(s in names(codes)) {
    col<-which(unlist(d[header,],use.names=FALSE)==codes[[s]])
    if(length(col)!=1L) stop("Missing unique Haver column ",codes[[s]]," in ",path)
    keep<-grepl("^[0-9]{4}[1-4]$",periods) & is.finite(suppressWarnings(as.numeric(d[[col]])))
    p<-periods[keep]
    out[[s]]<-data.frame(period=paste0(substr(p,1,4),"-Q",substr(p,5,5)),value=as.numeric(d[[col]][keep]),stringsAsFactors=FALSE)
  }
  list(path=path,series=out)
}

spf_history_row_canonical <- function(root=find_calibration_root()) {
  h<-read.csv(file.path(root,"data/baselines/cbo_2026_02/blsmm_v1_8_historical.csv"),check.names=FALSE)
  if(anyDuplicated(h$year)) stop("Duplicate years in data/baselines/cbo_2026_02/blsmm_v1_8_historical.csv")
  h
}

extract_fy2025_actuals_spring <- function(config,project_root,root=find_calibration_root(),output_path) {
  a<-config$actuals; H<-config$window$first_forecast_year-1L
  if(a$history_year!=H || a$prior_year!=H-1L) stop("Actuals history_year/prior_year mismatch")
  q<-spf_haver_spring_quarters(project_root,root)
  hist<-spf_history_row_canonical(root)
  result<-list()
  add<-function(variable,fy,value,unit,source,rule) {
    if(length(value)!=1L || !is.finite(value)) stop("Missing spring actual ",variable," FY",fy)
    result[[length(result)+1L]]<<-data.frame(variable,fy,value,unit,source,rule)
  }
  values<-spf_actual_values
  quarters<-function(fy) c(paste0(fy-1L,"-Q4"),paste0(fy,"-Q",1:3))
  qs<-c(gdph="GDP",jgdp="PGDP",jc="PCE_index",lxnfa="NFB_index")
  # Each label names the series' primary source and the retrieval channel.
  primary<-c(gdph="BEA NIPA real GDP",jgdp="BEA NIPA GDP chain price index",jc="BEA NIPA PCE chain price index",
    lxnfa="BLS Productivity and Costs nonfarm business output per hour",
    employed="BEA NIPA real GDP; BLS Productivity and Costs total economy and armed forces employment")
  src<-function(series,codes) paste0(primary[[series]]," (",codes,"; retrieved through Haver Analytics, spring 2026 vintage in spf_construction)")
  for(fy in c(H-1L,H)) {
    for(s in names(qs)) add(qs[[s]],fy,mean(values(q$series[[s]],quarters(fy),s)),
      if(s=="gdph") "billions chained 2017 dollars" else "2017=100",src(s,toupper(s)),"mean of four fiscal-year quarters")
    employed<-values(q$series$lxeml,quarters(fy),"lxeml")-values(q$series$lxaml,quarters(fy),"lxaml")
    add("GDP_per_employed",fy,mean(values(q$series$gdph,quarters(fy),"gdph")/employed),
      "thousand chained 2017 dollars per civilian",src("employed","GDPH, LXEML, LXAML"),"mean of quarterly gdph/(lxeml-lxaml)")
  }
  row<-function(y) {r<-hist[hist$year==y,,drop=FALSE]; if(nrow(r)!=1L) stop("Missing canonical history row ",y); r}
  h<-row(H)
  hs<-"data/baselines/cbo_2026_02/blsmm_v1_8_historical.csv"
  add("U",H,h$U,"percent",hs,paste0("canonical history FY",H," U"))
  add("RF",H,h$RF,"percent",hs,paste0("canonical history FY",H," RF"))
  add("R10",H,h$R10,"percent",hs,paste0("canonical history FY",H," R10"))
  add("GDP_nominal",H,h[["GDP$"]],"billions current dollars",hs,paste0("canonical history FY",H," GDP$"))
  add("D",H,h$D,"billions current dollars",hs,paste0("canonical history FY",H," D"))
  add("net_interest",H,h$NI,"billions current dollars",hs,paste0("canonical history FY",H," NI"))
  add("deficit",H,-h$BUD,"billions current dollars",hs,paste0("negative canonical history FY",H," BUD"))
  add("R10",H-1L,row(H-1L)$R10,"percent",hs,paste0("canonical history row ",H-1L," R10"))
  # The canonical history stores FY2024 fiscal levels in the row labelled 2023
  # (net interest 881, debt 28,196); its FY2025 effective rate pairs them:
  # RG = 100*NI/(0.5*(D(FY2024)+D(FY2025))).
  prior<-row(H-2L)
  implied<-2*100*h$NI/h$RG-h$D
  if(abs(implied-prior$D)>0.5) stop("Canonical FY",H," RG does not pair with the row ",H-2L," debt: ",implied," vs ",prior$D)
  add("D",H-1L,prior$D,"billions current dollars",hs,paste0("canonical history row labelled ",H-2L," (FY",H-1L," debt); FY",H," RG ",format(h$RG,digits=12)," = 100*NI/(0.5*(",prior$D,"+",h$D,"))"))
  out<-do.call(rbind,result)
  gdp_gap<-out$value[out$variable=="GDP" & out$fy==H]-h$GDP
  pgdp_gap<-out$value[out$variable=="PGDP" & out$fy==H]-h$PGDP
  if(abs(gdp_gap)>0.01 || abs(pgdp_gap)>1e-9) stop("Spring FY",H," GDP/PGDP differ from the canonical history: ",gdp_gap,", ",pgdp_gap)
  # Boundary summaries: first forecast year's actual quarter, the history
  # year's PCE quarters, the history-year means the boundary chains divide by,
  # calendar-year GDP for the annual-level diagnostic, and the suffix check.
  F<-H+1L; first<-paste0(H,"-Q4")
  growth<-function(s,p) {
    prev<-c("Q1"="Q4","Q2"="Q1","Q3"="Q2","Q4"="Q3")[[substr(p,6,7)]]
    yr<-as.integer(substr(p,1,4))-(prev=="Q4")
    100*((values(q$series[[s]],p,s)/values(q$series[[s]],paste0(yr,"-",prev),s))^4-1)
  }
  boundary<-list(
    first_year_quarters=list(gdph=values(q$series$gdph,first,"gdph"),jc=values(q$series$jc,first,"jc"),jgdp=values(q$series$jgdp,first,"jgdp")),
    history_quarters=list(jc=values(q$series$jc,quarters(H),"jc")),
    history_year_means=list(GDP=out$value[out$variable=="GDP" & out$fy==H],PCE_index=out$value[out$variable=="PCE_index" & out$fy==H],
      PGDP=out$value[out$variable=="PGDP" & out$fy==H]),
    prior_calendar_gdp=mean(values(q$series$gdph,paste0(H,"-Q",1:4),"gdph")),
    suffix=list(PCE=vapply(paste0(H,"-Q",2:4),function(p) growth("jc",p),numeric(1))))
  stored<-config$actuals$boundary
  for(key in names(boundary)) if(!isTRUE(all.equal(unlist(stored[[key]]),unlist(boundary[[key]]),tolerance=1e-13,check.attributes=FALSE)))
    stop("Spring boundary summary differs from config: actuals.boundary.",key)
  stored_path<-file.path(root,config$actuals_file)
  if(file.exists(stored_path)) {
    old<-read.csv(stored_path,stringsAsFactors=FALSE)
    if(!isTRUE(all.equal(old,out,tolerance=1e-13,check.attributes=FALSE))) stop("Stale spring actuals extraction: ",stored_path)
  }
  if(!missing(output_path)) write.csv(out,output_path,row.names=FALSE)
  list(values=out,boundary=boundary)
}

extract_fy2025_actuals_current <- function(config,project_root,root=find_calibration_root(),output_path,fall_actuals="calibration/inputs/fy2026_actuals.csv") {
  H<-config$window$first_forecast_year-1L
  resolve_private<-function(id) resolve_spf_private_source(id,project_root,root)
  read_series<-function(s) {
    d<-read.csv(resolve_private(paste0("fy_actuals_",s)))
    if(!identical(names(d),c("period","value")) || anyDuplicated(d$period)) stop("Invalid period/value input: ",s)
    d
  }
  values<-spf_actual_values
  quarters<-function(fy) c(paste0(fy-1L,"-Q4"),paste0(fy,"-Q",1:3))
  months<-function(fy) c(paste0(fy-1L,"-",month.abb[10:12]),paste0(fy,"-",month.abb[1:9]))
  result<-list()
  add<-function(variable,fy,value,unit,source,rule) {
    if(length(value)!=1L || !is.finite(value)) stop("Missing current actual ",variable," FY",fy)
    result[[length(result)+1L]]<<-data.frame(variable,fy,value,unit,source,rule)
  }
  data<-list(); qs<-c(gdph="GDP",jgdp="PGDP",jc="PCE_index",lxnfa="NFB_index")
  for(s in c(names(qs),"lxeml","lxaml","lr","ffed","fcm10")) data[[s]]<-read_series(s)
  for(fy in c(H-1L,H)) {
    for(s in names(qs)) add(qs[[s]],fy,mean(values(data[[s]],quarters(fy),s)),
      if(s=="gdph") "billions chained 2017 dollars" else "2017=100",paste0("fy_actuals_",s),"mean of four fiscal-year quarters")
    employed<-values(data$lxeml,quarters(fy),"lxeml")-values(data$lxaml,quarters(fy),"lxaml")
    add("GDP_per_employed",fy,mean(values(data$gdph,quarters(fy),"gdph")/employed),
      "thousand chained 2017 dollars per civilian","fy_actuals_gdph;fy_actuals_lxeml;fy_actuals_lxaml","mean of quarterly gdph/(lxeml-lxaml)")
  }
  for(s in c("lr","ffed","fcm10")) {
    v<-values(data[[s]],months(H),s)
    add(c(lr="U",ffed="RF",fcm10="R10")[[s]],H,mean(v),"percent",paste0("fy_actuals_",s),paste0("mean of ",length(v)," published months"))
  }
  v<-values(data$fcm10,months(H-1L),"fcm10")
  add("R10",H-1L,mean(v),"percent","fy_actuals_fcm10",paste0("mean of ",length(v)," published months"))
  nom<-read.csv(resolve_private("fy_actuals_nominal"))
  if(!identical(names(nom),c("observation_date","GDP"))) stop("Missing nominal GDP observation_date/GDP")
  nom$period<-paste0(substr(nom$observation_date,1,4),"-Q",(as.integer(substr(nom$observation_date,6,7))-1L)%/%3L+1L)
  nom$value<-nom$GDP
  add("GDP_nominal",H,mean(values(nom,quarters(H),"GDP.csv")),"billions current dollars","fy_actuals_nominal","mean of four fiscal-year SAAR quarters")
  debt<-read.csv(resolve_private("fy_actuals_debt"))
  for(fy in c(H-1L,H)) {
    i<-which(debt$record_date==paste0(fy,"-09-30"))
    if(length(i)!=1L) stop("Missing Treasury September debt FY",fy)
    add("D",fy,as.numeric(debt$debt_held_public_amt[i])/1e9,"billions current dollars","fy_actuals_debt","September 30 debt held by the public / 1e9")
  }
  # The September 2026 MTS and MBR carry FY2025 as the prior-year column.
  mts<-read.csv(resolve_private("fy_actuals_mts"),stringsAsFactors=FALSE)
  if(any(mts$record_date!=paste0(H+1L,"-09-30")) || any(mts$table_nbr!=9L)) stop("MTS record_date/table_nbr mismatch")
  ni<-which(mts$classification_desc=="Net Interest")
  if(length(ni)!=1L) stop("Expected exactly one MTS Net Interest row")
  add("net_interest",H,as.numeric(mts$prior_fytd_rcpt_outly_amt[ni])/1e9,"billions current dollars","fy_actuals_mts",
    "MTS Table 9 Net Interest; function 900; prior_fytd_rcpt_outly_amt / 1e9")
  mbr<-readLines(resolve_private("fy_actuals_mbr"),warn=FALSE)
  i<-which(grepl("^ Deficit",mbr))[1]
  if(is.na(i)) stop("Missing MBR deficit line")
  tokens<-regmatches(mbr[i],gregexpr("[0-9]+(?:,[0-9]{3})*",mbr[i],perl=TRUE))[[1]]
  deficit<-as.numeric(gsub(",","",tokens[1]))
  totals<-vapply(c("Net Outlays","Receipts"),function(label) {
    parent<-which(mts$classification_desc==label)
    total<-which(mts$classification_desc=="Total" & mts$parent_id==mts$classification_id[parent])
    if(length(parent)!=1L || length(total)!=1L) stop("Missing unique MTS total: ",label)
    as.numeric(mts$prior_fytd_rcpt_outly_amt[total])/1e9
  },numeric(1))
  if(abs(deficit-(totals[[1]]-totals[[2]]))>0.5) stop("MBR/MTS FY",H," deficit miss: ",deficit," vs ",totals[[1]]-totals[[2]])
  add("deficit",H,deficit,"billions current dollars","fy_actuals_mbr",paste0("report.txt line ",i," first column (actual FY",H,"): ",trimws(mbr[i])))
  out<-do.call(rbind,result)
  # FY2025 values that fy2026_actuals.csv also holds must agree exactly.
  fall<-read.csv(file.path(root,fall_actuals),stringsAsFactors=FALSE)
  for(j in seq_len(nrow(out))) {
    k<-which(fall$variable==out$variable[j] & fall$fy==out$fy[j])
    if(length(k)==1L && abs(fall$value[k]-out$value[j])>1e-9) stop("Current FY",out$fy[j]," ",out$variable[j]," differs from ",fall_actuals)
  }
  stored_path<-file.path(root,config$current_vintage_actuals_file)
  if(file.exists(stored_path)) {
    old<-read.csv(stored_path,stringsAsFactors=FALSE)
    if(!isTRUE(all.equal(old,out,tolerance=1e-13,check.attributes=FALSE))) stop("Stale current actuals extraction: ",stored_path)
  }
  if(!missing(output_path)) write.csv(out,output_path,row.names=FALSE)
  out
}

if(sys.nframe()==0L) {
  args<-commandArgs(TRUE)
  if(length(args)!=2L) stop("Usage: Rscript --vanilla calibration/R/extract_fy2025_history_actuals.R SPRING_CONFIG PROJECT_ROOT")
  config<-yaml::read_yaml(args[1])
  extract_fy2025_actuals_spring(config,project_root=args[2],output_path=config$actuals_file)
  extract_fy2025_actuals_current(config,project_root=args[2],output_path=config$current_vintage_actuals_file)
}
