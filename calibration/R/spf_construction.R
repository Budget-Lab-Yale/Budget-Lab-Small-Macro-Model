# Pure year-keyed SPF construction. Workbook addresses are an export interface
# for the frozen Q1 comparison, never the keys used to place source observations.
spf_required <- function(x, names, where) {
  missing <- names[!names %in% base::names(x)]
  if(length(missing)) stop("Missing ",where,": ",paste(missing,collapse=", "))
  for(n in names) if(!length(x[[n]]) || any(!is.finite(unlist(x[[n]])))) stop("Nonfinite ",where,"$",n)
}
spf_at <- function(x,years,name) {
  keys <- as.character(years)
  if(anyDuplicated(names(x))) stop("Duplicate years in ",name)
  spf_required(x,keys,name)
  unname(unlist(x[keys]))
}
spf_fiscal_rule_name <- function(config) {
  value<-config[["fiscal_rule",exact=TRUE]]
  if(is.null(value) || !length(value) || anyNA(value)) stop("Missing SPF config key: fiscal_rule")
  if(length(value)!=1L || !value %in% c("current_block","R4_O1")) stop("Invalid SPF config key: fiscal_rule")
  value
}
spf_natural_rate_name <- function(config) {
  value<-config[["natural_rate",exact=TRUE]]
  if(is.null(value) || !length(value) || anyNA(value)) stop("Missing SPF config key: natural_rate")
  if(!is.character(value) || length(value)!=1L || !value %in% c("cbo","spf"))
    stop("Invalid SPF config key: natural_rate; expected cbo or spf")
  value
}
# Bill and funds-rate path after the survey's last year under the quarterly
# boundary. `hold` keeps the survey's last calendar-year bill rate.
# `converge_neutral`, the Q4 config's rule, blends the funds rate (bill
# plus funds_bill_spread) from the held level toward each year's neutral
# nominal rate, exogenous rfstar plus the calibrated inflation anchor: in
# fiscal year L+j the funds rate is (1-w)*held + w*neutral(L+j), with
# w = min(j/parameters.rate_convergence_years, 1). Because rfstar rises through
# the ramp, the path is not a straight line. The 10-year yield stays held;
# MPE10 follows the funds-rate path and TP absorbs the rest.
spf_rate_tail <- function(inputs) {
  value<-inputs[["rules",exact=TRUE]][["rate_tail",exact=TRUE]]
  if(is.null(value) || length(value)!=1L || anyNA(value) || !value %in% c("hold","converge_neutral")) stop("Missing/invalid rule rate_tail")
  if(value=="converge_neutral") {
    n<-inputs$parameters[["rate_convergence_years",exact=TRUE]]
    if(length(n)!=1L || !is.numeric(n) || !is.finite(n) || n<1 || n!=round(n)) stop("Missing/invalid SPF parameter rate_convergence_years")
  }
  value
}

# GDP-price inflation in the first forecast year. `pce_wedge` (the Q1
# construction) carries the history year's PCE-GDP price gap into the first
# interpolation_years forecast years with wedge_weights. `spf_quarterly`, the
# Q4 config's rule, sets the first forecast year to SPF's own GDP
# price index forecast, the survey's quarterly growth medians chained from the
# history year's last actual quarter (the only forecast year the survey's GDP
# price horizon covers), and carries that year's PCE-GDP price gap into the
# following interpolation_years years with the same weights.
spf_pgdp_first_year <- function(inputs) {
  value<-inputs[["rules",exact=TRUE]][["pgdp_first_year",exact=TRUE]]
  if(is.null(value) || length(value)!=1L || anyNA(value) || !value %in% c("pce_wedge","spf_quarterly")) stop("Missing/invalid rule pgdp_first_year")
  value
}

# Neutral nominal funds rate by fiscal year: exogenous rfstar plus the inflation
# anchor the calibration applies (PCE05YF05 under inflation_anchor derived,
# otherwise baseline pistar plus mapping$inflation_target_delta).
spf_neutral_funds_rate <- function(inputs,years) {
  e<-inputs[["baseline",exact=TRUE]][["exog",exact=TRUE]]
  if(is.null(e)) stop("Missing baseline exogenous paths for the neutral funds rate")
  i<-match(years,e$year)
  if(anyNA(i)) stop("Baseline exogenous paths missing years for the neutral funds rate: ",paste(years[is.na(i)],collapse=", "))
  if(any(!is.finite(e$rfstar[i])) || any(!is.finite(e$pistar[i]))) stop("Missing baseline rfstar or pistar for the neutral funds rate")
  pistar<-if(spf_rule(inputs,"inflation_anchor")) rep(inputs$long_run$PCE05YF05,length(i)) else e$pistar[i]+inputs$mapping$inflation_target_delta
  if(any(!is.finite(pistar))) stop("Missing inflation anchor for the neutral funds rate")
  e$rfstar[i]+pistar
}

spf_rule <- function(inputs,name) {
  value <- inputs[["rules", exact=TRUE]][[name, exact=TRUE]]
  allowed<-switch(name,productivity=c("typed","derived","decay","decay_spf"),labor_force=c("typed","derived","solve"),c("typed","derived"))
  if(is.null(value) || length(value)!=1L || anyNA(value) || !value %in% allowed) stop("Missing/invalid rule ",name)
  value!="typed"
}

# Labor-force increment added to CBO potential labor-force growth (row 49 =
# row 48 + increment, the workbook's R48). `solve` reads the increment found by
# spf_solve_lf_increment() in spf_history_row.R, which needs the model solution.
spf_lf_increment <- function(inputs) {
  rule<-inputs$rules$labor_force
  if(rule=="typed") return(inputs$parameters$lf_increment)
  if(rule=="derived") return(0)
  value<-inputs[["lf_increment_solved",exact=TRUE]]
  if(is.null(value) || length(value)!=1L || !is.finite(value))
    stop("lf_increment_unsolved: rules$labor_force solve needs inputs$lf_increment_solved from spf_solve_lf_increment()")
  value
}

