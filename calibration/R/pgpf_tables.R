# Fiscal-year PGPF concepts, with explicit coverage and source labels.
source("calibration/R/spf_baseline_package.R")
source("calibration/R/spf_rate_analysis.R")
source("calibration/R/spf_natural_rate_diagnostics.R")
source("calibration/R/extract_fy2026_cpi_actual.R")

build_pgpf_tables <- function(result,package,output_dir) {
  sol<-package$solution; years<-c(min(sol$year)-1L,sol$year); H<-years[1]
  if(!identical(as.integer(sol$year),as.integer(result$calibration$unforced$year)))
    stop("PGPF package and calibration years differ")
  actuals<-result$inputs$actuals_data$values
  actual<-function(v,fy=H) {
    x<-actuals$value[actuals$variable==v & actuals$fy==fy]
    if(length(x)!=1L || !is.finite(x)) stop("Missing PGPF actual ",v," FY",fy)
    x
  }
  history<-package$hist_data[package$hist_data$year==H,,drop=FALSE]
  if(nrow(history)!=1L) stop("Missing unique PGPF history year ",H)
  nominal<-c(actual("GDP_nominal"),sol[["GDP$"]])
  if(any(!is.finite(nominal)) || any(nominal<=0)) stop("Invalid PGPF nominal GDP")
  rows<-list()
  add<-function(block,concept,unit,value,status,note,period=as.character(years),fy=years) {
    if(length(value)!=length(fy) || length(period)!=length(fy)) stop("PGPF row length: ",concept)
    rows[[length(rows)+1L]]<<-data.frame(block=block,concept=concept,unit=unit,
      year=fy,period=period,value=value,status=status,note=note,stringsAsFactors=FALSE)
  }
  modeled_status<-c("actual",rep("modeled",nrow(sol)))
  fiscal<-list(
    "Total revenues"=c(actual("receipts"),sol$rgfr_star/100*sol[["GDP$star"]]),
    "Primary outlays"=c(actual("outlays")-actual("net_interest"),sol$rgfop_star/100*sol[["GDP$star"]]),
    "Total deficit"=c(actual("deficit"),-sol$BUD),
    "Primary deficit"=c(actual("deficit")-actual("net_interest"),-sol$BUDP),
    "Net interest"=c(actual("net_interest"),sol$NI),
    "Debt held by the public"=c(actual("D"),sol$D))
  fiscal[["Total outlays"]]<-fiscal[["Primary outlays"]]+fiscal[["Net interest"]]
  for(v in c("Total revenues","Total outlays","Primary outlays","Total deficit","Primary deficit","Net interest","Debt held by the public")) {
    note<-switch(v,"Net interest"="Treasury function 900; FY2026 MTS, not the MBR agency-interest line",
      "Debt held by the public"="September 30 stock; GDP denominator is fiscal-year mean nominal GDP",
      "Total deficit"="Positive deficit = negative model BUD balance",
      "Primary deficit"="Positive deficit = negative model BUDP balance",
      "FY2026 MBR totals; forecast shares times nominal potential GDP")
    add("budget",v,"billions of current dollars",fiscal[[v]],modeled_status,note)
    add("budget",v,"percent of GDP",100*fiscal[[v]]/nominal,modeled_status,note)
  }
  missing_budget<-c(
    "Revenues by major source"="BLSMM models aggregate receipts without tax-source accounts",
    "Individual income tax revenues"="BLSMM has no individual income tax account",
    "Payroll tax revenues"="BLSMM has no payroll tax account",
    "Corporate income tax revenues"="BLSMM has no corporate income tax account",
    "Other revenues"="BLSMM has no residual tax-source account",
    "Discretionary outlays"="Primary outlays are not split between discretionary and mandatory programs",
    "Discretionary outlays, defense"="BLSMM has no defense spending account",
    "Discretionary outlays, nondefense"="BLSMM has no nondefense spending account",
    "Mandatory outlays"="Primary outlays are not split between discretionary and mandatory programs",
    "Mandatory outlays by major program"="BLSMM has no program-level spending accounts",
    "Social Security outlays"="BLSMM has no Social Security spending account",
    "Medicare outlays"="BLSMM has no Medicare spending account",
    "Medicaid outlays"="BLSMM has no Medicaid spending account",
    "Other mandatory outlays"="BLSMM has no residual mandatory spending account",
    "Gross debt"="BLSMM tracks publicly held debt without intragovernmental holdings")
  for(v in names(missing_budget)) for(unit in c("billions of current dollars","percent of GDP"))
    add("budget",v,unit,rep(NA_real_,length(years)),"not modeled",missing_budget[[v]])
  growth<-function(v,forecast) 100*(c(actual(v),forecast)/c(actual(v,H-1L),actual(v),head(forecast,-1L))-1)
  add("economic","Real GDP growth","percent per fiscal year",growth("GDP",sol$GDP),modeled_status,
    "Growth of fiscal-year mean real GDP, chained 2017 dollars")
  add("economic","Nominal GDP growth","percent per fiscal year",growth("GDP_nominal",sol[["GDP$"]]),modeled_status,
    "Growth of fiscal-year mean nominal GDP, current dollars")
  spread<-result$config$parameters$funds_bill_spread
  if(length(spread)!=1L || !is.finite(spread)) stop("Missing configured funds_bill_spread")
  add("economic","3-month Treasury bill rate","percent",c(actual("TBILL"),sol$RF-spread),
    c("actual",rep("derived",nrow(sol))),
    "FY2026 observed Treasury bill rate; forecast RF minus configured funds_bill_spread")
  add("economic","10-year Treasury note rate","percent",c(actual("R10"),sol$R10),modeled_status,
    "Fiscal-year average; forecast R10 = MPE10 + TP")
  path<-result$construction$pce_quarterly_path
  spf_required(path,"level","PCE quarterly path")
  qyear<-as.integer(substr(path$quarter,1,4)); quarter<-as.integer(substr(path$quarter,6,6))
  fiscal_year<-qyear+as.integer(quarter==4L)
  means<-vapply(years,function(y) {
    x<-path$level[fiscal_year==y]
    if(length(x)!=4L) stop("Missing four quarterly PCE levels for FY",y)
    mean(x)
  },numeric(1))
  pce<-100*(means/c(actual("PCE_index",H-1L),head(means,-1L))-1)
  add("economic","PCE inflation","percent per fiscal year",pce,modeled_status,
    "Growth of fiscal-year mean PCE price levels from q3_pce_quarterly_path.csv; history uses actual indices")
  cpi<-spf_cpi_line(result)
  if(!identical(cpi$year,sol$year)) stop("Derived CPI fiscal years differ")
  cpi_note<-rep("Derived q3_cpi_derived.csv: fiscal PCE + survey CPI-PCE gap; not an independent CPI model",nrow(sol))
  if(is.null(result$config$cpi_actual)) {
    # No historical CPI index was staged. Preserve the gap explicitly, without
    # relabeling a survey forecast or a fixed wedge as a FY2026 actual.
    add("economic","CPI-U inflation","percent per fiscal year",c(NA_real_,cpi$cpi_fy),
      c("unavailable actual",rep("derived",nrow(sol))),
      c("FY2026 CPI-U actual is absent from pinned inputs; no substitution",cpi_note))
  } else {
    cpi_actual<-read_fy_cpi_actual(result$config,H)
    add("economic","CPI-U inflation","percent per fiscal year",c(cpi_actual$growth,cpi$cpi_fy),
      c("actual",rep("derived",nrow(sol))),
      c(paste0("FY",H," growth of fiscal-year mean CPI-U (FRED CPIAUCSL, seasonally adjusted); ",cpi_actual$rule,", following BEA"),cpi_note))
  }
  add("economic","GDP-price inflation","percent per fiscal year",c(history$PI,sol$PI),modeled_status,
    "Growth of fiscal-year mean GDP price index, 2017=100")
  nfb<-result$construction$rows
  nfb<-nfb$r56_productivity_nfb[match(years,nfb$year)]
  spf_required(list(nfb=nfb),"nfb","PGPF productivity")
  add("economic","Productivity growth","percent per fiscal year",nfb,modeled_status,
    "Nonfarm business output per hour path used by the construction; not model potential GDP per worker")
  add("economic","Unemployment rate","percent",c(actual("U"),sol$U),modeled_status,
    "FY2026 averages 11 published months; October 2025 is unavailable")
  add("economic","Output gap","percent of real potential GDP",c(history$xgap,sol$xgap),
    c("derived",rep("modeled",nrow(sol))),"100*(real GDP / real potential GDP - 1); FY2026 uses the history row's real GDP and real potential GDP")
  for(v in c("Population growth","Labor force participation rate","Life expectancy")) {
    unit<-switch(v,"Population growth"="percent per fiscal year","Labor force participation rate"="percent","years")
    reason<-switch(v,"Population growth"="BLSMM has no population account",
      "Labor force participation rate"="Potential labor-force growth has no population denominator",
      "BLSMM has no mortality or life-expectancy block")
    add("demographic",v,unit,rep(NA_real_,length(years)),"not modeled",reason)
  }
  add("cumulative","10-year cumulative deficit","billions of current dollars",sum(-sol$BUD),"modeled",
    "Sum of annual positive deficits; FY2026 actual is excluded",period=paste0("FY",min(sol$year),"-",max(sol$year)),fy=max(sol$year))
  table<-do.call(rbind,rows); rownames(table)<-NULL
  modeled<-table$status %in% c("actual","modeled","derived")
  if(any(!is.finite(table$value[modeled]))) stop("Missing or nonfinite modeled PGPF value")
  notes<-pgpf_notes(result,package)
  wide<-pgpf_wide_table(table)
  if(!missing(output_dir)) {
    dir.create(output_dir,recursive=TRUE,showWarnings=FALSE)
    write.csv(wide[setdiff(names(wide),"section")],file.path(output_dir,"pgpf_concept_table.csv"),row.names=FALSE,na="")
    write_pgpf_workbook(wide,notes,file.path(output_dir,"pgpf_baseline_data.xlsx"))
  }
  list(table=table,wide=wide,notes=notes)
}

