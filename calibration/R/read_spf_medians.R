# Hash-verified external inputs and direct canonical reads.
source("calibration/R/build_calibration_inputs.R")
source("calibration/R/spf_construction.R")

spf_config_required <- function(config,keys) {
  for(key in keys) {
    value<-config
    for(part in strsplit(key,".",fixed=TRUE)[[1]]) value<-value[[part,exact=TRUE]]
    if(is.null(value) || !length(value) || anyNA(unlist(value))) stop("Missing SPF config key: ",key)
  }
}

validate_spf_config <- function(config) {
  spf_fiscal_rule_name(config)
  # The typed Q1 construction predates the scenario-baseline switch and does
  # not run the Q3 history/calibration workflow. Its frozen config is unchanged.
  if(identical(config[["boundary",exact=TRUE]],"quarterly_chain") || !is.null(config[["natural_rate",exact=TRUE]]))
    spf_natural_rate_name(config)
  spf_config_required(config,c("survey","sources","baseline_files","nairu_survey","window","constants","rules","annual","last_survey_year","long_run_surveys","parameters","tail","boundary","ltbo_config","mapping"))
  spf_pce_fy_conversion(config)
  sections<-list(sources=c("median_level","median_growth","cbo_economic"),baseline_files=c("exog","history","resid"),
    window=c("first_forecast_year","end_year","diagnostic_end_year"),
    constants=c("fy_weight","okun","gap_weight","inflation_step","inflation_weight","term_horizon","interpolation_years","index_offset","wedge_weights"),
    last_survey_year=c("RGDP","UNEMP","TBILL","TBOND","PCE"),long_run_surveys=c("RGDP10","PROD10"),
    tail=c("average_first_year","average_end_year","unemployment_endpoint","pce_index_origin"),mapping=c("forced_rows","other_delta"))
  for(section in names(sections)) spf_config_required(config,paste(section,sections[[section]],sep="."))
  spf_config_required(config,"tariff_adjustment.enabled")
  tariff<-config[["tariff_adjustment",exact=TRUE]]
  if(!is.logical(tariff$enabled) || length(tariff$enabled)!=1L) stop("Invalid SPF config key: tariff_adjustment.enabled")
  if(tariff$enabled) {
    spf_config_required(config,paste0("tariff_adjustment.",c("total_billions","first_year","end_year","citation","allocation_basis.source_id","allocation_basis.sheet","allocation_basis.label","allocation_basis.unit")))
    spf_required(tariff,c("total_billions","first_year","end_year"),"tariff_adjustment")
    if(length(tariff$total_billions)!=1L || tariff$total_billions<=0) stop("Invalid SPF config key: tariff_adjustment.total_billions")
    for(key in c("first_year","end_year")) if(length(tariff[[key]])!=1L || tariff[[key]]!=as.integer(tariff[[key]])) stop("Invalid SPF config key: tariff_adjustment.",key)
    # The tariff window ends with the forecast window. It may start after the
    # first forecast year only in a config with actuals.first_year_actual_quarters
    # set (the spring reference, whose window adds FY2026).
    late_start<-spf_first_year_actual_quarters(config)>0L
    if(tariff$first_year<config$window$first_forecast_year || (!late_start && tariff$first_year!=config$window$first_forecast_year) ||
       tariff$first_year>tariff$end_year || tariff$end_year!=config$window$end_year) stop("Invalid SPF config key: tariff_adjustment year window")
    if(!identical(tariff$allocation_basis$unit,"In billions of dollars")) stop("Invalid SPF config key: tariff_adjustment.allocation_basis.unit")
    if(config$fiscal_rule!="R4_O1") stop("tariff_adjustment.enabled requires fiscal_rule R4_O1")
  }
  for(rule in c("output_gap","labor_force","productivity","pce_tail","inflation_anchor","potential_anchor")) {
    spf_config_required(config,paste0("rules.",rule)); spf_rule(config,rule)
  }
  if(identical(config[["boundary",exact=TRUE]],"quarterly_chain")) spf_rate_tail(config) else
    if(!is.null(config$rules[["rate_tail",exact=TRUE]])) stop("rules.rate_tail applies only to the quarterly_chain boundary")
  if(identical(config[["boundary",exact=TRUE]],"quarterly_chain")) spf_pgdp_first_year(config) else
    if(!is.null(config$rules[["pgdp_first_year",exact=TRUE]])) stop("rules.pgdp_first_year applies only to the quarterly_chain boundary")
  required<-c("alternate_plateau","productivity_wedge","funds_bill_spread")
  conditional<-c(labor_force="lf_increment",productivity="productivity_plateau",output_gap="gap")
  for(rule in names(conditional)) if(!spf_rule(config,rule)) required<-c(required,conditional[[rule]])
  required<-c(required,if(spf_rule(config,"pce_tail")) c("pce_initial_amplitude","pce_fixed_decay") else "pce")
  spf_config_required(config,paste0("parameters.",required))
  spf_required(config$parameters,required,"SPF config parameters")
  # The Q3 workflow reports the RGDP10 window mean in its diagnostics under
  # every labor-force rule, so it requires the window keys.
  if(config$rules$labor_force=="solve") spf_lf_solve_settings(config) else
    if(identical(config[["boundary",exact=TRUE]],"quarterly_chain") ||
       !is.null(config$tail[["lf_solve_first_year",exact=TRUE]]) || !is.null(config$tail[["lf_solve_end_year",exact=TRUE]]))
      spf_rgdp10_window(config)
  if(config$rules$productivity %in% c("decay","decay_spf")) {
    spf_config_required(config,paste0("parameters.",c("productivity_long_run","productivity_gdp_per_employed_long_run")))
    spf_productivity_endpoints(config$parameters)
    if(config$rules$productivity=="decay_spf") {
      spf_config_required(config,"parameters.productivity_half_life")
      spf_productivity_half_life_decay(config$parameters)
    }
  } else spf_config_required(config,"tail.productivity_plateau_year")
  if(!spf_rule(config,"output_gap") && length(config$parameters$gap)!=3L) stop("SPF config parameters.gap must have three values")
  if(!spf_rule(config,"pce_tail") && length(config$parameters$pce)!=3L) stop("SPF config parameters.pce must have three values")
  for(v in c("xgap","U","PI","RF","MPE10","TP")) spf_config_required(config,paste0("mapping.forced_rows.",v,c(".row",".suffix")))
  if(!spf_rule(config,"inflation_anchor")) spf_config_required(config,"mapping.inflation_target_delta")
  if(!spf_rule(config,"potential_anchor")) spf_config_required(config,c("mapping.real_potential_anchor","mapping.real_gdp_for_gap"))
  if(config[["boundary",exact=TRUE]]=="quarterly_chain" && spf_first_year_actual_quarters(config)>0L) {
    spf_config_required(config,c("actuals_file","actuals","last_survey_year.CPI","last_survey_year.NGDP"))
    spf_config_required(config,paste0("actuals.",c("history_year","prior_year","extracted_source","boundary")))
    spf_config_required(config,paste0("actuals.boundary.",c("first_year_quarters.gdph","first_year_quarters.jc","first_year_quarters.jgdp",
      "history_quarters.jc","history_year_means.GDP","history_year_means.PCE_index","history_year_means.PGDP","prior_calendar_gdp","suffix.PCE")))
  } else if(config[["boundary",exact=TRUE]]=="quarterly_chain") {
    spf_config_required(config,c("actuals_file","actuals"))
    spf_config_required(config,paste0("actuals.",c("history_year","prior_year","missing_unemployment_month","nominal_source","mbr_source","mts_source","sources_note","fiscal","benchmarks","boundary")))
    spf_config_required(config,c("actuals.boundary.last_quarter.gdph","actuals.boundary.last_quarter.jc","actuals.boundary.last_quarter.jgdp","actuals.boundary.last_quarter.gdp_nominal","actuals.boundary.prior_calendar_gdp","actuals.boundary.suffix.PCE","actuals.boundary.suffix.UNEMP","last_survey_year.CPI","last_survey_year.NGDP"))
    spf_config_required(config,paste0("actuals.fiscal.",c("receipts","outlays","deficit","net_interest")))
    spf_config_required(config,paste0("actuals.benchmarks.",c("GDP","PGDP","D")))
  }
  invisible(config)
}

