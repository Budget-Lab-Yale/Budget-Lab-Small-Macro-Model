# Install a scenario-baseline package as the repository's default baseline.
#
# From the repository root:
#   Rscript --vanilla calibration/R/install_default_baseline.R <package_dir> <reference_solution> <baseline_id>
#
# <package_dir> is the package/ folder that calibration/R/pgpf_tables.R (or
# build_spf_baseline_package() with an output directory) writes, and
# <reference_solution> is the calibrated solution from the same build
# (calibration/q3_solution.csv under the pgpf_tables.R output directory).
# <baseline_id> names the baseline (for example spf_2026q4 for the 2026 Q4
# SPF calibration); lowercase letters, digits, and underscores.
#
# The script writes the default input files under data/, solves the baseline
# on them with no deltas or forcing, stops unless that solve reproduces the
# reference solution within the package gate P1 tolerances, and then writes
# data/blsmm_v1_8_baseline_solution.csv from the solve and the identifier to
# data/blsmm_v1_8_baseline_id.txt. The identifier has its own file because
# the other installed files are byte copies of the package files. The frozen
# February 2026 CBO baseline in data/baselines/cbo_2026_02/ is not touched.

source("calibration/R/spf_baseline_package.R")

# Package file -> default data file. Each pair has the same columns in the
# same order with the same meaning; default_baseline_columns lists them.
default_baseline_files <- c(
  baseline_exog = "blsmm_v1_8_forecast_exog.csv",
  baseline_resid = "blsmm_v1_8_forecast_resid.csv",
  hist_data = "blsmm_v1_8_historical.csv"
)

# Columns the model, the app, and the scenario runner read from each default
# file, in file order. The package writes exactly these columns: the exogenous
# columns are the calibration's inputs with user deltas folded in
# (package_provenance.csv gives the rule for each), the residuals are the
# package's backout, and the history is the calibration's history through the
# year before the first forecast year.
default_baseline_columns <- list(
  baseline_exog = c("year", "glqstar", "glfstar", "rgfr_star", "rgfop_star",
                    "rbudp_star", "UN", "pistar", "rfstar", "tp_0", "rbar10",
                    "gstar", "RG_base"),
  baseline_resid = c("year", "epsxgap", "epsu", "epspi", "epspie", "epsrf",
                     "epsmpe", "epstp", "epsrg"),
  hist_data = c("year", "rbudp_star", "UN", "rbar10", "gstar", "LFstar",
                "LQstar", "CEstar", "GDPstar", "GDP$star2", "xgap", "R10",
                "PIE", "PGDP", "GDP$star", "GDP$", "BUDP", "U", "PI", "RF",
                "MPE10", "TP", "RG", "NI", "D", "BUD", "debt_proxy_user",
                "debt_proxy_base", "GDP")
)

read_baseline_package <- function(package_dir) {
  out <- lapply(names(default_baseline_files), function(v) {
    path <- file.path(package_dir, paste0(v, ".csv"))
    if (!file.exists(path)) stop("Missing package file: ", path)
    x <- read.csv(path, check.names = FALSE)
    if (!identical(names(x), default_baseline_columns[[v]])) {
      stop("Package file ", path, " columns differ from the default ", v,
           " columns. Missing: ",
           paste(setdiff(default_baseline_columns[[v]], names(x)), collapse = ", "),
           "; extra: ", paste(setdiff(names(x), default_baseline_columns[[v]]), collapse = ", "),
           "; or the order differs")
    }
    x
  })
  names(out) <- names(default_baseline_files)
  provenance <- file.path(package_dir, "package_provenance.csv")
  if (!file.exists(provenance)) stop("Missing package file: ", provenance)
  out$provenance <- read.csv(provenance, check.names = FALSE)
  out
}

check_baseline_package <- function(package) {
  exog <- package$baseline_exog; resid <- package$baseline_resid
  hist <- package$hist_data
  if (!identical(exog$year, resid$year)) stop("Package exog and residual years differ")
  if (any(diff(exog$year) != 1)) stop("Package forecast years are not consecutive")
  if (anyDuplicated(hist$year) || any(diff(hist$year) != 1)) stop("Package history years are not consecutive")
  if (max(hist$year) != exog$year[1] - 1) {
    stop("Package history ends in ", max(hist$year), ", not the year before the first forecast year ", exog$year[1])
  }
  anchor <- hist[hist$year == max(hist$year), , drop = FALSE]
  if (any(!is.finite(unlist(anchor)))) stop("Package history anchor row ", anchor$year, " has missing values")
  for (v in c("baseline_exog", "baseline_resid")) {
    if (any(!is.finite(as.matrix(package[[v]])))) stop("Package ", v, " has missing values")
  }
  if (!setequal(package$provenance$column, names(exog))) stop("Package provenance does not cover every exogenous column")
  invisible(TRUE)
}

default_baseline_id_file <- "blsmm_v1_8_baseline_id.txt"

check_baseline_id <- function(baseline_id) {
  if (!is.character(baseline_id) || length(baseline_id) != 1L || is.na(baseline_id) ||
      !grepl("^[a-z0-9]+(_[a-z0-9]+)*$", baseline_id)) {
    stop("Baseline identifier must be one string of lowercase letters, digits, and single underscores, e.g. spf_2026q4")
  }
  invisible(TRUE)
}

install_default_baseline <- function(package_dir, reference_solution, baseline_id, data_dir = "data") {
  check_baseline_id(baseline_id)
  if (!file.exists(reference_solution)) stop("Missing reference solution: ", reference_solution)
  package <- read_baseline_package(package_dir)
  check_baseline_package(package)
  reference <- read.csv(reference_solution, check.names = FALSE)
  if (!identical(as.integer(reference$year), as.integer(package$baseline_exog$year))) {
    stop("Reference solution years differ from the package forecast years: ", reference_solution)
  }

  for (v in names(default_baseline_files)) {
    write.csv(package[[v]], file.path(data_dir, default_baseline_files[[v]]), row.names = FALSE)
  }
  write.csv(package$provenance, file.path(data_dir, "blsmm_v1_8_baseline_provenance.csv"),
            row.names = FALSE)

  installed <- read_baseline_v1_8(data_dir)
  for (v in names(default_baseline_files)) {
    if (!isTRUE(all.equal(installed[[v]], package[[v]], tolerance = 0))) {
      stop("Installed ", default_baseline_files[[v]], " does not reproduce the package file")
    }
  }

  solution <- run_scenario(c(list(id = "baseline"), installed))
  if (!all(solution$solver_converged)) stop("Default baseline solve failed to converge")
  gate <- spf_package_comparison(reference, solution)
  failed <- spf_package_gate_failures(gate)
  if (length(failed)) stop("Default baseline does not reproduce ", reference_solution, ": ",
                           paste(failed, collapse = ", "))
  write.csv(solution, file.path(data_dir, "blsmm_v1_8_baseline_solution.csv"), row.names = FALSE)
  writeLines(baseline_id, file.path(data_dir, default_baseline_id_file))
  gate
}

if (sys.nframe() == 0L) {
  args <- commandArgs(TRUE)
  if (length(args) != 3L) {
    stop("Usage: Rscript --vanilla calibration/R/install_default_baseline.R <package_dir> <reference_solution> <baseline_id>")
  }
  print(install_default_baseline(args[1], args[2], args[3]))
}
