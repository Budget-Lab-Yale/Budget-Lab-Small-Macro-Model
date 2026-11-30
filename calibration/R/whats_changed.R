# What changed since spring: block-swapped builder runs between the spring
# reference S (calibration/config/spf_2026q1_fall_rules.yaml) and the fall
# baseline F (calibration/config/spf_2026q4.yaml), their attribution, and the
# rate counterfactual on F's economy.
#
# A state is a five-element spring/fall switch over the builder's swap units
#   D data since spring (history revisions and the FY2026 outcome)
#   T tariff revenue loss    G growth and jobs outlook
#   P inflation outlook      R rate outlook
# written as a code such as "10111" (1 = fall) in the order D T G P R.
# The analysis reports three blocks, E (economy and data since spring), T, and
# R, built from the eight states in which D, G, and P switch together (E = D,
# G, and P). The other 24 codes remain buildable but are not part of it.
# Every state is built and solved by spf_calibrate(), the builder's own path:
#   D selects the world. Spring: spring-vintage history through FY2025, FY2026
#     a forecast year from the Q1 survey, window FY2026-2036. Fall: releveled
#     history, FY2026 actuals as the history row, window FY2027-2036.
#   T switches tariff_adjustment.enabled (window FY2027-2036 in both worlds).
#   G, P, R replace the survey-derived fiscal-year paths from the fall first
#     forecast year (FY2027) on with the other survey's, as that survey's own
#     construction (S's for Q1, F's for Q4) produces them, through
#     construct_spf()'s survey_overrides; G also carries the NAIRU, RGDP10,
#     PROD10, and the annual growth medians, P the long-run inflation medians.
#     R carries the bill and bond rows of the construction they come from,
#     after CY2029 as that construction's post-2029 rate rule extends them
#     (S and F share the rule, rules.rate_tail: converge_neutral, so the
#     extended rows differ only through each survey's rates and inflation
#     anchor). The override records the survey it came from
#     (survey_overrides$source).
source("calibration/R/spf_baseline_package.R")

wc_blocks <- c("D","T","G","P","R")

wc_parse <- function(code) {
  if(!is.character(code) || length(code)!=1L || !grepl("^[01]{5}$",code)) stop("State code must be five 0/1 characters (D T G P R): ",code)
  setNames(ifelse(strsplit(code,"")[[1]]=="1","fall","spring"),wc_blocks)
}
wc_code <- function(fall_blocks) paste(as.integer(wc_blocks %in% fall_blocks),collapse="")

# Keys that must agree between the spring and fall configs for S to be the Q1
# survey under the fall rules, including every rule (the post-2029 rate rule
# among them) and every parameter. Window-tied keys are checked separately.
wc_check_configs <- function(fall,spring) {
  same<-c("natural_rate","fiscal_rule","sources","baseline_files","constants","mapping","rules","last_survey_year",
    "long_run_surveys","parameters","boundary","ltbo_config")
  for(key in same) if(!identical(fall[[key]],spring[[key]])) stop("Spring config differs from the fall config in ",key)
  ft<-fall$tariff_adjustment; st<-spring$tariff_adjustment
  if(!isTRUE(ft$enabled) || !identical(st$enabled,FALSE)) stop("Tariff adjustment must be on in the fall config and off in the spring config")
  ft$enabled<-NULL; st$enabled<-NULL
  if(!identical(ft,st)) stop("Spring and fall tariff_adjustment blocks differ beyond enabled")
  for(key in c("average_first_year","average_end_year","unemployment_endpoint","pce_index_origin"))
    if(!identical(fall$tail[[key]],spring$tail[[key]])) stop("Spring config tail differs: ",key)
  if(fall$window$end_year!=spring$window$end_year) stop("Spring and fall windows must end in the same year")
  if(spring$window$first_forecast_year!=fall$window$first_forecast_year-1L) stop("Spring first forecast year must precede the fall one by a year")
  invisible(TRUE)
}

# Reads every input once and builds the two endpoints natively. The spring
# config's current-vintage FY2025 actuals file is read only for the D block's
# FY2026 level-accounting split (wc_d_split).
wc_context <- function(fall_path,spring_path,root=find_calibration_root()) {
  fall<-load_spf_config(fall_path); spring<-load_spf_config(spring_path)
  wc_check_configs(fall,spring)
  current<-spring
  for(key in c("current_vintage_actuals_file","current_vintage_extracted_source"))
    if(is.null(spring[[key]]) || !nzchar(spring[[key]])) stop("Missing spring config key: ",key)
  current$actuals_file<-spring$current_vintage_actuals_file
  current$actuals$extracted_source<-spring$current_vintage_extracted_source
  validate_spf_config(current)
  configs<-list(spring=spring,fall=fall)
  inputs<-lapply(configs,function(cfg) read_spf_construction_inputs(TRUE,cfg,root))
  S<-spf_calibrate(spring,inputs$spring,root)
  F<-spf_calibrate(fall,inputs$fall,root)
  list(root=root,configs=configs,inputs=inputs,current_vintage_actuals=read_spf_actuals(current,root)$values,
    current_vintage_file=current$actuals_file,S=S,F=F,
    from_year=as.integer(fall$window$first_forecast_year),end_year=as.integer(fall$window$end_year),
    spring_history_year=as.integer(spring$window$first_forecast_year)-1L,
    paths=list(fall=fall_path,spring=spring_path))
}