# Notes sheet text. Numbers and vintages come from the config and the run.
pgpf_notes <- function(result,package) {
  config<-result$config; p<-config$pgpf
  for(k in c("data_cutoff","cutoff_exception","cbo_vintage","actuals_vintage","sources"))
    if(is.null(p[[k]]) || length(p[[k]])!=1L || !nzchar(p[[k]])) stop("Missing SPF config key: pgpf.",k)
  number<-function(x,what) {
    if(length(x)!=1L || !is.finite(x)) stop("Missing PGPF note value: ",what)
    formatC(x,format="f",digits=2)
  }
  deadline<-function(survey) {
    x<-config$survey_metadata[[survey]]$response_deadline
    if(is.null(x) || !nzchar(x)) stop("Missing SPF config key: survey_metadata.",survey,".response_deadline")
    sub(" [(]release p[.] [0-9]+[)]$","",x)
  }
  long_run<-unique(unlist(config$long_run_surveys))
  sol<-package$solution; H<-min(sol$year)-1L; first<-min(sol$year); last<-max(sol$year)
  pistar<-result$inputs$long_run$PCE05YF05
  if(max(abs(sol$PISTAR-pistar))>1e-12) stop("Packaged inflation anchor differs from PCE05YF05")
  natural<-if(spf_natural_rate_name(config)=="spf") {
    ubar<-result$inputs$long_run$UBAR
    if(max(abs(sol$UN_path-ubar))>1e-12) stop("Packaged natural rate differs from SPF UBAR")
    paste0("SPF UBAR ",number(ubar,"UBAR")," percent (",config$nairu_survey," survey) in FY",H," and every projection year")
  } else "CBO February 2026 natural-rate path"
  spread<-config$parameters$funds_bill_spread
  last_rate<-config$last_survey_year$TBILL
  rate_tail<-if(spf_rate_tail(config)=="hold") paste0("After CY",last_rate," the bill rate and 10-year yield are held at the survey's CY",last_rate," levels") else
    paste0("After CY",last_rate," the 10-year yield is held at the survey's CY",last_rate," level and the funds rate blends over ",
      config$parameters$rate_convergence_years," fiscal years from that level into BLSMM's neutral rate, exogenous rfstar plus the inflation anchor")
  window<-paste0("FY",first,"-",last)
  data.frame(topic=c("Concepts","Fiscal-year basis","Units","Data cutoff","Survey vintage","CBO vintage",
    "Actuals vintage","Sources","Natural rate and inflation anchor","Forcing","Productivity","CPI coverage",
    "Bill rate","Indexation","Monetary policy rule","Debt feedback","Cumulative measures","Not modeled"),
    note=c("Budget sheet: revenues, outlays, total and primary deficits, net interest, debt held by the public, and the cumulative deficit. Economy sheet: growth, interest rates, prices, productivity, unemployment, and the output gap",
      paste0("US fiscal years; FY t runs October t-1 through September t. FY",H," is actual; ",window," are projections. Flows are fiscal-year totals; rates, prices, and growth use fiscal-year averages; debt is the September 30 stock"),
      "Dollar amounts are billions of current dollars; percent-of-GDP values divide by fiscal-year nominal GDP; rates and growth are percent",
      paste0("Data through ",p$data_cutoff,", except the ",p$cutoff_exception),
      paste0(config$survey," Survey of Professional Forecasters, ",deadline(config$survey),"; ten-year real GDP and productivity medians from the ",
        paste(long_run,collapse=", ")," survey, ",paste(vapply(long_run,deadline,character(1)),collapse="; ")),
      p$cbo_vintage,p$actuals_vintage,p$sources,
      paste0(natural,"; long-run inflation anchor ",number(pistar,"PCE05YF05")," percent (PCE05YF05, ",config$survey," survey)"),
      paste0("xgap, unemployment, GDP-price inflation, RF, MPE10, and TP calibrated to SPF in ",window,"; the effective rate on debt (RG) remains structural"),
      "Reported productivity is the construction NFB output-per-hour path, before the GDP-per-worker wedge",
      if(is.null(config$cpi_actual)) paste0("Forecast CPI is derived from fiscal-year PCE plus survey CPI-PCE gaps; the FY",H," CPI-U actual is unavailable in pinned inputs") else
        paste0("Forecast CPI is derived from fiscal-year PCE plus survey CPI-PCE gaps. FY",H," CPI-U is actual; BLS published no October 2025 CPI, so that month is the geometric mean of September and November 2025, as BEA does for October PCE prices"),
      paste0("FY",H," uses the staged observed Treasury bill rate; projections are RF minus the configured ",number(spread,"funds_bill_spread")," percentage point spread. ",rate_tail),
      "Primary receipts and outlays scale with the current GDP price level; differentiated appropriation and COLA lags are not modeled",
      "BLSMM Taylor rule; baseline policy rates follow calibrated SPF paths through residual backout",
      "Debt-proxy gap affects neutral rates through kappa_3; the calibration's existing contribution is folded into the baseline",
      paste0("The cumulative deficit row is a running sum of annual deficits from FY",first,"; its FY",last," value is the ten-year total for ",window,". FY",H," is excluded"),
      "Concepts on the Not modeled sheet have no BLSMM account; each row gives the reason"),
    stringsAsFactors=FALSE)
}