load_spf_config <- function(path) {
  if(!file.exists(path)) stop("Missing SPF config: ",path)
  config<-yaml::read_yaml(path)
  validate_spf_config(config)
  config
}

# Number of the first forecast year's four quarters that are actuals under the
# quarterly_chain boundary. The fall build's history year ends with its last
# actual quarter, so it has none and omits the key; a build whose survey
# postdates the first quarter of the first forecast year sets it.
spf_first_year_actual_quarters <- function(config) {
  k<-config[["actuals",exact=TRUE]][["first_year_actual_quarters",exact=TRUE]]
  if(is.null(k)) return(0L)
  if(length(k)!=1L || !is.numeric(k) || !k %in% 1:3) stop("Invalid SPF config key: actuals.first_year_actual_quarters")
  as.integer(k)
}

read_spf_actuals <- function(config,root=find_calibration_root()) {
  path<-file.path(root,config[["actuals_file",exact=TRUE]])
  if(!file.exists(path)) stop("Missing actuals extraction: ",path)
  source_id<-config$actuals[["extracted_source",exact=TRUE]]
  if(is.null(source_id)) source_id<-"fy_actuals_extracted"
  verified<-resolve_manifest_source(source_id,root,TRUE)
  if(normalizePath(path,mustWork=TRUE)!=verified) stop("Actuals extraction path differs from manifest: ",path)
  stored<-read.csv(path,stringsAsFactors=FALSE)
  if(!identical(names(stored),c("variable","fy","value","unit","source","rule")) || any(!is.finite(stored$value))) stop("Invalid actuals extraction: ",path)
  list(values=stored,boundary=config$actuals$boundary)
}