wc_source_rows <- function(con,columns,from) {
  out<-list()
  for(n in names(columns)) {
    col<-columns[[n]]; v<-con$rows[[col]]
    if(is.null(v)) stop("Source construction lacks ",col)
    keep<-con$rows$year>=from & is.finite(v)
    out[[n]]<-setNames(v[keep],con$rows$year[keep])
  }
  out
}

wc_state_inputs <- function(code,ctx) {
  sw<-wc_parse(code)
  native<-sw[["D"]]
  config<-ctx$configs[[native]]; inputs<-ctx$inputs[[native]]
  enabled<-sw[["T"]]=="fall"
  config$tariff_adjustment$enabled<-enabled; inputs$tariff_adjustment$enabled<-enabled
  source_con<-function(b) if(sw[[b]]=="fall") ctx$F$construction else ctx$S$construction
  source_inp<-function(b) if(sw[[b]]=="fall") ctx$inputs$fall else ctx$inputs$spring
  ov<-list(from_year=ctx$from_year,detail=list(),rows=list(),source=list())
  if(sw[["G"]]!=native) {
    con<-source_con("G"); inp<-source_inp("G")
    ov$detail<-wc_source_rows(con,c(RGDP="r13_fy_real_gdp_growth",UNEMP="r16_fy_unemployment"),ctx$from_year)
    for(s in c("UBAR","RGDP10","PROD10")) inputs$long_run[[s]]<-inp$long_run[[s]]
    inputs$annual$RGDP<-inp$annual$RGDP
    ov$source$G<-list(survey=inp$survey,nairu_survey=inp$nairu_survey,RGDP10=inp$long_run_surveys$RGDP10,PROD10=inp$long_run_surveys$PROD10)
  }
  if(sw[["P"]]!=native) {
    con<-source_con("P"); inp<-source_inp("P")
    ov$rows<-c(ov$rows,wc_source_rows(con,c(`15`="r15_fy_pce",`63`="r63_given_pce",`64`="r64_calculated_pce"),ctx$from_year))
    for(s in c("PCE10","PCE5YR","PCE05YF05","CPI5YR","CPI05YF05")) inputs$long_run[[s]]<-inp$long_run[[s]]
    ov$source$P<-list(survey=inp$survey)
  }
  if(sw[["R"]]!=native) {
    con<-source_con("R"); inp<-source_inp("R")
    ov$rows<-c(ov$rows,wc_source_rows(con,c(`17`="r17_fy_tbill",`18`="r18_fy_tbond",`76`="r76_given_tbill",`81`="r81_given_tbond",
      `77`="r77_tbill",`82`="r82_tbond"),ctx$from_year))
    ov$source$R<-list(survey=inp$survey)
  }
  if(length(ov$detail) || length(ov$rows)) inputs$survey_overrides<-ov
  validate_spf_config(config)
  list(config=config,inputs=inputs,switch=sw)
}

wc_build_state <- function(code,ctx) {
  s<-wc_state_inputs(code,ctx)
  res<-spf_calibrate(s$config,s$inputs,ctx$root)
  res$state_code<-code; res$switch<-s$switch
  res
}

# Measures. Flows sum FY2027-2036; stocks and rates are FY2036; the FY2026
# debt ratio (history row in the fall world) is reported as its own measure.
wc_measure_table <- function(from,to) data.frame(
  measure=c("debt_gdp","debt","deficit","net_interest","receipts","primary_outlays","RG","primary_deficit","debt_gdp_FY2026"),
  label=c("Debt held by the public / nominal GDP","Debt held by the public","Total deficit","Net interest","Receipts","Primary outlays",
    "Effective interest rate on debt (RG)","Primary deficit","Debt held by the public / nominal GDP"),
  unit=c("percent of GDP (differences in pp)",rep("billions of current dollars",5),"percent (differences in pp)","billions of current dollars","percent of GDP (differences in pp)"),
  window=c(paste0("FY",to," end of year"),paste0("FY",to," end of year"),rep(paste0("FY",from,"-",to," cumulative"),4),paste0("FY",to),
    paste0("FY",from,"-",to," cumulative"),paste0("FY",from-1L," end of year")),
  headline=c(TRUE,TRUE,TRUE,TRUE,TRUE,TRUE,TRUE,FALSE,FALSE),stringsAsFactors=FALSE)

wc_measures <- function(res,from,to) {
  u<-res$calibration$unforced; w<-u$year>=from & u$year<=to
  if(sum(w)!=to-from+1L || !any(u$year==to)) stop("Solution does not cover FY",from,"-",to)
  receipts<-u$rgfr_star/100*u[["GDP$star"]]; outlays<-u$rgfop_star/100*u[["GDP$star"]]
  e<-u$year==to; y26<-from-1L
  if(any(u$year==y26)) {d26<-u$D[u$year==y26]; g26<-u[["GDP$"]][u$year==y26]} else {
    h<-res$mapped$hist_data[res$mapped$hist_data$year==y26,]
    if(nrow(h)!=1L) stop("Missing FY",y26," history row"); d26<-h$D; g26<-h[["GDP$"]]
  }
  c(debt_gdp=u$D_pct_GDP[e],debt=u$D[e],deficit=-sum(u$BUD[w]),net_interest=sum(u$NI[w]),receipts=sum(receipts[w]),
    primary_outlays=sum(outlays[w]),RG=u$RG[e],primary_deficit=-sum(u$BUDP[w]),debt_gdp_FY2026=100*d26/g26,
    GDP_nominal_FY2036=u[["GDP$"]][e],debt_FY2026=d26,GDP_nominal_FY2026=g26)
}