# One row per concept and unit, fiscal years across, in the PGPF outline's
# order: budget, then economic. Not-modeled concepts appear once each.
pgpf_wide_table <- function(table) {
  years<-sort(unique(table$year[table$concept!="10-year cumulative deficit"])); H<-min(years)
  columns<-c(paste0("FY",H," actual"),paste0("FY",years[-1]))
  budget<-c("Total revenues","Total outlays","Primary outlays","Total deficit","Primary deficit","Net interest","Debt held by the public")
  economy<-c("Real GDP growth","Nominal GDP growth","3-month Treasury bill rate","10-year Treasury note rate","PCE inflation",
    "CPI-U inflation","GDP-price inflation","Productivity growth","Unemployment rate","Output gap")
  absent<-table[table$status=="not modeled",]
  missing_order<-unique(absent$concept[order(match(absent$block,c("budget","economic","demographic")))])
  if(!setequal(c(budget,economy,missing_order,"10-year cumulative deficit"),unique(table$concept)))
    stop("PGPF wide table concepts differ from the long table")
  rows<-list()
  emit<-function(section,concept,unit,values,status,note) {
    row<-data.frame(section=section,concept=concept,unit=unit,stringsAsFactors=FALSE)
    for(j in seq_along(columns)) row[[columns[j]]]<-values[j]
    row$status<-status; row$note<-note
    rows[[length(rows)+1L]]<<-row
  }
  modeled_row<-function(section,concept,unit) {
    x<-table[table$concept==concept & table$unit==unit,]
    if(!identical(as.integer(x$year),as.integer(years))) stop("PGPF row years: ",concept,", ",unit)
    status<-unique(x$status[-1])
    if(length(status)!=1L) stop("PGPF row has mixed projection status: ",concept)
    notes<-unique(x$note)
    note<-if(length(notes)==1L) notes else paste0("FY",H,": ",x$note[1],". Projections: ",paste(unique(x$note[-1]),collapse="; "))
    emit(section,concept,unit,x$value,status,note)
  }
  for(v in budget) for(unit in c("billions of current dollars","percent of GDP")) modeled_row("budget",v,unit)
  deficits<-table[table$concept=="Total deficit" & table$unit=="billions of current dollars",]
  cumulative<-table[table$concept=="10-year cumulative deficit",]
  running<-c(NA_real_,cumsum(deficits$value[-1]))
  if(abs(tail(running,1)-cumulative$value)>1e-6) stop("PGPF running cumulative deficit differs from the ten-year total")
  emit("budget",paste0("Cumulative deficit from FY",years[2]),cumulative$unit,running,cumulative$status,
    paste0("Running sum of annual total deficits from FY",years[2],"; the FY",max(years)," value is the ten-year cumulative deficit (",cumulative$period,"). FY",H," is excluded"))
  for(v in economy) {
    x<-table[table$concept==v,]
    modeled_row("economic",v,unique(x$unit))
  }
  for(v in missing_order) {
    x<-absent[absent$concept==v,]
    emit(if(all(x$block=="budget")) "budget" else "economic",v,paste(unique(x$unit),collapse="; "),
      rep(NA_real_,length(columns)),"not modeled",unique(x$note))
  }
  out<-do.call(rbind,rows); rownames(out)<-NULL
  out
}