read_spf_survey_sheet <- function(path,sheet,survey) {
  if(!sheet %in% openxlsx::getSheetNames(path)) stop("Missing SPF sheet ",sheet," in ",path)
  if(!grepl("^[0-9]{4}Q[1-4]$",survey)) stop("Invalid SPF survey: ",survey)
  data<-read_cached_sheet(path,sheet); header<-as.character(unlist(data[1,],use.names=FALSE))
  if(!identical(header[1:2],c("YEAR","QUARTER"))) stop("Missing YEAR/QUARTER in ",sheet," in ",path)
  yr<-suppressWarnings(as.numeric(data[[1]])); q<-suppressWarnings(as.numeric(data[[2]]))
  row<-which(yr==as.integer(substr(survey,1,4)) & q==as.integer(substr(survey,6,6)))
  if(length(row)!=1L) stop("Missing unique SPF survey ",survey," in sheet ",sheet," in ",path)
  vals<-setNames(suppressWarnings(as.numeric(unlist(data[row,],use.names=FALSE))),header)
  attr(vals,"row")<-row; vals
}

# Suffix periods are relative to the survey, including rollover into the next
# calendar year. Release pages 11 and 13 verify both 2026Q1 and 2026Q3 tables.
spf_survey_input_periods <- function(sheet,columns,survey,path,config) {
  metadata<-config[["survey_metadata",exact=TRUE]][[survey,exact=TRUE]]
  required<-c("quarter","response_deadline","release_page")
  for(field in required) {
    value<-metadata[[field,exact=TRUE]]
    if(length(value)!=1L || is.na(value) || !nzchar(value))
      stop("Missing SPF survey metadata for ",survey," variable ",paste(columns,collapse=", "),": ",field)
  }
  if(!identical(metadata$quarter,survey)) stop("SPF survey metadata quarter mismatch for ",survey," variable ",paste(columns,collapse=", "))
  sy<-as.integer(substr(metadata$quarter,1,4)); sq<-as.integer(substr(metadata$quarter,6,6))
  long_basis<-c(RGDP10="10-year annual average",PROD10="10-year annual average",
    PCE10="10-year annual average",BILL10="10-year annual average",BOND10="10-year annual average",
    PCE5YR="5-year average",PCE05YF05="5-year-5-year-forward annual average",
    CPI5YR="5-year average",CPI05YF05="5-year-5-year-forward annual average",UBAR="point estimate")
  reference<-basis<-character(length(columns))
  for(i in seq_along(columns)) {
    column<-columns[i]
    if(column %in% names(long_basis)) {
      reference[i]<-if(column=="UBAR") "long run" else if(column %in% c("PCE5YR","CPI5YR")) paste0(sy,"-",sy+4L) else
        if(column %in% c("PCE05YF05","CPI05YF05")) paste0(sy+5L,"-",sy+9L) else paste0(sy,"-",sy+9L)
      basis[i]<-long_basis[[column]]
    } else {
      prefix<-if(startsWith(column,"d")) paste0("d",tolower(sheet)) else sheet
      if(!startsWith(column,prefix)) stop("Unknown SPF provenance column ",column)
      suffix<-substring(column,nchar(prefix)+1L)
      if(suffix %in% as.character(1:6)) {
        id<-4L*sy+sq-1L+as.integer(suffix)-2L
        reference[i]<-paste0(id%/%4L,"Q",id%%4L+1L)
        basis[i]<-if(sheet %in% c("RGDP","PGDP","PCE","CPI")) "annualized q/q growth" else "quarterly level"
      } else if(suffix %in% LETTERS[1:4]) {
        reference[i]<-paste0("CY",sy+match(suffix,LETTERS)-1L)
        basis[i]<-if(sheet %in% c("PCE","CPI")) "Q4/Q4 growth" else "annual average level"
      } else stop("Unknown SPF provenance suffix ",column)
    }
  }
  note<-paste0("Philadelphia Fed ",basename(path),"; sheet ",sheet,"; column ",columns)
  if(sheet %in% names(long_basis)) {
    citation<-metadata[["long_run_citations",exact=TRUE]][[sheet,exact=TRUE]]
    if(length(citation)!=1L || is.na(citation) || !nzchar(citation))
      stop("Missing SPF survey metadata for ",survey," variable ",sheet,": long_run_citations.",sheet)
    note<-paste(note,paste(metadata$release_page,citation),sep="; ")
  }
  data.frame(reference_period=reference,basis=basis,survey_date=paste(metadata$quarter,metadata$response_deadline,sep="; "),source_note=note)
}