wc_all_codes <- function() apply(expand.grid(rep(list(0:1),length(wc_blocks)))[,length(wc_blocks):1],1,paste,collapse="")

wc_order_codes <- function(order) {
  codes<-character(length(order)+1L); fall<-character()
  codes[1]<-wc_code(fall)
  for(i in seq_along(order)) {fall<-c(fall,order[i]); codes[i+1L]<-wc_code(fall)}
  codes
}

wc_sequential <- function(values,order,measures) {
  codes<-wc_order_codes(order); rows<-list()
  for(i in seq_along(order)) for(m in measures$measure)
    rows[[length(rows)+1L]]<-data.frame(order=paste(order,collapse=">"),step=i,block=order[i],from_state=codes[i],to_state=codes[i+1L],
      measure=m,contribution=values[codes[i+1L],m]-values[codes[i],m],stringsAsFactors=FALSE)
  do.call(rbind,rows)
}

wc_shapley <- function(values,measures) {
  n<-length(wc_blocks); rows<-list()
  for(b in seq_len(n)) for(m in measures$measure) {
    total<-0
    for(code in rownames(values)) {
      bits<-as.integer(strsplit(code,"")[[1]])
      if(bits[b]==1L) next
      with<-bits; with[b]<-1L; s<-sum(bits)
      weight<-factorial(s)*factorial(n-s-1L)/factorial(n)
      total<-total+weight*(values[paste(with,collapse=""),m]-values[code,m])
    }
    rows[[length(rows)+1L]]<-data.frame(block=wc_blocks[b],measure=m,contribution=total,stringsAsFactors=FALSE)
  }
  do.call(rbind,rows)
}

# ---- Primitive inputs: each change belongs to the block that is swapped ------
# A state's primitive inputs: the config fields the builder reads; the actuals,
# history, and LTBO files those fields select, by sha256; and the survey median
# rows it reads, recorded by series as the survey whose row supplies
# them (the native survey, or the source survey of an override), with the
# long-run medians' and annual growth medians' values. Derived quantities
# (construction rows, override values, exog, forcing targets, history rows)
# are not primitive and are not diffed. Config keys that select or hold survey
# rows are recorded under the survey rows; documentation keys that the
# construction and solve do not read are excluded (listed in the map).
wc_doc_keys <- c("pgpf","rate_benchmark","survey_metadata")
wc_survey_keys <- c("survey","nairu_survey","long_run_surveys","annual")

wc_primitives <- function(res,ctx) {
  cfg<-res$config; inp<-res$inputs
  text<-function(v) if(is.numeric(v)) sprintf("%.17g",v) else as.character(v)
  flat<-function(x,prefix) {v<-unlist(x); if(is.null(v)) return(character()); setNames(text(v),paste0(prefix,names(v)))}
  out<-flat(cfg[setdiff(names(cfg),c(wc_doc_keys,wc_survey_keys))],"config:")
  for(k in c("actuals_file","current_vintage_actuals_file","ltbo_config",paste0("baseline_files.",names(cfg$baseline_files)))) {
    path<-out[paste0("config:",k)]
    if(is.na(path)) next
    full<-file.path(ctx$root,path); if(!file.exists(full)) stop("Missing selected file ",full)
    out[paste0("files:",k,".sha256")]<-digest::digest(file=full,algo="sha256")
  }
  src<-inp[["survey_overrides",exact=TRUE]]$source
  lab<-function(b,field) if(!is.null(src[[b]])) src[[b]][[field]] else
    switch(field,survey=inp$survey,nairu_survey=cfg$nairu_survey,RGDP10=cfg$long_run_surveys$RGDP10,PROD10=cfg$long_run_surveys$PROD10)
  span<-sprintf("FY%d-%d",ctx$from_year,cfg$window$end_year)
  H<-cfg$window$first_forecast_year-1L
  rows<-c(lab("G","survey"),lab("G","survey"),lab("G","nairu_survey"),lab("G","RGDP10"),lab("G","PROD10"),
    lab("P","survey"),lab("P","survey"),lab("R","survey"),lab("R","survey"),
    if(H<ctx$from_year-1L) inp$survey else "none (FY2026 is the history row)")
  names(rows)<-c(paste0("G.real_gdp_growth.",span),paste0("G.unemployment.",span),"G.NAIRU","G.RGDP10","G.PROD10",
    paste0("P.pce_inflation.",span),"P.long_run_inflation_medians",paste0("R.tbill.",span),paste0("R.tbond.",span),
    sprintf("FY%d.forecast_quarterly_medians",ctx$from_year-1L))
  out[paste0("survey_rows:",names(rows))]<-rows
  lr<-unlist(inp$long_run); out[paste0("survey_values:long_run.",names(lr))]<-text(lr)
  ra<-unlist(inp$annual$RGDP); out[paste0("survey_values:annual.RGDP.",names(ra))]<-text(ra)
  out
}