# Fiscal-year window over which mean real GDP growth is compared with SPF
# RGDP10: the `solve` rule's target window, and a reported check under the
# other labor-force rules. It starts at the history year, whose growth is the
# FY actual, and spans constants$term_horizon years.
spf_rgdp10_window <- function(config) {
  t<-config$tail
  first<-t[["lf_solve_first_year",exact=TRUE]]; end<-t[["lf_solve_end_year",exact=TRUE]]
  for(pair in list(list("tail.lf_solve_first_year",first),list("tail.lf_solve_end_year",end)))
    if(is.null(pair[[2]]) || !length(pair[[2]]) || anyNA(pair[[2]])) stop("Missing SPF config key: ",pair[[1]])
  H<-config$window$first_forecast_year-1L
  if(length(first)!=1L || first!=H) stop("Invalid SPF config key: tail.lf_solve_first_year must equal the history year ",H)
  if(length(end)!=1L || end-first+1L!=config$constants$term_horizon || end>config$window$end_year)
    stop("Invalid SPF config key: tail.lf_solve_end_year must close a constants.term_horizon window within the forecast window")
  list(first_year=as.integer(first),end_year=as.integer(end))
}

# Window and bracket for the `solve` rule.
spf_lf_solve_settings <- function(config) {
  bracket<-config$parameters[["lf_increment_bracket",exact=TRUE]]
  window<-spf_rgdp10_window(config)
  if(is.null(bracket) || !length(bracket) || anyNA(bracket)) stop("Missing SPF config key: parameters.lf_increment_bracket")
  if(length(bracket)!=2L || any(!is.finite(unlist(bracket))) || bracket[[1]]>=bracket[[2]])
    stop("Invalid SPF config key: parameters.lf_increment_bracket must be two increasing finite values")
  c(window,list(bracket=unname(unlist(bracket))))
}

spf_productivity_decay <- function(history,long_run,target,years) {
  if(length(history)!=1L || length(long_run)!=1L || length(target)!=1L ||
     any(!is.finite(c(history,long_run,target))) ||
     target<=min(history,long_run) || target>=max(history,long_run))
    stop("productivity_decay_no_solution: PROD10 must lie strictly between history NFB growth and productivity_long_run")
  fraction<-(target-long_run)/(history-long_run)
  objective<-function(lambda) mean(exp(-lambda*years))-fraction
  upper<-1/min(years)
  while(objective(upper)>0) upper<-2*upper
  lambda<-uniroot(objective,c(0,upper),tol=1e-14)$root
  if(!is.finite(lambda) || lambda<=0) stop("productivity_decay_no_solution: no positive decay rate")
  lambda
}

# Decay rate for rules$productivity decay_spf: NFB productivity decays from the
# history-year actual to SPF PROD10 at a typed half-life, in years.
spf_productivity_half_life_decay <- function(parameters) {
  spf_required(parameters,"productivity_half_life","parameters")
  h<-parameters$productivity_half_life
  if(length(h)!=1L || !is.numeric(h) || !is.finite(h) || h<=0)
    stop("parameters$productivity_half_life must be one positive finite number")
  log(2)/h
}

spf_productivity_endpoints <- function(parameters) {
  keys<-c("productivity_long_run","productivity_gdp_per_employed_long_run")
  spf_required(parameters,keys,"parameters")
  if(any(vapply(parameters[keys],length,integer(1))!=1L)) stop("Productivity long-run parameters must be scalars")
  # Construction workbook C31 = C29 - C30, in percentage points.
  if(abs(parameters$productivity_wedge-(parameters$productivity_gdp_per_employed_long_run-parameters$productivity_long_run))>1e-12)
    stop("parameters$productivity_wedge must equal C29 - C30")
}
spf_pce_fy_conversion <- function(inputs) {
  value<-inputs[["rules",exact=TRUE]][["pce_fy_conversion",exact=TRUE]]
  if(is.null(value) || length(value)!=1L || !value %in% c("typed","quarterly_levels"))
    stop("Missing/invalid rule pce_fy_conversion")
  boundary<-inputs[["boundary",exact=TRUE]]
  if(is.null(boundary) || length(boundary)!=1L) stop("Missing/invalid boundary")
  if(value=="quarterly_levels" && boundary!="quarterly_chain")
    stop("pce_fy_conversion quarterly_levels requires quarterly_chain boundary")
  value
}

# Quarterly levels retain the actual boundary and all four quarterly medians.
# Later Q4/Q4 observations constrain endpoints, not fiscal-year growth rates.
spf_pce_quarterly_path <- function(inputs,parameters,end_year) {
  H<-inputs$window$first_forecast_year-1L
  actual<-inputs[["pce_actual_quarters",exact=TRUE]]
  if(is.null(actual) || !identical(names(actual),paste0(c(H-1L,rep(H,3)),"Q",c(4,1:3))) ||
     any(!is.finite(actual)) || any(actual<=0)) stop("Missing/invalid pce_actual_quarters")
  # First-forecast-year quarters that are actuals (none in the fall build)
  # precede the chained survey quarters.
  first_actual<-inputs[["pce_first_year_actual",exact=TRUE]]
  if(is.null(first_actual)) {
    sfx<-spf_first_year_suffixes(inputs$survey_data$survey,H+1L)
    growth<-inputs$survey_data$quarterly$PCE[as.character(sfx)]
    if(length(growth)!=4L || any(!is.finite(growth)) || any(growth<=-100)) stop("Missing/invalid quarterly PCE",sfx[1],"-PCE",sfx[4])
  } else {
    sfx<-inputs[["pce_growth_suffixes",exact=TRUE]]
    growth<-inputs$survey_data$quarterly$PCE[as.character(sfx)]
    if(length(first_actual)<1L || length(growth)!=4L-length(first_actual) || any(!is.finite(c(growth,first_actual))) || any(growth<=-100) || any(first_actual<=0))
      stop("Missing/invalid first-year PCE quarters or quarterly PCE",paste(sfx,collapse=","))
  }
  L<-inputs$last_survey_year$PCE
  ids<-seq.int(4L*H-1L,4L*end_year+3L)
  year<-ids%/%4L; q<-ids%%4L+1L
  level<-rep(NA_real_,length(ids)); source<-rep(NA_character_,length(ids))
  level[1:4]<-actual; source[1:4]<-"actual"
  if(is.null(first_actual)) {
    level[5:8]<-actual[4]*cumprod((1+growth/100)^(1/4)); source[5:8]<-"SPF quarterly"
  } else {
    k<-length(first_actual)
    level[5:8]<-c(first_actual,first_actual[k]*cumprod((1+growth/100)^(1/4)))
    source[5:8]<-c(rep("actual",k),rep("SPF quarterly",4L-k))
  }
  for(y in seq.int(H+1L,end_year)) {
    rate<-if(y<=L) spf_at(inputs$annual$PCE,y,"annual PCE") else
      parameters[1]+parameters[2]*exp(-parameters[3]*(y-inputs$tail$pce_index_origin))
    if(!is.finite(rate) || rate<=-100) stop("Invalid calendar-year PCE Q4/Q4 rate ",y)
    previous<-level[match(4L*y-1L,ids)]
    target<-previous*(1+rate/100)
    missing<-which(year==y & is.na(level))
    if(!length(missing)) stop("No unset PCE quarters for calendar year ",y)
    last<-min(missing)-1L
    level[missing]<-level[last]*(target/level[last])^(seq_along(missing)/length(missing))
    source[missing]<-if(y<=L) "SPF annual Q4/Q4" else "tail"
  }
  if(any(!is.finite(level)) || any(level<=0) || anyNA(source)) stop("Incomplete quarterly PCE path")
  data.frame(quarter=paste0(year,"Q",q),level=level,
    annualized_growth=c(NA_real_,100*((level[-1]/head(level,-1))^4-1)),source=source)
}