read_spf_medians <- function(survey,config,root=find_calibration_root()) {
  validate_spf_config(config)
  level<-resolve_manifest_source(config$sources$median_level,root,TRUE)
  growth<-resolve_manifest_source(config$sources$median_growth,root,TRUE)
  provenance<-list()
  get<-function(sheet,columns,survey_id=survey,path=level) {
    vals<-read_spf_survey_sheet(path,sheet,survey_id)
    if(any(!columns %in% names(vals))) stop("Missing SPF columns ",paste(setdiff(columns,names(vals)),collapse=", ")," in ",sheet)
    ans<-vals[columns]
    if(any(!is.finite(ans))) stop("Missing SPF values for ",survey_id," in sheet ",sheet,": ",paste(columns[!is.finite(ans)],collapse=", "))
    cells<-paste0(LETTERS[match(columns,names(vals))],attr(vals,"row"))
    provenance[[length(provenance)+1L]]<<-cbind(data.frame(survey=survey_id,file=basename(path),sheet=sheet,cell=cells,variable=columns,value=unname(ans)),
      spf_survey_input_periods(sheet,columns,survey_id,path,config))
    unname(ans)
  }
  annual<-list(); sy<-as.integer(substr(survey,1,4))
  for(sheet in c("RGDP","UNEMP","TBILL","TBOND","PCE")) {
    L<-config$last_survey_year[[if(sheet=="RGDP") "RGDP" else sheet]]
    n<-L-sy+1L
    if(n<1L || n>4L || sheet=="PCE" && n>3L) stop("SPF annual year alignment mismatch: ",survey," ",sheet," last_survey_year ",L)
    annual[[sheet]]<-setNames(get(sheet,paste0(sheet,LETTERS[seq_len(n)])),sy:L)
  }
  quarterly_chain<-config[["boundary",exact=TRUE]]=="quarterly_chain"
  # CPI and nominal GDP feed only the derived CPI line and the nominal GDP
  # cross-check written with the Q3 solve; neither enters the calibration.
  if(quarterly_chain) for(sheet in c("CPI","NGDP")) {
    L<-config$last_survey_year[[sheet,exact=TRUE]]; n<-L-sy+1L
    if(n<1L || n>3L) stop("SPF annual year alignment mismatch: ",survey," ",sheet," last_survey_year ",L)
    annual[[sheet]]<-setNames(get(sheet,paste0(sheet,LETTERS[seq_len(n)])),sy:L)
  }
  long_names<-c("RGDP10","PROD10","PCE10","PCE5YR","PCE05YF05","UBAR")
  if(config[["boundary",exact=TRUE]]=="annual_weights") long_names<-c(long_names,"BILL10","BOND10")
  if(quarterly_chain) long_names<-c(long_names,"CPI5YR","CPI05YF05")
  long<-list()
  for(s in long_names) {
    source_survey<-if(s=="UBAR") config$nairu_survey else if(s %in% names(config$long_run_surveys)) config$long_run_surveys[[s]] else survey
    long[[s]]<-get(s,s,source_survey)
  }
  quarterly<-list()
  for(s in c("UNEMP","TBILL","TBOND","PCE")) quarterly[[s]]<-setNames(get(s,paste0(s,1:6)),1:6)
  for(pair in list(c("RGDP","drgdp"),c("PGDP","dpgdp"))) quarterly[[pair[1]]]<-setNames(get(pair[1],paste0(pair[2],2:6),path=growth),2:6)
  # NGDP1 is read only when it is the history year's last quarter (a
  # fourth-quarter survey), the base of the nominal GDP cross-check.
  if(quarterly_chain) {
    ngdp<-if(spf_history_last_quarter_suffix(survey,config$window$first_forecast_year-1L)==1L) 1:6 else 2:6
    quarterly$NGDP<-setNames(get("NGDP",paste0("NGDP",ngdp)),ngdp)
  }
  list(survey=survey,year=sy:config$last_survey_year$RGDP,annual=annual,long_run=unlist(long),quarterly=quarterly,
    quarterly_rgdp_growth=unname(quarterly$RGDP),provenance=do.call(rbind,provenance),
    units=c(RGDP="annual-average real GDP level, billions of 2017 dollars",UNEMP="annual-average percent",TBILL="annual-average percent",TBOND="annual-average percent",PCE="Q4/Q4 percent",
      CPI="Q4/Q4 percent",NGDP="annual-average nominal GDP level, billions of dollars"),
    unavailable="Annual real-GDP growth medians are absent from both files; PDF convention inputs remain explicit.")
}