# Field-to-block map. Each rule assigns the primitive fields its pattern
# matches to the swap unit whose inputs they are (D, T, G, P, or R, as defined
# at the top of this file) or to the settings common to every state, and
# records a description of those inputs (block_inputs) and why they belong
# there (assignment_reason). The first matching rule
# assigns a field; a field no rule matches is unassigned, and a changed
# unassigned field fails the check in wc_w3().
wc_w3_map_rules <- function() {
  last<-"an input of this block, swapped with the block"
  d_files<-"History vintage files (`fy2025_actuals_spring.csv` / `fy2025_actuals_current.csv`; BEA, BLS, and Federal Reserve Board H.15 series retrieved through Haver Analytics, by vintage), the FY2026 actuals file (BEA, MBR, MTS, Treasury debt, including the IEEPA refunds and other means of financing)"
  g<-"Survey rows for real GDP growth, unemployment, the NAIRU survey vintage, RGDP10 and PROD10"
  p<-"Survey rows for PCE inflation and the long-run inflation medians (PCE05YF05, PCE10), which set the derived inflation-target delta"
  common<-"held the same in every state, so it may not change between states"
  r<-rbind(
    c("^config:actuals\\.first_year_actual_quarters$","D","Number of actual quarters in the first forecast year (`actuals.first_year_actual_quarters`)",last),
    c("^(config|files):(actuals_file|current_vintage_actuals_file|current_vintage_extracted_source)(\\.sha256)?$","D",d_files,last),
    c("^config:actuals\\.","D",d_files,last),
    c("^config:(window\\.first_forecast_year|tail\\.lf_solve_first_year|tail\\.lf_solve_end_year)$","D",
      "Spring setting: FY2026 a forecast year from the Q1 survey; fall setting: FY2026 actuals as the history row","set by the D block's spring or fall setting"),
    c("^survey_rows:FY[0-9]+\\.forecast_quarterly_medians$","D",
      "FY2026 in S is the Q1 survey's forecast for that year, and its replacement by actuals is part of D","replacing the FY2026 forecast with actuals is part of the D block"),
    c("^config:tariff_adjustment\\.enabled$","T","The tariff adjustment switch (`tariff_adjustment.enabled`)",last),
    c("^survey_rows:G\\.","G",g,last),
    c("^survey_values:long_run\\.(UBAR|RGDP10|PROD10)$","G",g,last),
    c("^survey_values:annual\\.RGDP\\.","G",g,last),
    c("^survey_rows:P\\.","P",p,last),
    c("^survey_values:long_run\\.(PCE10|PCE5YR|PCE05YF05|CPI5YR|CPI05YF05)$","P",p,last),
    c("^survey_rows:R\\.","R","Survey rows for TBILL and TBOND",last),
    c("^config:window\\.(end_year|diagnostic_end_year)$","common","the eleven-year window",common),
    c("^config:constants\\.term_horizon$","common","`term_horizon` (10)",common),
    c("^config:fiscal_rule$","common","the R4/O1 fiscal rule",common),
    c("^config:parameters\\.productivity_half_life$","common","the typed productivity half-life (1.756 years)",common),
    c("^config:parameters\\.funds_bill_spread$","common","the funds-bill spread",common),
    c("^config:tariff_adjustment\\.(first_year|end_year)$","common","the tariff allocation window FY2027-2036",common))
  data.frame(pattern=r[,1],block=r[,2],block_inputs=r[,3],assignment_reason=r[,4],stringsAsFactors=FALSE)
}

wc_w3_assign <- function(keys,rules=wc_w3_map_rules()) {
  i<-vapply(keys,function(k) {m<-which(vapply(rules$pattern,grepl,logical(1),x=k)); if(length(m)) m[1] else NA_integer_},integer(1))
  data.frame(key=keys,table=sub(":.*$","",keys),field=sub("^[^:]*:","",keys),block=ifelse(is.na(i),"unassigned",rules$block[i]),
    block_inputs=ifelse(is.na(i),"",rules$block_inputs[i]),assignment_reason=ifelse(is.na(i),"",rules$assignment_reason[i]),stringsAsFactors=FALSE)
}

# Every primitive field seen in any state, its block, and whether it differs
# between any two states.
wc_w3_map <- function(primitives) {
  keys<-sort(unique(unlist(lapply(primitives,names))))
  out<-wc_w3_assign(keys)
  out$varies_across_states<-vapply(keys,function(k) length(unique(vapply(primitives,function(p) if(k %in% names(p)) p[[k]] else "<absent>",character(1))))>1L,logical(1))
  out$key<-NULL
  out
}

wc_w3 <- function(primitives,order) {
  codes<-wc_order_codes(order); rows<-list()
  for(i in seq_along(order)) {
    a<-primitives[[codes[i]]]; b<-primitives[[codes[i+1L]]]
    keys<-union(names(a),names(b))
    changed<-keys[vapply(keys,function(k) !identical(unname(a[k]),unname(b[k])),logical(1))]
    if(!length(changed)) {rows[[length(rows)+1L]]<-data.frame(order=paste(order,collapse=">"),step=i,block=order[i],table="",field="(no primitive input change)",years="",allowed=TRUE); next}
    m<-wc_w3_assign(changed)
    rows[[length(rows)+1L]]<-data.frame(order=paste(order,collapse=">"),step=i,block=order[i],table=m$table,field=m$field,years="",allowed=m$block==order[i],stringsAsFactors=FALSE)
  }
  do.call(rbind,rows)
}