spf_pce_fiscal_rates <- function(path,years) {
  means<-vapply(seq.int(min(years)-1L,max(years)),function(y) {
    quarters<-c(paste0(y-1L,"Q4"),paste0(y,"Q",1:3))
    i<-match(quarters,path$quarter)
    if(anyNA(i)) stop("Quarterly PCE path missing fiscal year ",y)
    mean(path$level[i])
  },numeric(1))
  rates<-100*(means[-1]/head(means,-1)-1)
  setNames(rates[match(years,seq.int(min(years),max(years)))],years)
}
spf_inputs_from_golden <- function(golden, config) {
  s <- golden[golden$sheet=="spf_26q1",]
  get <- function(address) {
    i <- match(address,s$cell)
    if(anyNA(i)) stop("Missing golden cells: ",paste(address[is.na(i)],collapse=", "))
    setNames(as.list(as.numeric(s$value[i])),address)
  }
  inputs <- config; H <- config$window$first_forecast_year-1L
  for(pair in list(c("RGDP",5),c("PCE",7),c("UNEMP",8),c("TBILL",9),c("TBOND",10))) {
    name <- pair[1]; row <- pair[2]; yrs <- H:config$last_survey_year[[name]]
    inputs$annual[[name]] <- setNames(get(paste0(LETTERS[seq_along(yrs)+2L],row)),yrs)
  }
  # All other literal series in the config are independently checked by the
  # all-formula-cell gate; no formula cache is used to build a computed value.
  h <- golden[golden$sheet=="Haver",]
  inputs$haver <- setNames(as.list(as.numeric(h$value)),h$cell)
  inputs
}