read_spf_baseline <- function(config,root=find_calibration_root()) {
  rd<-function(key) {
    rel<-config$baseline_files[[key]]
    if(is.null(rel)) stop("SPF config has no baseline_files$",key)
    path<-file.path(root,rel)
    if(!file.exists(path)) stop("Missing canonical input: ",path)
    read.csv(path,check.names=FALSE)
  }
  list(exog=rd("exog"),history=rd("history"),resid=rd("resid"))
}

# Survey suffix 1 is the quarter before the survey quarter. The actuals list
# the history year's quarters 1-3 (calendar quarters of the history year), so
# suffix 1 is quarter 2 for a third-quarter survey and quarter 3 for a
# fourth-quarter one. A third-quarter survey checks PCE and unemployment. A
# fourth-quarter survey, like the spring reference, checks PCE only; its
# unemployment suffix 1 is not checked against the actuals.
spf_suffix_alignment <- function(survey,actuals,config) {
  pce<-unlist(actuals$boundary$suffix$PCE); u<-unlist(actuals$boundary$suffix$UNEMP)
  if(length(pce)!=3L || length(u)!=3L || any(!is.finite(c(pce,u)))) stop("Missing suffix alignment actuals")
  sp<-survey$quarterly$PCE[["1"]]; su<-survey$quarterly$UNEMP[["1"]]
  i<-4L-spf_history_last_quarter_suffix(survey$survey,config$window$first_forecast_year-1L)
  if(!i %in% 2:3) stop("Suffix alignment: survey ",survey$survey," suffix 1 is not quarter 2 or 3 of the history year")
  if(!(abs(sp-pce[i])<min(abs(sp-pce[-i])))) stop("PCE1 suffix alignment failed")
  if(i==3L) return(data.frame(series="PCE annualized",quarter=1:3,actual=pce,survey_suffix1=sp))
  out<-data.frame(series=rep(c("PCE annualized","Unemployment"),each=3),quarter=rep(1:3,2),actual=c(pce,u),survey_suffix1=rep(c(sp,su),each=3))
  if(!(abs(su-u[2])<abs(su-u[3]))) stop("UNEMP1 suffix alignment failed")
  out
}