# Survey reads that an override replaces must not reach the solve. Perturbs
# the native survey's medians for every overridden block's series (annual
# medians the override does not replace, and quarterly medians outside the
# spring world's FY2026 boundary, which D owns), recomputes the fall world's
# first-year boundary values from them as the reader does, rebuilds, and
# returns the largest change in the solution, forcing targets, and exog.
# `blocks` replaces the overridden blocks for a control run on a state without
# overrides, where the same perturbation must move the solve.
wc_dead_read_check <- function(code,ctx,bump=0.05,blocks=NULL) {
  s<-wc_state_inputs(code,ctx); ov<-s$inputs[["survey_overrides",exact=TRUE]]
  if(is.null(blocks)) {if(is.null(ov)) return(NULL); blocks<-names(ov$source)}
  base<-spf_calibrate(s$config,s$inputs,ctx$root)
  inp<-s$inputs; p<-inp$survey_data; spring_world<-s$switch[["D"]]=="spring"
  H<-s$config$window$first_forecast_year-1L
  boundary<-as.character(spf_first_year_suffixes(p$survey,H+1L))
  series<-list(G=c("RGDP","UNEMP"),P="PCE",R=c("TBILL","TBOND"))
  touched<-character()
  for(b in blocks) for(x in series[[b]]) {
    # An overridden G carries its source's annual growth medians.
    if(!(b=="G" && x=="RGDP" && !is.null(ov$source$G))) {
      inp$annual[[x]]<-lapply(inp$annual[[x]],function(v) v+bump); touched<-c(touched,paste0("annual ",x))
    }
    k<-names(p$quarterly[[x]]); if(spring_world) k<-setdiff(k,boundary)
    p$quarterly[[x]][k]<-p$quarterly[[x]][k]+bump; touched<-c(touched,paste0("quarterly ",x," suffixes ",paste(k,collapse=",")))
  }
  inp$survey_data<-p
  if(!spring_world) {
    a<-inp$actuals_data
    av<-function(v) {x<-a$values$value[a$values$variable==v & a$values$fy==H]; if(length(x)!=1L) stop("Missing actuals ",v); x}
    chain<-function(name,series,var) {
      levels<-a$boundary$last_quarter[[series]]*cumprod((1+p$quarterly[[name]][boundary]/100)^(1/4))
      100*(mean(levels)/av(var)-1)
    }
    for(b in blocks) for(x in series[[b]]) {
      inp$boundary_values[[x]]<-switch(x,RGDP=chain("RGDP","gdph","GDP"),PCE=chain("PCE","jc","PCE_index"),mean(p$quarterly[[x]][boundary]))
      touched<-c(touched,paste0("boundary value ",x))
    }
  }
  run<-spf_calibrate(s$config,inp,ctx$root)
  gap<-function(x,y) {n<-intersect(names(x)[vapply(x,is.numeric,logical(1))],names(y)); if(!identical(x$year,y$year)) stop("Dead-read check years differ"); max(vapply(n,function(v) max(abs(x[[v]]-y[[v]]),na.rm=TRUE),numeric(1)))}
  data.frame(state=code,world=s$switch[["D"]],perturbed_blocks=paste(blocks,collapse="+"),
    overridden=if(is.null(ov)) "none" else paste(names(ov$source),collapse="+"),perturbation=bump,perturbed=paste(touched,collapse="; "),
    max_abs_change_solution=gap(base$calibration$unforced,run$calibration$unforced),
    max_abs_change_forcing_targets=gap(base$mapped$forced_targets,run$mapped$forced_targets),
    max_abs_change_exog=gap(base$fiscal$exog,run$fiscal$exog),stringsAsFactors=FALSE)
}

# ---- Tariff allocation in dollars --------------------------------------------
wc_tariff_allocation <- function(res,root) {
  t<-res$fiscal$tariff
  cb<-spf_cbo_potential(res$history$canonical,res$inputs$baseline$exog,res$config,root)
  nominal<-cb[["GDP$star"]][match(t$year,cb$year)]
  if(anyNA(nominal)) stop("Missing CBO nominal potential for the tariff allocation")
  data.frame(year=t$year,receipts_share_reduction=t$receipts_share_reduction,cbo_nominal_potential=nominal,
    allocation_billions=t$receipts_share_reduction*nominal/100,enabled=isTRUE(res$config$tariff_adjustment$enabled))
}