construct_spf <- function(inputs) {
  w<-inputs$window; k<-inputs$constants; p<-inputs$parameters; t<-inputs$tail
  quarterly_pce<-spf_pce_fy_conversion(inputs)=="quarterly_levels"
  spf_required(w,c("first_forecast_year","end_year","diagnostic_end_year"),"window")
  spf_required(k,c("fy_weight","okun","gap_weight","inflation_step","inflation_weight","term_horizon","interpolation_years","index_offset","wedge_weights"),"constants")
  # A window one year longer than the term horizon carries a first forecast
  # year ahead of a term-horizon window (a spring build run to the fall end year),
  # so only a config with actuals.first_year_actual_quarters set may use it.
  spring_window<-!is.null(inputs[["actuals",exact=TRUE]][["first_year_actual_quarters",exact=TRUE]])
  if(!(w$end_year-w$first_forecast_year+1L) %in% c(k$term_horizon,if(spring_window) k$term_horizon+1L) ||
     !w$diagnostic_end_year %in% c(w$end_year,w$end_year+1L))
    stop("SPF window must match constants$term_horizon (or term_horizon + 1) and diagnostic_end_year must be end_year or end_year+1")
  # The typed workbook interface retains its one diagnostic year.
  if(all(unlist(inputs$rules)=="typed") &&
     (w$end_year<=w$first_forecast_year+3L || w$diagnostic_end_year!=w$end_year+1L))
    stop("SPF construction needs a four-year detailed window and one diagnostic year")
  if(length(k$wedge_weights)!=k$interpolation_years) stop("constants$wedge_weights length must equal interpolation_years")
  for(name in c("output_gap","labor_force","productivity","pce_tail","inflation_anchor","potential_anchor")) spf_rule(inputs,name)
  productivity_decay<-inputs$rules$productivity %in% c("decay","decay_spf")
  required<-c("alternate_plateau","productivity_wedge","funds_bill_spread")
  if(!spf_rule(inputs,"labor_force")) required<-c(required,"lf_increment")
  if(!spf_rule(inputs,"productivity")) required<-c(required,"productivity_plateau")
  if(!spf_rule(inputs,"output_gap")) required<-c(required,"gap")
  if(spf_rule(inputs,"pce_tail")) required<-c(required,"pce_initial_amplitude","pce_fixed_decay") else required<-c(required,"pce")
  spf_required(p,required,"parameters")
  if(productivity_decay) spf_productivity_endpoints(p)
  if(inputs$rules$productivity=="decay_spf") spf_productivity_half_life_decay(p)
  # Diagnostic hook (calibration/R/whats_changed.R only; no config sets it): a
  # productivity decay start in place of the history year's actual.
  decay_start<-inputs[["productivity_decay_start",exact=TRUE]]
  if(!is.null(decay_start) && (inputs$rules$productivity!="decay_spf" || length(decay_start)!=1L || !is.numeric(decay_start) || !is.finite(decay_start)))
    stop("productivity_decay_start must be one finite number and requires rules.productivity decay_spf")
  if(!spf_rule(inputs,"output_gap") && length(p$gap)!=3L) stop("parameters$gap must have three values")
  if(!spf_rule(inputs,"pce_tail") && length(p$pce)!=3L) stop("parameters$pce must have three values")
  tail_required<-c("average_first_year","average_end_year","unemployment_endpoint","pce_index_origin")
  if(!productivity_decay) tail_required<-c(tail_required,"productivity_plateau_year")
  spf_required(t,tail_required,"tail")
  for(name in c("output_gap","labor_force","productivity","pce_tail","inflation_anchor","potential_anchor")) spf_rule(inputs,name)
  H<-w$first_forecast_year-1L; F<-w$first_forecast_year; E<-w$end_year
  if(!productivity_decay && t$productivity_plateau_year!=H+k$interpolation_years) stop("tail$productivity_plateau_year must equal history year + constants$interpolation_years")
  boundary<-inputs[["boundary",exact=TRUE]]
  if(is.null(boundary) || length(boundary)!=1L) stop("Missing/invalid boundary")
  if(boundary=="quarterly_chain") spf_rate_tail(inputs) else if(!is.null(inputs$rules[["rate_tail",exact=TRUE]])) stop("rules.rate_tail applies only to the quarterly_chain boundary")
  if(boundary=="quarterly_chain") spf_pgdp_first_year(inputs) else if(!is.null(inputs$rules[["pgdp_first_year",exact=TRUE]])) stop("rules.pgdp_first_year applies only to the quarterly_chain boundary")
  yrs<-H:w$diagnostic_end_year; forecast<-F:E; future<-yrs[yrs>H]
  sy<-as.integer(substr(inputs$survey,1,4))
  # A quarterly_chain build whose first forecast year has actual quarters
  # (config actuals.first_year_actual_quarters) starts in the survey year.
  first_year_actual<-inputs[["actuals",exact=TRUE]][["first_year_actual_quarters",exact=TRUE]]
  expected_first<-if(boundary=="quarterly_chain" && is.null(first_year_actual)) sy+1L else sy
  if(F!=expected_first) stop("Survey/window calendar-year alignment mismatch: ",inputs$survey," first_forecast_year ",F)
  r<-list(); cells<-numeric()
  row <- function(n,y,value) {
    if(length(value)==1L) value<-rep(value,length(y))
    stopifnot(length(value)==length(y))
    key<-as.character(n)
    if(is.null(r[[key]])) r[[key]]<<-setNames(rep(NA_real_,length(yrs)),yrs)
    if(any(!y %in% yrs)) stop("Row ",n," years outside window")
    r[[key]][as.character(y)]<<-value
  }
  get<-function(n,y) spf_at(as.list(r[[as.character(n)]]),y,paste0("row ",n))
  put<-function(address,value) {cells[address]<<-value; invisible(value)}
  annual<-inputs$annual; long<-inputs$long_run
  spf_required(long,c("RGDP10","PROD10","PCE10","PCE5YR","PCE05YF05","UBAR"),"long_run")
  detail<-list(); backend<-list()
  for(name in c("RGDP","UNEMP","TBILL","TBOND","PCE")) {
    L<-inputs$last_survey_year[[name]]
    if(is.null(L) || L<F || L>t$average_end_year) stop("Invalid last_survey_year$",name)
    cy<-annual[[name]]
    # Annual observations retain their own calendar-year keys, including the
    # survey's first year when that is the history year.
    expected<-as.integer(substr(inputs$survey,1,4)):L
    spf_at(cy,expected,paste0("annual ",name))
    direct<-F:L
    if(boundary=="quarterly_chain") {
      # The boundary value replaces the first year, so the calendar-year
      # weights start with the second and need no calendar year before F.
      if(is.null(inputs$boundary_values[[name]])) stop("Missing boundary_values$",name)
      later<-direct[-1L]
      val<-c(inputs$boundary_values[[name]],k$fy_weight*spf_at(cy,later,paste0("annual ",name))+
        (1-k$fy_weight)*spf_at(cy,later-1L,paste0("annual ",name)))
    } else if(boundary=="annual_weights") {
      val<-k$fy_weight*spf_at(cy,direct,paste0("annual ",name))+
        (1-k$fy_weight)*spf_at(cy,direct-1L,paste0("annual ",name))
    } else stop("Invalid boundary rule: ",boundary)
    detail[[name]]<-setNames(val,direct)
    if(name %in% c("RGDP","PCE") || boundary=="annual_weights" && name %in% c("TBILL","TBOND")) {
      target<-long[[c(RGDP="RGDP10",PCE="PCE10",TBILL="BILL10",TBOND="BOND10")[[name]]]]
      if(is.null(target)) stop("Missing long-run average for ",name)
      avg_years<-t$average_first_year:t$average_end_year
      observed<-avg_years[avg_years<=L]
      backend[[name]]<-(length(avg_years)*target-sum(spf_at(cy,observed,paste0("annual ",name))))/(length(avg_years)-length(observed))
    }
  }
  if(quarterly_pce) {
    initial<-if(spf_rule(inputs,"pce_tail")) c(long$PCE05YF05,p$pce_initial_amplitude,p$pce_fixed_decay) else unname(unlist(p$pce))
    path<-spf_pce_quarterly_path(inputs,initial,inputs$last_survey_year$PCE)
    detail$PCE<-spf_pce_fiscal_rates(path,F:inputs$last_survey_year$PCE)
    if(abs(detail$PCE[1]-inputs$boundary_values$PCE)>=1e-12) stop("FY boundary PCE changed under quarterly_levels")
  }
  # Block swaps (calibration/R/whats_changed.R) replace survey-derived
  # fiscal-year paths from overrides$from_year on with another survey's
  # construction: detail paths here, rate and PCE rows where they are set.
  overrides<-inputs[["survey_overrides",exact=TRUE]]
  override_rows<-function(numbers) for(n in intersect(as.character(numbers),names(overrides$rows))) {
    v<-overrides$rows[[n]]; y<-as.integer(names(v))
    if(!length(v) || any(!is.finite(v)) || any(y<overrides$from_year) || any(!y %in% yrs) || any(!is.finite(r[[n]][as.character(y)])) ||
       !setequal(y,yrs[is.finite(r[[n]]) & yrs>=overrides$from_year])) stop("Survey override for row ",n," must cover exactly its years from ",overrides$from_year)
    row(as.integer(n),y,unname(v))
  }
  if(!is.null(overrides)) for(name in names(overrides$detail)) {
    v<-overrides$detail[[name]]; keys<-names(detail[[name]])[as.integer(names(detail[[name]]))>=overrides$from_year]
    if(!length(v) || any(!is.finite(v)) || !setequal(names(v),keys)) stop("Survey override for detail ",name," must cover exactly its years from ",overrides$from_year)
    detail[[name]][names(v)]<-unname(v)
  }
  for(pair in list(c("RGDP",13),c("PCE",15),c("UNEMP",16),c("TBILL",17),c("TBOND",18))) {
    a<-detail[[pair[1]]]; row(as.integer(pair[2]),as.integer(names(a)),a)
  }
  for(pair in list(c(40,13),c(69,16),c(76,17),c(81,18),c(63,15))) {
    src<-r[[as.character(pair[2])]]; y<-yrs[is.finite(src)]; row(pair[1],y,src[as.character(y)])
  }
  for(pair in list(c("RGDP",41),c("TBILL",77),c("TBOND",82))) {
    name<-pair[1]; n<-as.integer(pair[2]); L<-inputs$last_survey_year[[name]]
    direct<-F:L; tail<-future[future>L]
    row(n,direct,detail[[name]])
    if(boundary=="quarterly_chain" && name %in% c("TBILL","TBOND")) {
      terminal<-spf_at(annual[[name]],L,paste0("annual ",name))
      row(n,tail,terminal)
      if(name=="TBILL" && length(tail) && spf_rate_tail(inputs)=="converge_neutral") {
        target<-spf_neutral_funds_rate(inputs,tail)-p$funds_bill_spread
        weight<-pmin((tail-L)/p$rate_convergence_years,1)
        row(n,tail,terminal+weight*(target-terminal))
      }
    } else {
      N<-t$average_end_year-L
      slope<-(backend[[name]]-get(n,L))/((N+1)/2)
      row(n,tail,get(n,L)+(tail-L)*slope)
      put(paste0("R",n),slope); put(paste0("S",n),mean(get(n,(L+1):t$average_end_year)))
    }
  }
  if(!is.null(overrides)) override_rows(c(17,18,76,81,77,82))
  spf_required(inputs$haver,c("T37","N37","Q37","S37","R37"),"Haver ratios")
  row(41,H,100*(inputs$haver$T37-1))
  for(pair in list(c(42,"potential_growth"),c(43,"gap"),c(72,"nairu"))) row(as.integer(pair[1]),yrs,spf_at(inputs$cbo[[pair[2]]],yrs,paste0("CBO ",pair[2])))
  row(71,yrs,long$UBAR)
  L<-inputs$last_survey_year$UNEMP; row(70,F:L,detail$UNEMP)
  tail<-future[future>L]; slope<-(long$UBAR-get(70,L))/(t$unemployment_endpoint-L)
  if(t$unemployment_endpoint<=L) stop("Invalid tail$unemployment_endpoint")
  row(70,tail,get(70,L)+(tail-L)*slope); put("R70",slope)
  row(73,future,get(70,future)-get(71,future))
  row(45,H,get(43,H)); row(45,future,-get(73,future)/k$okun)
  row(44,H,get(43,H))
  for(y in future) row(44,y,get(44,y-1)+get(41,y)-get(42,y))
  L<-inputs$last_survey_year$RGDP; row(46,F:L,get(41,F:L))
  tail<-future[future>L]; row(46,tail,get(42,tail)+get(45,tail)-get(45,tail-1))
  row(48,forecast,spf_at(inputs$cbo$lf,forecast,"CBO lf"))
  extra<-future[future>E]; if(length(extra)) row(48,extra,get(48,E))
  increment<-spf_lf_increment(inputs)
  row(49,future,get(48,future)+increment)
  row(56,H,100*(inputs$haver$N37-1)); row(60,H,100*(inputs$haver$Q37-1))
  plateau_year<-if(productivity_decay) H+k$interpolation_years else t$productivity_plateau_year
  transition<-future[future<plateau_year]
  weights<-(transition-H)/(plateau_year-H)
  plateau<-lambda<-NULL
  if(productivity_decay) {
    # decay: endpoint is CBO's published long-run NFB growth and the rate is
    # solved so the forecast-window mean equals PROD10. decay_spf: endpoint is
    # PROD10 itself, at the typed half-life. CBO enters only via the wedge.
    if(inputs$rules$productivity=="decay_spf") {
      spf_required(long,"PROD10","long_run")
      endpoint<-long$PROD10; lambda<-spf_productivity_half_life_decay(p)
    } else {
      endpoint<-p$productivity_long_run
      lambda<-spf_productivity_decay(get(56,H),endpoint,long$PROD10,forecast-H)
    }
    decay_from<-if(is.null(decay_start)) get(56,H) else decay_start
    row(56,future,endpoint+(decay_from-endpoint)*exp(-lambda*(future-H)))
  } else {
    full_weights<-pmin((forecast-H)/(plateau_year-H),1)
    plateau<-if(spf_rule(inputs,"productivity")) (length(forecast)*long$PROD10-get(56,H)*sum(1-full_weights))/sum(full_weights) else p$productivity_plateau
  }
  paths<-list(c(60,p$alternate_plateau))
  if(!productivity_decay) paths<-c(list(c(56,plateau)),paths)
  for(pair in paths) {
    n<-pair[1]; terminal<-pair[2]
    row(n,transition,get(n,H)*(1-weights)+terminal*weights)
    tail<-future[future>=plateau_year]; row(n,tail,terminal)
  }
  row(57,future,get(56,future)+p$productivity_wedge)
  row(58,forecast,spf_at(inputs$cbo$prod,forecast,"CBO prod"))
  row(59,forecast,get(57,forecast)-get(58,forecast))
  row(51,future,100*((1+get(57,future)/100)*(1+get(49,future)/100)*(1-get(71,future)/100)/(1-get(71,future-1)/100)-1))
  row(52,F:L,get(41,F:L))
  if(spf_rule(inputs,"potential_anchor")) {
    # Derived: the history gap is Okun on actual U; each survey-year gap then
    # steps multiplicatively so GDP = GDPstar*(1+xgap/100) grows at r52.
    spf_required(inputs[["history_actuals",exact=TRUE]],"U","history_actuals")
    row(50,H,-(inputs$history_actuals$U-long$UBAR)/k$okun)
    for(y in F:L) row(50,y,100*((1+get(50,y-1)/100)*(1+get(52,y)/100)/(1+get(51,y)/100)-1))
  } else {
    row(50,F,get(45,F))
    if(L>F) for(y in (F+1):L) row(50,y,get(50,y-1)+get(52,y)-get(51,y))
    row(50,H,get(50,F)-get(52,F)+get(51,F))
  }
  tail<-future[future>L]
  if(spf_rule(inputs,"output_gap")) {
    spf_required(inputs$gap_decay,c("decay_years","decay_residual"),"gap_decay")
    if(inputs$gap_decay$decay_years<=0 || inputs$gap_decay$decay_residual<=0 || inputs$gap_decay$decay_residual>1) stop("Invalid gap_decay rule")
    row(50,tail,get(50,L)*inputs$gap_decay$decay_residual^((tail-L)/inputs$gap_decay$decay_years))
  } else row(50,tail,p$gap[1]-p$gap[2]*exp(-p$gap[3]*(tail-F-k$index_offset)))
  row(52,tail,get(51,tail)+get(50,tail)-get(50,tail-1))
  put("S51",mean(get(52,forecast))); put("S52",mean(get(52,(L+1):t$average_end_year)))
  put("S50",k$gap_weight*(cells[["S51"]]-long$RGDP10)^2+k$gap_weight*(cells[["S52"]]-backend$RGDP)^2+get(50,w$diagnostic_end_year)^2)
  row(64,H,100*(inputs$haver$S37-1)); Lp<-inputs$last_survey_year$PCE
  row(64,F:Lp,detail$PCE)
  tail_pce<-future[future>Lp]; fit_years<-(Lp+1):t$average_end_year
  tail_values<-function(par) {
    if(quarterly_pce) spf_pce_fiscal_rates(spf_pce_quarterly_path(inputs,par,t$average_end_year),fit_years) else
      par[1]+par[2]*exp(-par[3]*(fit_years-t$pce_index_origin))
  }
  pce_objective<-function(par) {
    v<-tail_values(par)
    (mean(v)-long$PCE10)^2+(mean(v)-backend$PCE)^2+k$inflation_weight*(get(64,Lp)-v[1]-k$inflation_step)^2
  }
  fit<-NULL
  pc<-if(spf_rule(inputs,"pce_tail")) c(long$PCE05YF05,p$pce_initial_amplitude,p$pce_fixed_decay) else unname(unlist(p$pce))
  if(spf_rule(inputs,"pce_tail")) {
    asym<-long$PCE05YF05
    starts<-rbind(c(pc[2],pc[3]),c(0.4,0.6),c(-0.1,0.1))
    # Optimize the first tail-year addition and decay. This is the same
    # exponential curve, with amplitude = first_addition * exp(decay*x0).
    # It avoids multiplying an enormous amplitude by a tiny exponential.
    x0<-fit_years[1]-t$pce_index_origin
    obj<-function(z) {
      v<-if(quarterly_pce) tail_values(c(asym,z[1]*exp(z[2]*x0),z[2])) else
        asym+z[1]*exp(-z[2]*(fit_years-fit_years[1]))
      (mean(v)-long$PCE10)^2+(mean(v)-backend$PCE)^2+k$inflation_weight*(get(64,Lp)-v[1]-k$inflation_step)^2
    }
    trials<-lapply(seq_len(nrow(starts)),function(i) {
      start<-c(starts[i,1]*exp(-starts[i,2]*x0),starts[i,2])
      control<-list(reltol=1e-15,maxit=10000)
      # Scale the optimizer coordinates to avoid a degenerate simplex on the
      # nearly flat decay direction after quarterly-level compounding.
      if(quarterly_pce) control$parscale<-c(0.1,1)
      o<-optim(start,obj,method="Nelder-Mead",control=control)
      if(o$convergence!=0 || !is.finite(o$value)) stop("PCE tail fit failed from start ",i,": ",o$message)
      c(amplitude=o$par[1]*exp(o$par[2]*x0),decay=o$par[2],objective=o$value)
    })
    trials<-do.call(rbind,trials)
    nonidentified<-any(vapply(combn(seq_len(nrow(trials)),2,simplify=FALSE),function(ix)
      abs(diff(trials[ix,"objective"]))<=1e-10 && max(abs(trials[ix[1],1:2]-trials[ix[2],1:2]))>1e-6,logical(1)))
    if(nonidentified) {
      decay<-pc[3]
      if(quarterly_pce) {
        # Quarterly compounding makes fiscal-year S64 nonlinear in amplitude.
        fixed<-optim(pc[2],function(a) pce_objective(c(asym,a,decay)),method="BFGS",
          control=list(reltol=1e-15,maxit=10000))
        if(fixed$convergence!=0L || !is.finite(fixed$value)) stop("Fixed-decay quarterly PCE fit failed")
        amplitude<-fixed$par
      } else {
        # With typed fiscal rates S64 is quadratic in amplitude.
        e<-exp(-decay*(fit_years-t$pce_index_origin)); m<-mean(e); first<-e[1]
        amplitude<-(m*(long$PCE10+backend$PCE-2*asym)+k$inflation_weight*first*(get(64,Lp)-asym-k$inflation_step))/(2*m*m+k$inflation_weight*first*first)
      }
      pc<-c(asym,amplitude,decay)
    } else pc<-c(asym,trials[which.min(trials[,"objective"]),1:2])
    fit<-list(trials=trials,nonidentified=nonidentified,parameters=pc)
  }
  quarterly_path<-NULL
  if(quarterly_pce) {
    path_end<-max(w$diagnostic_end_year,E+k$term_horizon,t$average_end_year)+1L
    quarterly_path<-spf_pce_quarterly_path(inputs,pc,path_end)
    row(64,tail_pce,spf_pce_fiscal_rates(quarterly_path,tail_pce))
  } else row(64,tail_pce,pc[1]+pc[2]*exp(-pc[3]*(tail_pce-t$pce_index_origin)))
  put("S64",pce_objective(pc))
  if(!is.null(overrides)) override_rows(c(15,63,64))
  row(65,H,100*(inputs$haver$R37-1))
  # Wedge anchor year: the history year, or under pgdp_first_year spf_quarterly
  # the first forecast year, set to SPF's chained GDP price forecast.
  anchor<-H
  if(boundary=="quarterly_chain" && spf_pgdp_first_year(inputs)=="spf_quarterly") {
    direct<-inputs[["pgdp_boundary_crosscheck",exact=TRUE]]
    if(length(direct)!=1L || !is.finite(direct)) stop("Missing SPF chained GDP price forecast for FY",F," (pgdp_boundary_crosscheck)")
    row(65,F,direct); anchor<-F
  }
  wedge_years<-(anchor+1L):(anchor+k$interpolation_years)
  if(any(!wedge_years %in% yrs)) stop("Window too short for wedge_weights")
  row(65,wedge_years,get(64,wedge_years)-(get(64,anchor)-get(65,anchor))*unlist(k$wedge_weights))
  tail<-future[future>max(wedge_years)]; row(65,tail,get(64,tail))
  y<-H:(max(wedge_years)+1L); row(66,y,get(64,y)-get(65,y))
  row(78,future,get(77,future)+p$funds_bill_spread)
  row(85,future,get(78,future)-get(64,future)); row(86,future,get(82,future)-get(78,future))
  row(87,future,get(82,future)-long$PCE10); row(89,future,get(87,future)-get(85,future))
  row(92,future,get(78,future))
  # The workbook averages next year's funds rate through t+10. Its terminal
  # hold is explicit; Q3's calendar-year rate hold supplies the same extension.
  forward_rate<-function(y) {if(y>max(future)) get(78,max(future)) else get(78,y)}
  row(93,forecast,vapply(forecast,function(y)mean(vapply((y+1):(y+k$term_horizon),forward_rate,numeric(1))),numeric(1)))
  if(length(extra)) row(93,extra,get(78,extra))
  row(94,future,get(82,future)-get(93,future))
  labels<-c(`13`="fy_real_gdp_growth",`15`="fy_pce",`16`="fy_unemployment",`17`="fy_tbill",`18`="fy_tbond",`40`="given_real_gdp_growth",`41`="calculated_real_gdp_growth",`42`="cbo_potential_growth",`43`="cbo_output_gap",`44`="gap_cbo_potential_spf",`45`="gap_okun",`46`="growth_okun_cbo",`48`="cbo_lf_growth",`49`="adjusted_lf_growth",`50`="hybrid_output_gap",`51`="alternate_potential_growth",`52`="growth_hybrid",`56`="productivity_nfb",`57`="productivity_gdp_employed",`58`="cbo_productivity",`59`="productivity_delta",`60`="alternate_productivity",`63`="given_pce",`64`="calculated_pce",`65`="pgdp_inflation",`66`="pce_pgdp_gap",`69`="given_unemployment",`70`="unemployment",`71`="nairu",`72`="cbo_nairu",`73`="unemployment_gap",`76`="given_tbill",`77`="tbill",`78`="ffr",`81`="given_tbond",`82`="tbond",`85`="ffr_less_pce",`86`="tbond_less_ffr",`87`="tbond_less_expected_pce",`89`="real_term_spread",`92`="forward_ffr",`93`="mpe10",`94`="term_premium")
  frame<-data.frame(year=yrs)
  for(n in names(r)) frame[[paste0("r",n,"_",labels[[n]])]]<-unname(r[[n]])
  # Export the Q1 workbook's computed interface from year-keyed rows.
  cols<-LETTERS[seq_along(yrs)+2L]
  for(n in names(r)) {v<-r[[n]]; finite<-is.finite(v); put(paste0(cols[finite],n),v[finite])}
  put("D3",F); put(paste0(LETTERS[5:7],3),F+1:3); put(paste0(cols,38),yrs)
  put(paste0(cols[-1],37),future-F+1L-k$index_offset)
  for(pair in list(c("RGDP",5),c("PCE",7),c("TBILL",9),c("TBOND",10))) {
    name<-pair[1]; n<-pair[2]
    if(!is.null(backend[[name]])) put(paste0("L",n),backend[[name]]); target<-long[[c(RGDP="RGDP10",PCE="PCE10",TBILL="BILL10",TBOND="BOND10")[[name]]]]; if(!is.null(target)) put(paste0("I",n),target)
    for(y in intersect(yrs,as.integer(names(annual[[name]])))) put(paste0(cols[match(y,yrs)],n),spf_at(annual[[name]],y,name))
  }
  put("C31",p$productivity_wedge)
  for(pair in list(c(40,"RGDP"),c(63,"PCE"),c(76,"TBILL"),c(81,"TBOND"))) {
    name<-pair[2]; target<-long[[c(RGDP="RGDP10",PCE="PCE10",TBILL="BILL10",TBOND="BOND10")[[name]]]]
    if(!is.null(target)) put(paste0("P",pair[1]),target)
    if(!is.null(backend[[name]])) put(paste0("Q",pair[1]),backend[[name]])
  }
  for(n in c(70,72)) {put(paste0("P",n),mean(get(n,forecast))); put(paste0("Q",n),mean(get(n,(L+1):t$average_end_year)))}
  put("Q71",long$UBAR); put("P46",mean(get(46,forecast))); put("Q46",mean(get(46,(L+1):t$average_end_year)))
  put("S56",mean(get(56,forecast))); put("P60",long$PROD10+p$productivity_wedge); put("S60",mean(get(60,forecast))-p$productivity_wedge)
  put("R48",increment); if(!productivity_decay) put("G56",plateau); put(c("R64","R65","R66"),pc)
  extension_cols<-LETTERS[(length(cols)+3L):(length(cols)+2L+k$term_horizon)]
  put(paste0(extension_cols,92),rep(get(78,max(future)),k$term_horizon))
  list(rows=frame,cells=cells,objectives=c(S50=cells[["S50"]],S64=cells[["S64"]]),inputs=inputs,pce_fit=fit,pce_quarterly_path=quarterly_path,derived=list(lf_increment=increment,productivity_plateau=plateau,productivity_decay=lambda,productivity_half_life=if(!is.null(lambda)) log(2)/lambda else NULL,pce=pc))
}