# Survey suffixes of the first forecast year's quarters, (F-1)Q4 through FQ3.
# Suffix n of a survey dated quarter id s refers to quarter id s+n-2.
spf_first_year_suffixes <- function(survey,first_forecast_year) {
  sy<-as.integer(substr(survey,1,4)); sq<-as.integer(substr(survey,6,6))
  suffix<-4L*as.integer(first_forecast_year)+(1:4)-(4L*sy+sq-1L)
  if(any(suffix<1L | suffix>6L)) stop("Survey ",survey," quarterly suffixes do not cover FY",first_forecast_year,": ",paste(suffix,collapse=", "))
  suffix
}

# Survey suffix of the history year's last quarter, HQ3 (the quarter of the
# actuals' last_quarter levels). Not range-checked: a value outside 1-6 means
# the survey does not cover that quarter, and callers stop on it.
spf_history_last_quarter_suffix <- function(survey,history_year) {
  sy<-as.integer(substr(survey,1,4)); sq<-as.integer(substr(survey,6,6))
  4L*as.integer(history_year)+2L-(4L*sy+sq-1L)+2L
}

# quarterly_chain boundary when the first forecast year's first k quarters are
# actuals (config actuals.first_year_actual_quarters). Level series average the
# survey's quarterly values for the four quarters of the first forecast year.
# Real GDP and the PCE and GDP price indexes chain the survey's quarterly growth
# medians for the remaining quarters from the last actual quarter, as the k = 0
# rule chains them from the history year's last quarter, and divide the
# four-quarter mean by the history-year mean held with the boundary data.
spf_actual_quarter_boundary <- function(p,b,config,H) {
  k<-spf_first_year_actual_quarters(config); F<-H+1L
  suffix<-spf_first_year_suffixes(p$survey,F)
  forecast<-suffix[-seq_len(k)]
  quarter_names<-paste0(c(H,rep(F,3)),"Q",c(4,1:3))
  means<-b$history_year_means
  out<-list(boundary_values=list())
  for(s in c("UNEMP","TBILL","TBOND")) {
    v<-p$quarterly[[s]][as.character(suffix)]
    if(length(v)!=4L || any(!is.finite(v))) stop("Missing quarterly boundary medians ",s," suffixes ",paste(suffix,collapse=","))
    out$boundary_values[[s]]<-mean(v)
  }
  chain<-function(name,series,mean_name) {
    first<-unlist(b$first_year_quarters[[series]])
    if(length(first)!=k || any(!is.finite(first)) || any(first<=0)) stop("Missing first-year actual quarters ",series)
    growth<-p$quarterly[[name]][as.character(forecast)]
    if(length(growth)!=4L-k || any(!is.finite(growth))) stop("Missing quarterly boundary medians ",name," suffixes ",paste(forecast,collapse=","))
    m<-means[[mean_name]]
    if(length(m)!=1L || !is.finite(m) || m<=0) stop("Missing history-year mean ",mean_name)
    levels<-c(first,first[k]*cumprod((1+growth/100)^(1/4)))
    100*(mean(levels)/m-1)
  }
  out$boundary_values$RGDP<-chain("RGDP","gdph","GDP")
  out$boundary_values$PCE<-chain("PCE","jc","PCE_index")
  hq<-unlist(b$history_quarters$jc)
  if(length(hq)!=4L || any(!is.finite(hq))) stop("Missing actuals.boundary.history_quarters.jc")
  if(abs(mean(hq)-means$PCE_index)>=1e-12) stop("History-year PCE quarters differ from actuals.boundary.history_year_means.PCE_index")
  out$pce_actual_quarters<-setNames(hq,paste0(c(H-1L,rep(H,3)),"Q",c(4,1:3)))
  out$pce_first_year_actual<-setNames(unlist(b$first_year_quarters$jc),quarter_names[seq_len(k)])
  out$pce_growth_suffixes<-forecast
  out$pgdp_boundary_crosscheck<-chain("PGDP","jgdp","PGDP")
  # Survey suffix 1 is the quarter before the survey quarter; its PCE median
  # must sit closest to that quarter's actual among the three listed, which end
  # with it. No spring-vintage monthly unemployment is staged for the
  # corresponding unemployment check.
  pce<-unlist(b$suffix$PCE); sp<-p$quarterly$PCE[["1"]]
  if(length(pce)!=3L || any(!is.finite(pce))) stop("Missing suffix alignment actuals")
  if(!(abs(sp-pce[3])<abs(sp-pce[1]) && abs(sp-pce[3])<abs(sp-pce[2]))) stop("PCE1 suffix alignment failed")
  out$suffix_alignment<-data.frame(series="PCE annualized",quarter=1:3,actual=pce,survey_suffix1=sp)
  gdp<-unname(p$annual$RGDP)
  out$annual_level_growth<-data.frame(year=p$year,published_median=spf_at(config$annual$RGDP,p$year,"PDF GDP growth"),
    implied_by_median_levels=100*(gdp/c(b$prior_calendar_gdp,head(gdp,-1L))-1))
  out
}