# ---- D block: FY2026 debt/GDP split by level accounting ---------------------
# r = Y_FY2025(current) / Y_FY2025(spring) - 1; dD = D_FY2025(current) -
# D_FY2025(spring); revisions = 100*[(D_S + dD)/(Y_S*(1 + r)) - D_S/Y_S];
# outcome = 100*(D_F/Y_F - D_S/Y_S) - revisions.
wc_d_split <- function(ctx) {
  H0<-ctx$spring_history_year
  pick<-function(tab,v,fy,label) {x<-tab$value[tab$variable==v & tab$fy==fy]; if(length(x)!=1L || !is.finite(x)) stop("Missing ",label," ",v," FY",fy); x}
  spring<-ctx$inputs$spring$actuals_data$values; current<-ctx$current_vintage_actuals; fall<-ctx$inputs$fall$actuals_data$values
  for(v in c("GDP_nominal","D")) if(!identical(pick(current,v,H0,"current-vintage"),pick(fall,v,H0,"fall actuals")))
    stop("Current-vintage FY",H0," ",v," differs from the fall build's actuals file")
  y_s<-pick(spring,"GDP_nominal",H0,"spring-vintage"); y_c<-pick(current,"GDP_nominal",H0,"current-vintage")
  d_s<-pick(spring,"D",H0,"spring-vintage"); d_c<-pick(current,"D",H0,"current-vintage")
  y26<-H0+1L; s<-ctx$S$calibration$unforced; h<-ctx$F$mapped$hist_data
  DS<-s$D[s$year==y26]; YS<-s[["GDP$"]][s$year==y26]; DF<-h$D[h$year==y26]; YF<-h[["GDP$"]][h$year==y26]
  if(length(c(DS,YS,DF,YF))!=4L) stop("Missing FY",y26," levels for the D split")
  r<-y_c/y_s-1; dD<-d_c-d_s
  total<-100*(DF/YF-DS/YS); revisions<-100*((DS+dD)/(YS*(1+r))-DS/YS)
  data.frame(item=c(sprintf("D_FY%d spring vintage",H0),sprintf("D_FY%d current vintage",H0),sprintf("Y_FY%d spring vintage",H0),sprintf("Y_FY%d current vintage",H0),
      "r = Y current / Y spring - 1","dD_rev = D current - D spring",sprintf("D_S FY%d",y26),sprintf("Y_S FY%d",y26),sprintf("D_F FY%d",y26),sprintf("Y_F FY%d",y26),
      sprintf("debt/GDP S FY%d",y26),sprintf("debt/GDP F FY%d",y26),"total change F - S","FY2025 revisions","FY2026 outcome"),
    value=c(d_s,d_c,y_s,y_c,r,dD,DS,YS,DF,YF,100*DS/YS,100*DF/YF,total,revisions,total-revisions),
    unit=c(rep("billions of current dollars",4),"ratio","billions of current dollars",rep("billions of current dollars",4),"percent of GDP","percent of GDP",rep("percentage points",3)),
    source=c(ctx$configs$spring$actuals_file,ctx$current_vintage_file,ctx$configs$spring$actuals_file,ctx$current_vintage_file,"computed","computed",
      "S solution","S solution","F history row (FY2026 actuals)","F history row (FY2026 actuals)","computed","computed","computed",
      "100*[(D_S + dD_rev)/(Y_S*(1 + r)) - D_S/Y_S]","total - revisions"),
    window=c(rep(paste0("FY",H0),6),rep(paste0("FY",y26),9)),stringsAsFactors=FALSE)
}

# ---- Productivity-start diagnostic -------------------------------------------
# F with the productivity decay starting from `start` (percent) in place of
# F's history-year actual; everything else fall. `roundtrip_tolerance` is the
# diagnostic's own round-trip guard (1e-5 on the Q4 build); the builds of S,
# F, and the states keep 2e-8.
wc_productivity_start_run <- function(ctx,start,roundtrip_tolerance=2e-8) {
  inputs<-ctx$inputs$fall; inputs$productivity_decay_start<-start
  spf_calibrate(ctx$configs$fall,inputs,ctx$root,roundtrip_tolerance=roundtrip_tolerance)
}

# Rate counterfactual on a package: xgap, U, PI forced to `macro`, TP forced to
# `tp`, RF and MPE10 unforced with epsrf and epsmpe replaced by `eps` in its years.
wc_rate_run <- function(package,macro,tp,eps,id) {
  base<-spf_package_scenario(package,list(id=paste0(id,"_reference")))
  years<-base$year
  targets<-data.frame(year=years)
  for(v in c("xgap","U","PI")) {
    i<-match(years,macro$year); if(anyNA(i)) stop("Rate counterfactual macro path misses years: ",v)
    targets[[v]]<-macro[[v]][i]
  }
  i<-match(years,tp$year); if(anyNA(i)) stop("Rate counterfactual TP path misses years")
  targets$TP<-tp$TP[i]
  fs<-build_ltbo_forcing_spec(targets,create_forcing_spec,forced=c("xgap","U","PI","TP"))
  resid<-package$baseline_resid
  j<-match(eps$year,resid$year); if(anyNA(j)) stop("Residual transplant years outside the package")
  resid$epsrf[j]<-eps$epsrf; resid$epsmpe[j]<-eps$epsmpe
  run<-spf_package_scenario(package,list(id=id,forcing_spec=fs,resid_override=list(epsrf=resid$epsrf,epsmpe=resid$epsmpe)))
  if(!all(run$solver_converged)) stop("Rate counterfactual failed to converge: ",id)
  run
}