# Typed-mode workbook objective refit. This comparison starts at the stored
# point; the derived PCE fit above separately probes distinct starting points.
fit_spf_parameters <- function(inputs, reltol=1e-15, maxit=10000L) {
  if(any(unlist(inputs$rules)!="typed")) stop("fit_spf_parameters requires typed rules; derived PCE fits run in construct_spf")
  fitted<-inputs; diagnostics<-list()
  for(block in list(list(key="gap",objective="S50"),list(key="pce",objective="S64"))) {
    objective<-function(p) {trial<-fitted; trial$parameters[[block$key]]<-p; construct_spf(trial)$objectives[[block$objective]]}
    gradient<-function(p) {
      trial<-fitted; trial$parameters[[block$key]]<-p; a<-construct_spf(trial)$cells
      derivative<-function(t,sign)cbind(1,sign*exp(-p[3]*t),-sign*p[2]*t*exp(-p[3]*t))
      if(block$objective=="S50") {
        dm<-derivative(a[["L37"]],-1)[1,]; dn<-derivative(a[["M37"]],-1)[1,]
        n<-fitted$window$end_year-fitted$window$first_forecast_year+1L; nt<-fitted$tail$average_end_year-fitted$last_survey_year$RGDP
        2*fitted$constants$gap_weight*((a[["S51"]]-a[["P40"]])/n+(a[["S52"]]-a[["Q40"]])/nt)*dm+2*a[["N50"]]*dn
      } else {
        t<-a[paste0(LETTERS[7:13],37)]; dm<-colMeans(derivative(t,1)); dg<-derivative(t[1],1)[1,]
        avg<-mean(a[paste0(LETTERS[7:13],64)])
        2*((avg-a[["P63"]])+(avg-a[["Q63"]]))*dm-2*fitted$constants$inflation_weight*(a[["F64"]]-a[["G64"]]-fitted$constants$inflation_step)*dg
      }
    }
    start<-unname(unlist(fitted$parameters[[block$key]]))
    result<-optim(start,objective,gr=gradient,method="BFGS",control=list(reltol=reltol,maxit=maxit))
    if(result$convergence!=0L) stop("SPF fit failed for ",block$objective,": ",result$message)
    fitted$parameters[[block$key]]<-result$par
    diagnostics[[block$objective]]<-list(parameters=result$par,objective=result$value,stored_objective=objective(start),convergence=result$convergence,counts=result$counts)
  }
  list(inputs=fitted,construction=construct_spf(fitted),diagnostics=diagnostics)
}