read_spf_construction_inputs <- function(public,config,root=find_calibration_root()) {
  validate_spf_config(config)
  if(length(public)!=1L || is.na(public) || !is.logical(public)) stop("public must be explicitly TRUE or FALSE")
  baseline<-read_spf_baseline(config,root); inputs<-config
  H<-config$window$first_forecast_year-1L; years<-config$window$first_forecast_year:config$window$end_year
  if(!file.exists(file.path(root,config$ltbo_config))) stop("Missing LTBO config: ",config$ltbo_config)
  inputs$gap_decay<-yaml::read_yaml(file.path(root,config$ltbo_config))$output_gap
  if(max(years)>max(baseline$exog$year)) {
    extension<-build_ltbo_calibration_inputs(end_year=max(years),root=root)
    overlap<-match(baseline$exog$year,extension$baseline_exog$year)
    if(!isTRUE(all.equal(baseline$exog,extension$baseline_exog[overlap,,drop=FALSE],tolerance=0))) stop("LTBO overlap differs from canonical exogenous paths")
    baseline$exog<-extension$baseline_exog; baseline$resid<-extension$baseline_resid
  }
  idx<-match(years,baseline$exog$year)
  if(anyNA(idx)) stop("Canonical CBO paths missing years: ",paste(years[is.na(idx)],collapse=", "))
  inputs$cbo$lf<-setNames(as.list(baseline$exog$glfstar[idx]),years)
  inputs$cbo$prod<-setNames(as.list(baseline$exog$glqstar[idx]),years)
  path<-resolve_manifest_source(config$sources$cbo_economic,root,TRUE); sheet<-read_cached_sheet(path,"3. Fiscal Year")
  cy<-H:config$window$diagnostic_end_year
  for(item in list(list(row=24,label_row=23,label="Real potential GDP",target="potential_growth"),list(row=30,label_row=30,label="Noncyclical rate of unemployment",target="nairu"),list(row=31,label_row=31,label="Output gap",target="gap"))) {
    if(!identical(trimws(as.character(sheet[item$label_row,1])),item$label)) stop("Missing CBO row label ",item$label," in ",path)
    inputs$cbo[[item$target]]<-setNames(as.list(numeric_row_by_year(sheet,item$row,7,cy)),cy)
  }
  if(public) {
    p<-read_spf_medians(config$survey,config,root)
    if(!identical(as.integer(p$year[1]),as.integer(substr(config$survey,1,4)))) stop("Survey annual calendar-year mismatch")
    for(name in c("UNEMP","TBILL","TBOND","PCE")) {
      if(is.null(inputs$annual[[name]])) inputs$annual[[name]]<-list()
      for(y in names(p$annual[[name]])) inputs$annual[[name]][[y]]<-p$annual[[name]][[y]]
    }
    inputs$long_run<-as.list(p$long_run); inputs$survey_data<-p
  } else if(config[["boundary",exact=TRUE]]=="quarterly_chain") stop("Q3 quarterly boundary requires public survey inputs")
  if(config[["boundary",exact=TRUE]]=="quarterly_chain" && spf_first_year_actual_quarters(config)>0L) {
    a<-read_spf_actuals(config,root); inputs$actuals_data<-a
    av<-function(v,fy) {
      x<-a$values$value[a$values$variable==v & a$values$fy==fy]
      if(length(x)!=1 || !is.finite(x)) stop("Missing actuals ",v," FY",fy)
      x
    }
    ratio<-function(v) av(v,H)/av(v,H-1L)
    inputs$haver<-list(T37=ratio("GDP"),N37=ratio("NFB_index"),Q37=ratio("GDP_per_employed"),S37=ratio("PCE_index"),R37=ratio("PGDP"))
    boundary<-spf_actual_quarter_boundary(p,a$boundary,config,H)
    for(name in names(boundary)) inputs[[name]]<-boundary[[name]]
  } else if(config[["boundary",exact=TRUE]]=="quarterly_chain") {
    a<-read_spf_actuals(config,root); inputs$actuals_data<-a
    inputs$suffix_alignment<-spf_suffix_alignment(p,a,config)
    av<-function(v,fy) {
      x<-a$values$value[a$values$variable==v & a$values$fy==fy]
      if(length(x)!=1 || !is.finite(x)) stop("Missing actuals ",v," FY",fy)
      x
    }
    ratio<-function(v) av(v,H)/av(v,H-1L)
    inputs$haver<-list(T37=ratio("GDP"),N37=ratio("NFB_index"),Q37=ratio("GDP_per_employed"),S37=ratio("PCE_index"),R37=ratio("PGDP"))
    inputs$boundary_values<-list()
    # The first forecast year's quarters, (H)Q4-(H+1)Q3, as survey suffixes
    # (3-6 for a third-quarter survey, 2-5 for a fourth-quarter one).
    fy_suffix<-as.character(spf_first_year_suffixes(p$survey,H+1L))
    for(s in c("UNEMP","TBILL","TBOND")) inputs$boundary_values[[s]]<-mean(p$quarterly[[s]][fy_suffix])
    chain<-function(name,series,actual_var) {
      last<-a$boundary$last_quarter[[series,exact=TRUE]]
      if(length(last)!=1L || !is.finite(last)) stop("Missing boundary anchor ",series)
      growth<-p$quarterly[[name]][fy_suffix]
      if(length(growth)!=4L || any(!is.finite(growth))) stop("Missing quarterly boundary medians ",name)
      levels<-last*cumprod((1+growth/100)^(1/4))
      100*(mean(levels)/av(actual_var,H)-1)
    }
    inputs$boundary_values$RGDP<-chain("RGDP","gdph","GDP")
    inputs$boundary_values$PCE<-chain("PCE","jc","PCE_index")
    # Recover actual levels from the pinned actual Q3 level and Q1-Q3 actual
    # growth, then reconcile with the separately pinned fiscal-year mean.
    actual_growth<-unlist(a$boundary$suffix$PCE)
    actual_levels<-a$boundary$last_quarter$jc/rev(c(1,cumprod(rev(1+actual_growth/100)^(1/4))))
    inputs$pce_actual_quarters<-setNames(actual_levels,paste0(c(H-1L,rep(H,3)),"Q",c(4,1:3)))
    if(abs(mean(actual_levels)-av("PCE_index",H))>=1e-12) stop("Actual quarterly PCE mean differs from ",config$actuals_file)
    # PGDP actual quarterly series is needed only for the reported cross-check.
    inputs$pgdp_boundary_crosscheck<-chain("PGDP","jgdp","PGDP")
    inputs$annual_level_growth<-data.frame(year=p$year,published_median=spf_at(config$annual$RGDP,p$year,"PDF GDP growth"),
      implied_by_median_levels=100*(unname(p$annual$RGDP)/c(a$boundary$prior_calendar_gdp,head(unname(p$annual$RGDP),-1L))-1))
  }
  if(spf_rule(config,"potential_anchor")) {
    u<-if(config[["boundary",exact=TRUE]]=="quarterly_chain") av("U",H) else baseline$history$U[baseline$history$year==H]
    inputs$history_actuals<-list(U=u)
  }
  inputs$baseline<-baseline
  inputs
}