# rfstar = canonical rfstar + debt term + gradual growth term + direct delta
# (model/v1_8/neutral_rate.R:63-70), from a calibration solution.
wc_rfstar_parts <- function(res) {
  u<-res$calibration$unforced; ex<-res$fiscal$exog
  base<-ex$rfstar[match(u$year,ex$year)]
  direct<-res$mapped$user_deltas$user_delta_rfstar_direct
  data.frame(year=u$year,rfstar=u$rfstar,rfstar_debt=u$debt_contrib,rfstar_growth=u$gradual_growth,
    rfstar_other=u$rfstar-u$debt_contrib-u$gradual_growth,rfstar_base=base,rfstar_direct=direct)
}

wc_rate_decomposition <- function(cf,S,F,years,params) {
  s<-S$calibration$unforced; parts_s<-wc_rfstar_parts(S); parts_f<-wc_rfstar_parts(F)
  rows<-list()
  for(y in years) {
    a<-cf[cf$year==y,]; b<-s[s$year==y,]; pf<-parts_f[parts_f$year==y,]; ps<-parts_s[parts_s$year==y,]
    if(nrow(a)!=1L || nrow(b)!=1L || nrow(pf)!=1L || nrow(ps)!=1L) stop("Missing rate decomposition year ",y)
    # The counterfactual's rfstar is F's folded rfstar; any gap to F's
    # calibration rfstar is counted with "other".
    d_debt<-pf$rfstar_debt-ps$rfstar_debt; d_growth<-pf$rfstar_growth-ps$rfstar_growth
    d_other<-(a$rfstar-pf$rfstar)+(pf$rfstar_other-ps$rfstar_other)
    d_pi<-a$PI-b$PI; d_pistar<-a$PISTAR-b$PISTAR; d_pie<-a$PIE-b$PIE
    rf_infl<-d_pi+params$mu_1*(d_pi-d_pistar)+params$mu_2*(d_pie-d_pistar)
    rf_ugap<-params$mu_3*((a$UN_path-a$U)-(b$UN_path-b$U))
    d_rf<-a$RF-b$RF; d_mpe<-a$MPE10-b$MPE10
    rows[[length(rows)+1L]]<-data.frame(year=y,variable="RF",model_implied=a$RF,spring=b$RF,total=d_rf,
      inflation_terms=rf_infl,unemployment_gap_term=rf_ugap,rfstar_debt=d_debt,rfstar_growth=d_growth,rfstar_other=d_other,
      residual_unexplained=d_rf-(rf_infl+rf_ugap+d_debt+d_growth+d_other))
    m_infl<-params$phi_1*rf_infl+(1-params$phi_1)*(d_pie+params$phi_2*(d_pie-d_pistar))
    m_ugap<-params$phi_1*rf_ugap
    rows[[length(rows)+1L]]<-data.frame(year=y,variable="MPE10",model_implied=a$MPE10,spring=b$MPE10,total=d_mpe,
      inflation_terms=m_infl,unemployment_gap_term=m_ugap,rfstar_debt=d_debt,rfstar_growth=d_growth,rfstar_other=d_other,
      residual_unexplained=d_mpe-(m_infl+m_ugap+d_debt+d_growth+d_other))
  }
  out<-do.call(rbind,rows)
  out$unit<-"percentage points (model-implied minus spring reference S)"

  out$window<-paste0("FY",out$year)
  out
}

# Forced rate paths on a package with xgap, U, PI at the package's own paths
# (the spf_rate_analysis.R route); returns the run.
wc_forced_rate_run <- function(package,rates,id) {
  base<-spf_package_scenario(package,list(id=paste0(id,"_reference")))
  targets<-base[c("year","xgap","U","PI","RF","MPE10","TP")]
  i<-match(targets$year,rates$year)
  if(anyNA(i)) stop("Forced rate path misses package years: ",id)
  for(v in c("RF","MPE10","TP")) targets[[v]]<-rates[[v]][i]
  fs<-build_ltbo_forcing_spec(targets,create_forcing_spec,forced=c("xgap","U","PI","RF","MPE10","TP"))
  run<-spf_package_scenario(package,list(id=id,forcing_spec=fs))
  if(!all(run$solver_converged)) stop("Forced rate run failed: ",id)
  for(v in c("xgap","U","PI")) if(max(abs(run[[v]]-base[[v]]))>=1e-6) stop("Forced rate run moves ",v,": ",id)
  list(run=run,base=base)
}