map_spf_to_blsmm <- function(construction, baseline_exog, hist_data, mapping, create_forcing_spec, create_user_deltas) {
  inp<-construction$inputs; w<-inp$window; years<-w$first_forecast_year:w$end_year
  index<-match(years,construction$rows$year); b<-match(years,baseline_exog$year)
  if(anyNA(index)) stop("Construction missing forecast years: ",paste(years[is.na(index)],collapse=", "))
  if(anyNA(b)) stop("Baseline missing years: ",paste(years[is.na(b)],collapse=", "))
  for(v in c("glfstar","glqstar","pistar")) spf_required(baseline_exog[b,,drop=FALSE],v,"baseline_exog")
  allowed<-c(xgap="xgap",U="u",PI="pi",RF="rf",MPE10="mpe",TP="tp")
  if(!setequal(names(mapping$forced_rows),names(allowed))) stop("mapping$forced_rows must name xgap, U, PI, RF, MPE10, TP")
  fs<-create_forcing_spec(length(years)); ud<-create_user_deltas(length(years)); targets<-data.frame(year=years)
  for(v in names(mapping$forced_rows)) {
    entry<-mapping$forced_rows[[v]]
    if(!identical(entry$suffix,unname(allowed[[v]]))) stop("Invalid mapping suffix for ",v,": ",entry$suffix)
    row<-construction$rows[[entry$row]]
    if(is.null(row) || any(!is.finite(row[index]))) stop("Missing target row: ",entry$row)
    targets[[v]]<-row[index]; fs[[paste0("force_",entry$suffix)]]<-rep(1L,length(years)); fs[[paste0("forced_",entry$suffix)]]<-row[index]
  }
  ud$user_delta_lf<-construction$rows$r49_adjusted_lf_growth[index]-baseline_exog$glfstar[b]
  ud$user_delta_prod<-construction$rows$r57_productivity_gdp_employed[index]-baseline_exog$glqstar[b]
  spf_required(mapping,"other_delta","mapping")
  if(spf_rule(inp,"inflation_anchor")) ud$user_delta_pistar<-inp$long_run$PCE05YF05-baseline_exog$pistar[b] else {
    spf_required(mapping,"inflation_target_delta","mapping"); ud$user_delta_pistar<-rep(mapping$inflation_target_delta,length(years))
  }
  other<-setdiff(names(ud),c("user_delta_lf","user_delta_prod","user_delta_pistar"))
  for(name in other) ud[[name]]<-rep(mapping$other_delta,length(years))
  H<-w$first_forecast_year-1L; h<-which(hist_data$year==H)
  if(length(h)!=1L) stop("History missing unique anchor year: ",H)
  spf_required(hist_data[h,,drop=FALSE],c("GDP","PGDP"),"history anchor")
  history<-hist_data; gap<-construction$rows$r50_hybrid_output_gap[construction$rows$year==H]
  implied<-hist_data$GDP[h]/(1+gap/100)
  if(spf_rule(inp,"potential_anchor")) {history$GDPstar[h]<-implied; history$xgap[h]<-gap} else {
    spf_required(mapping,c("real_potential_anchor","real_gdp_for_gap"),"mapping")
    history$GDPstar[h]<-mapping$real_potential_anchor; history$xgap[h]<-100*(mapping$real_gdp_for_gap/history$GDPstar[h]-1)
  }
  nominal<-history$GDPstar[h]*history$PGDP[h]/100
  if(inp$boundary=="quarterly_chain") {
    spf_required(hist_data[h,,drop=FALSE],c("GDP$star2","debt_proxy_user","debt_proxy_base"),"complete history")
  } else history[["GDP$star2"]][h]<-nominal
  history[["GDP$star"]][h]<-nominal
  for(name in names(ud)) if(any(!is.finite(ud[[name]]))) stop("Nonfinite user delta: ",name)
  list(forcing_spec=fs,user_deltas=ud,hist_data=history,forced_targets=targets,construction_implied_potential_anchor=implied)
}

spf_actual_values <- function(d,periods,s,allow_missing=character()) {
    i <- match(periods,d$period); v <- d$value[i]
    bad <- is.na(i) | !is.finite(v)
    if(any(bad & !periods %in% allow_missing)) stop("Missing ",s,": ",paste(periods[bad & !periods %in% allow_missing],collapse=", "))
    if(length(allow_missing) && !all(allow_missing %in% periods[bad])) stop("Expected missing unemployment month absent from missing set: ",allow_missing)
    v[!bad]
  }