# Budget, Economy, Not modeled, and Notes sheets with fixed number formats
# and frozen header row and label columns.
write_pgpf_workbook <- function(wide,notes,path) {
  if(!requireNamespace("openxlsx",quietly=TRUE)) stop("Missing R package openxlsx for PGPF workbook")
  wb<-openxlsx::createWorkbook()
  header<-openxlsx::createStyle(textDecoration="bold",wrapText=TRUE,valign="top",border="bottom")
  wrap<-openxlsx::createStyle(wrapText=TRUE,valign="top")
  data<-function(section) {
    x<-wide[wide$section==section & wide$status!="not modeled",setdiff(names(wide),"section")]
    rownames(x)<-NULL; x
  }
  sheets<-list(Budget=data("budget"),Economy=data("economic"))
  for(name in names(sheets)) {
    x<-sheets[[name]]; cols<-grep("^FY[0-9]{4}",names(x))
    openxlsx::addWorksheet(wb,name)
    openxlsx::writeData(wb,name,x,headerStyle=header,keepNA=FALSE)
    for(i in seq_len(nrow(x))) {
      fmt<-if(x$unit[i]=="billions of current dollars") "#,##0" else "0.00"
      openxlsx::addStyle(wb,name,openxlsx::createStyle(numFmt=fmt),rows=i+1L,cols=cols,gridExpand=TRUE)
    }
    openxlsx::addStyle(wb,name,wrap,rows=seq_len(nrow(x))+1L,cols=ncol(x),gridExpand=TRUE)
    openxlsx::setColWidths(wb,name,cols=1:2,widths=c(34,28))
    openxlsx::setColWidths(wb,name,cols=cols,widths=11)
    openxlsx::setColWidths(wb,name,cols=c(ncol(x)-1L,ncol(x)),widths=c(12,70))
    openxlsx::freezePane(wb,name,firstActiveRow=2,firstActiveCol=3)
  }
  absent<-wide[wide$status=="not modeled",c("concept","unit","status","note")]; rownames(absent)<-NULL
  openxlsx::addWorksheet(wb,"Not modeled")
  openxlsx::writeData(wb,"Not modeled",absent,headerStyle=header)
  openxlsx::setColWidths(wb,"Not modeled",cols=1:4,widths=c(36,40,12,70))
  openxlsx::freezePane(wb,"Not modeled",firstActiveRow=2,firstActiveCol=3)
  openxlsx::addWorksheet(wb,"Notes")
  openxlsx::writeData(wb,"Notes",notes,headerStyle=header)
  openxlsx::addStyle(wb,"Notes",wrap,rows=seq_len(nrow(notes))+1L,cols=1:2,gridExpand=TRUE)
  openxlsx::setColWidths(wb,"Notes",cols=1:2,widths=c(30,110))
  openxlsx::freezePane(wb,"Notes",firstActiveRow=2,firstActiveCol=2)
  openxlsx::saveWorkbook(wb,path,overwrite=TRUE)
  invisible(path)
}