# Excel Q1 calibration (calibration/golden/spf_model.csv, section solution)
# against S. Fiscal differences are split with two builder variants of S:
# fiscal_rule current_block (the Excel fiscal block) and, on top of it,
# natural_rate cbo (the Excel NAIRU path). The remainder is the forced macro
# paths, growth and inflation-anchor deltas, and history-row anchor of the
# construction rules.
wc_excel_comparison <- function(ctx,golden_path) {
  g<-read.csv(golden_path,stringsAsFactors=FALSE)
  sol<-g[g$section=="solution",]
  spring<-ctx$configs$spring; inp<-ctx$inputs$spring
  v1c<-spring; v1c$fiscal_rule<-"current_block"; v1i<-inp; v1i$fiscal_rule<-"current_block"
  v1<-spf_calibrate(v1c,v1i,ctx$root)
  v2c<-v1c; v2c$natural_rate<-"cbo"; v2i<-v1i; v2i$natural_rate<-"cbo"
  v2<-spf_calibrate(v2c,v2i,ctx$root)
  s<-ctx$S$calibration$unforced; a<-v1$calibration$unforced; b<-v2$calibration$unforced
  years<-sort(unique(sol$year))
  getx<-function(v,y) {x<-sol$value[sol$variable==v & sol$year==y]; if(length(x)!=1L) stop("Missing Excel ",v," ",y); x}
  vars<-c("xgap","U","PI","PIE","RF","MPE10","TP","R10","RG","GDP","GDP$","NI","deficit","D","D_pct_GDP")
  val<-function(frame,v,y) {r<-frame[frame$year==y,]; switch(v,deficit=-r$BUD,D_pct_GDP=100*r$D/r[["GDP$"]],r[[v]])}
  excel<-function(v,y) switch(v,deficit=-getx("BUD",y),D_pct_GDP=100*getx("D",y)/getx("GDP$",y),getx(v,y))
  dollars<-c("GDP","GDP$","NI","deficit","D")
  fiscal<-c("RG","GDP","GDP$","NI","deficit","D","D_pct_GDP")
  rows<-list()
  for(v in vars) for(y in years) {
    sv<-val(s,v,y); ev<-excel(v,y); d<-sv-ev
    thr<-if(v %in% dollars) 25 else 0.1
    rule_part<-sv-val(a,v,y); nairu_part<-val(a,v,y)-val(b,v,y); rest<-val(b,v,y)-ev
    cause<-wc_excel_cause(v,y,d,thr,rule_part,nairu_part,rest,fiscal)
    rows[[length(rows)+1L]]<-data.frame(variable=v,fiscal_year=y,spring_reference_S=sv,excel_q1=ev,difference=d,
      unit=if(v %in% dollars) "billions of dollars (GDP: chained 2017 dollars)" else "percent; difference in percentage points",
      window=paste0("FY",y),threshold=thr,listed=abs(d)>thr,
      fiscal_rule_R4_O1_part=if(v %in% fiscal) rule_part else NA_real_,
      spf_natural_rate_part=if(v %in% fiscal) nairu_part else NA_real_,
      construction_and_anchor_part=if(v %in% fiscal) rest else NA_real_,
      cause_category=cause$category,cause=cause$text,stringsAsFactors=FALSE)
  }
  list(table=do.call(rbind,rows),variants=list(current_block=v1,current_block_cbo_nairu=v2))
}

wc_excel_cause <- function(v,y,d,thr,rule_part,nairu_part,rest,fiscal) {
  if(abs(d)<=thr) return(list(category="below threshold",text=""))
  boundary<-"FY2026 boundary: S averages the Q1 survey's quarterly path over 2025Q4-2026Q3 (chained from the 2025Q4 actual for real GDP and PCE); Excel weights the survey's CY2026 and the release's CY2025 annual values 0.75/0.25"
  rf_tail<-"funds rate after CY2029: S blends the Q1 survey's CY2029 funds rate into the neutral rate (rfstar plus the inflation anchor), reaching it in FY2033 (rules.rate_tail: converge_neutral); Excel's tail moves toward the survey's 10-year averages"
  r10_tail<-"10-year yield after CY2029: S holds the Q1 survey's CY2029 rate in every later year (rules.rate_tail: converge_neutral leaves the 10-year held); Excel's tail moves toward the survey's 10-year averages"
  source<-"survey values: S reads the Philadelphia Fed median files; Excel typed the release's rounded annual values"
  gap<-"derived output gap: Okun history anchor (FY2025 gap 0.080 against the typed 0.101), survey growth against potential from the decay-to-PROD10 productivity rule and zero labor-force increment, LTBO decay after CY2029; Excel's typed gap curve"
  pce<-"inflation: quarterly-level PCE conversion and derived PCE tail fit; FY2026 GDP prices from SPF's chained GDP price forecast (rules.pgdp_first_year spf_quarterly), with that year's PCE-PGDP gap carried forward by wedge_weights; Excel's typed PCE path"
  text<-switch(v,
    RF=if(y==2026) boundary else if(y>=2030) rf_tail else source,
    R10=if(y==2026) boundary else if(y>=2030) r10_tail else source,
    MPE10="MPE10 is the forward ten-year average of the funds-rate path, so it follows the post-2029 funds-rate rule and the FY2026 boundary",
    TP="TP = R10 - MPE10; follows the R10 and MPE10 rules",
    U=if(y==2026) boundary else if(y>=2030) "unemployment tail: linear to the NAIRU by FY2037 (fall config endpoint) against FY2036 in Excel, from a different CY2029 level" else source,
    xgap=if(y==2026) paste(boundary,gap,sep="; ") else gap,
    PI=if(y==2026) paste(boundary,pce,sep="; ") else pce,
    PIE="expected inflation follows the forced PI path and the derived inflation anchor (SPF PCE05YF05 2.1001 against the typed delta)",
    NULL)
  if(v %in% fiscal) {
    text<-sprintf("R4_O1 fiscal rule %+.3f; SPF natural rate %+.3f; construction rules (forced macro paths, decay-to-PROD10 productivity, zero labor-force increment, derived inflation anchor) and the Okun history anchor %+.3f",rule_part,nairu_part,rest)
  }
  if(is.null(text)) stop("No cause rule for ",v)
  list(category="rule",text=text)
}
