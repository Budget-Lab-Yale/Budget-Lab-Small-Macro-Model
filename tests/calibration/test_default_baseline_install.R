library(testthat)
source("calibration/R/install_default_baseline.R")

# The default baseline under data/ is the 2026 Q4 SPF scenario-baseline
# package, installed by calibration/R/install_default_baseline.R.
# calibration/golden/spf_2026q4_solution.csv is the calibrated solution
# (calibration/q3_solution.csv) of the build that produced the package
# delivered to PGPF, built with calibration/R/pgpf_tables.R and config/spf_2026q4.yaml
# at commit 2618918.
config_path<-"calibration/config/spf_2026q4.yaml"
result<-run_spf_calibration(config_path)
package_dir<-tempfile(); dir.create(package_dir)
package<-build_spf_baseline_package(result,package_dir)

test_that("installed default data files equal the Q4 calibration package files", {
  # Construction identity: the install copies the package files.
  pairs<-c(baseline_exog="blsmm_v1_8_forecast_exog.csv",
    baseline_resid="blsmm_v1_8_forecast_resid.csv",
    hist_data="blsmm_v1_8_historical.csv",
    package_provenance="blsmm_v1_8_baseline_provenance.csv")
  for(v in names(pairs)) {
    built<-file.path(package_dir,paste0(v,".csv")); installed<-file.path("data",pairs[[v]])
    expect_identical(readLines(installed),readLines(built),label=pairs[[v]])
    expect_identical(read.csv(installed,check.names=FALSE),read.csv(built,check.names=FALSE),label=pairs[[v]])
  }
  installed<-read_baseline_v1_8("data")
  expect_identical(installed$baseline_exog$year,2027:2036)
  expect_identical(max(installed$hist_data$year),2026L)
  anchor<-installed$hist_data[installed$hist_data$year==2026L,]
  expect_identical(anchor$debt_proxy_user,anchor$debt_proxy_base)
})

test_that("a zero-delta solve on the installed files reproduces the reference Q4 solution", {
  # Construction identity: the package folds the calibration's user deltas
  # into the exogenous paths so that a zero-delta solve reproduces the
  # calibrated solution (gate P1 tolerances). The reference is that
  # build's solution, so drift in the calibration, the folding, or the
  # installed files fails here.
  reference<-read.csv("calibration/golden/spf_2026q4_solution.csv",check.names=FALSE)
  solution<-run_baseline_v1_8(verbose=FALSE)
  expect_true(all(solution$solver_converged))
  gate<-spf_package_comparison(reference,solution)
  for(i in seq_len(nrow(gate))) {
    error<-if(gate$comparison[i]=="absolute") gate$max_abs_difference[i] else gate$max_relative_difference[i]
    expect_lt(error,gate$tolerance[i],label=gate$variable[i])
  }
  # The in-memory calibration of this run matches the reference solution.
  current<-spf_package_comparison(reference,result$calibration$unforced)
  expect_true(all(ifelse(current$comparison=="absolute",current$max_abs_difference,
    current$max_relative_difference)<current$tolerance))
  stored<-read.csv("data/blsmm_v1_8_baseline_solution.csv",check.names=FALSE)
  expect_identical(names(stored),names(solution))
  numeric<-names(solution)[vapply(solution,is.numeric,logical(1))]
  for(v in numeric) expect_lt(max(abs(stored[[v]]-solution[[v]])),1e-9,label=v)
})

test_that("the frozen February 2026 CBO baseline files are unchanged", {
  # The SPF calibration reads these files; their hashes are the files at
  # commit 2618918 (data/ and scenarios/results/baseline.csv).
  frozen<-c(
    blsmm_v1_8_forecast_exog.csv="28c6ea4c2ade4392cbe97c53cdb26f7cf8c3b403d35c446212b1978e185da5bd",
    blsmm_v1_8_forecast_resid.csv="fa6688d922eaed21cf726aeecbca2b3694cae9e0f41627363f0e09529802dadd",
    blsmm_v1_8_historical.csv="631da0ac4e94fbbc32b2cec445e5bdce0d63e7fbf4048946135de42f7ced928e",
    blsmm_v1_8_baseline_solution.csv="bb115528bc49e042961112061b932b68d3177d43378cb75bbb171ebc4ee4993a",
    scenario_results_baseline.csv="dab8540c2627cd9c8d94dd0c1df954129d592a84e37629efc0b69b37d0f8d31b")
  for(f in names(frozen))
    expect_identical(digest::digest(file=file.path("data/baselines/cbo_2026_02",f),algo="sha256"),
      frozen[[f]],label=f)
})

test_that("the installer stops on a package column that differs from the default schema", {
  bad<-tempfile(); dir.create(bad)
  for(f in list.files(package_dir)) file.copy(file.path(package_dir,f),file.path(bad,f))
  exog<-read.csv(file.path(bad,"baseline_exog.csv"),check.names=FALSE)
  names(exog)[names(exog)=="UN"]<-"UN_path"
  write.csv(exog,file.path(bad,"baseline_exog.csv"),row.names=FALSE)
  expect_error(read_baseline_package(bad),"Missing: UN; extra: UN_path",fixed=TRUE)
  expect_error(read_baseline_package(tempfile()),"Missing package file",fixed=TRUE)
})

test_that("the installer writes the baseline identifier beside byte copies of the data files", {
  # Construction identity: installing the fresh build into an empty directory
  # writes the same files that data/ holds, plus the identifier file.
  dd<-tempfile(); dir.create(dd); on.exit(unlink(dd,recursive=TRUE),add=TRUE)
  install_default_baseline(package_dir,"calibration/golden/spf_2026q4_solution.csv","spf_2026q4",data_dir=dd)
  expect_identical(readLines(file.path(dd,"blsmm_v1_8_baseline_id.txt")),"spf_2026q4")
  expect_identical(readLines("data/blsmm_v1_8_baseline_id.txt"),"spf_2026q4")
  for(f in c(unname(default_baseline_files),"blsmm_v1_8_baseline_provenance.csv"))
    expect_identical(readLines(file.path(dd,f)),readLines(file.path("data",f)),label=f)
  for(bad_id in list("SPF Q4","spf__q4",NA_character_,c("a","b"),NULL))
    expect_error(check_baseline_id(bad_id),"Baseline identifier must be")
})
