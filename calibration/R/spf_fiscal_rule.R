# Re-express forecast fiscal shares; the model adds psi feedback afterwards.
read_spf_budget_series <- function(source_id,sheet,label,years,root=find_calibration_root()) {
  path<-resolve_manifest_source(source_id,root,TRUE)
  data<-read_cached_sheet(path,sheet)
  labels<-trimws(as.character(data[[1]]))
  section_row<-function(label) which(vapply(data,function(column) trimws(as.character(column))==label,logical(nrow(data))),arr.ind=TRUE)[,"row"]
  start<-unique(section_row("In billions of dollars")); end<-unique(section_row("As a percentage of GDP"))
  if(length(start)!=1L || length(end)!=1L || end<=start) stop("Missing unique dollar section in ",path," sheet ",sheet)
  row<-which(labels==label & seq_along(labels)>start & seq_along(labels)<end)
  if(length(row)!=1L) stop("Missing unique dollar row ",label," in ",path," sheet ",sheet)
  year_rows<-which(vapply(seq_len(start-1L),function(i) {
    values<-suppressWarnings(as.integer(unlist(data[i,],use.names=FALSE)))
    all(vapply(years,function(y) sum(values==y,na.rm=TRUE)==1L,logical(1)))
  },logical(1)))
  if(length(year_rows)!=1L) stop("Missing unique fiscal-year header for ",label," in ",path)
  numeric_row_by_year(data,row,year_rows,years)
}

spf_tariff_allocation <- function(config,years,root=find_calibration_root()) {
  tariff<-config$tariff_adjustment
  spf_config_required(config,paste0("tariff_adjustment.allocation_basis.",c("source_id","sheet","label")))
  basis<-tariff$allocation_basis
  customs<-read_spf_budget_series(basis$source_id,basis$sheet,basis$label,years,root)
  if(any(customs<=0)) stop("Nonpositive customs duties in ",basis$source_id)
  allocation<-rep(0,length(years))
  # The total is spread over the tariff window, which may start after the
  # first forecast year; earlier forecast years carry no adjustment.
  if(tariff$enabled) {
    inside<-years>=tariff$first_year & years<=tariff$end_year
    allocation[inside]<-tariff$total_billions*customs[inside]/sum(customs[inside])
  }
  data.frame(year=years,customs_billions=customs,adjustment_billions=allocation)
}

apply_spf_fiscal_rule <- function(exog,forced_targets,cbo_gap,potential_split,config,root=find_calibration_root()) {
  rule<-spf_fiscal_rule_name(config)
  years<-exog$year
  if(anyDuplicated(years) || !identical(as.integer(years),as.integer(config$window$first_forecast_year:config$window$end_year)))
    stop("Fiscal rule exog must contain exactly the forecast years")
  spf_required(exog,c("rgfr_star","rgfop_star","rbudp_star"),"fiscal rule exog")
  spf_required(potential_split,c("year","definitional_factor"),"potential split")
  if(anyDuplicated(potential_split$year) || !all(c(years[1]-1L,years) %in% potential_split$year)) stop("Potential split missing/duplicate fiscal rule years")
  q<-potential_split$definitional_factor
  if(any(q<=0) || any(q!=q[1])) stop("Potential split definitional_factor must be one positive constant across years")
  q<-q[1]
  path<-file.path(root,"data/baselines/cbo_2026_02/scenario_results_baseline.csv")
  if(!file.exists(path)) stop("Missing canonical fiscal baseline: ",path)
  canonical<-read.csv(path,check.names=FALSE)
  spf_required(canonical,c("year","xgap","rgfr_star","rgfop_star","rbudp_star","GDP$","GDP$star"),"canonical fiscal baseline")
  if(anyDuplicated(canonical$year)) stop("Duplicate years in canonical fiscal baseline: ",path)
  j<-match(years,canonical$year); overlap<-!is.na(j)
  if(any(!overlap & years<=max(canonical$year))) stop("Missing canonical fiscal baseline forecast year in ",path)
  for(v in c("rgfr_star","rgfop_star","rbudp_star")) {
    if(any(abs(exog[[v]][overlap]-canonical[[v]][j[overlap]])>1e-10)) stop("CBO source fiscal share differs from canonical baseline: ",v)
  }
  gaps<-spf_at(cbo_gap,years,"CBO fiscal output gap")
  gaps[overlap]<-canonical$xgap[j[overlap]]
  if(anyDuplicated(forced_targets$year)) stop("Duplicate fiscal forced-target years")
  k<-match(years,forced_targets$year)
  if(anyNA(k) || is.null(forced_targets$xgap) || any(!is.finite(forced_targets$xgap[k]))) stop("Missing fiscal forced xgap path")
  spf_gap<-forced_targets$xgap[k]
  if(any(1+gaps/100<=0) || any(1+spf_gap/100<=0)) stop("Invalid fiscal xgap denominator")
  adjusted<-exog
  tariff<-spf_tariff_allocation(config,years,root)
  reduction<-rep(0,length(years))
  if(config$tariff_adjustment$enabled) {
    spf_required(potential_split,"cbo_nominal_potential","potential split")
    nominal<-potential_split$cbo_nominal_potential[match(years,potential_split$year)]
    if(any(nominal<=0)) stop("Nonpositive CBO nominal potential in tariff_adjustment")
    if(any(abs(nominal[overlap]-canonical[["GDP$star"]][j[overlap]])>1e-9)) stop("Tariff CBO nominal potential differs from canonical baseline")
    reduction<-100*tariff$adjustment_billions/nominal
  }
  tariff$adjustment_pct_CBO_GDP<-reduction/(1+gaps/100)
  tariff$receipts_share_reduction<-reduction
  if(rule=="R4_O1") {
    adjusted$rgfr_star<-(exog$rgfr_star-reduction)*(1+spf_gap/100)/(1+gaps/100)
    adjusted$rgfop_star<-exog$rgfop_star/q
    adjusted$rbudp_star<-adjusted$rgfr_star-adjusted$rgfop_star
  }
  shares<-data.frame(year=years,
    rgfr_star_CBO=exog$rgfr_star,rgfop_star_CBO=exog$rgfop_star,rbudp_star_CBO=exog$rbudp_star,
    rgfr_star_SPF=adjusted$rgfr_star,rgfop_star_SPF=adjusted$rgfop_star,rbudp_star_SPF=adjusted$rbudp_star,
    q=q,xgap_SPF=spf_gap,xgap_CBO=gaps)
  list(exog=adjusted,shares=shares,tariff=tariff)
}