# Write the package, tables, analyses, and checks under output_dir: deliverable/, analysis/,
# package/, and checks/.
write_pgpf_outputs <- function(result,output_dir,root=find_calibration_root()) {
  dirs<-setNames(file.path(output_dir,c("deliverable","analysis","package","checks")),c("deliverable","analysis","package","checks"))
  for(d in dirs) dir.create(d,recursive=TRUE,showWarnings=FALSE)
  package<-build_spf_baseline_package(result,dirs[["package"]])
  write.csv(package$gate,file.path(dirs[["checks"]],"reproduction_checks.csv"),row.names=FALSE)
  csv_gate<-spf_package_csv_check(dirs[["package"]],result$calibration$unforced)
  write.csv(csv_gate,file.path(dirs[["checks"]],"csv_reproduction_checks.csv"),row.names=FALSE)
  natural<-spf_natural_rate_diagnostics(result,dirs[["checks"]],root)
  rates<-run_spf_rate_analysis(package,result$config,dirs[["analysis"]],root)
  tables<-build_pgpf_tables(result,package,dirs[["deliverable"]])
  list(package=package,csv_gate=csv_gate,natural_rate=natural,rates=rates,tables=tables,dirs=dirs)
}

if(sys.nframe()==0L) {
  args<-commandArgs(trailingOnly=TRUE)
  if(length(args)!=3L) stop("Supply config_path, calibration_output_dir, and output_dir")
  result<-run_spf_calibration(args[1],args[2])
  outputs<-write_pgpf_outputs(result,args[3])
  print(outputs$package$gate)
  print(outputs$natural_rate$verification)
  print(outputs$rates$wide[,c("comparison","measure",grep("cumulative",names(outputs$rates$wide),value=TRUE))])
  print(outputs$rates$notes[!is.na(outputs$rates$notes$value),c("item","value")])
  if(any(outputs$tables$table$status=="unavailable actual"))
    message("Coverage gap: FY2026 CPI-U actual is absent from pinned inputs; see concept-table notes")
}
