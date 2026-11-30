# Consumers of scenario files that run on the default baseline (the Shiny
# app's preset loader and js/export-data.R) stop on a file that declares
# another baseline. From the repository root:
#   Rscript --vanilla -e 'source("tests/test_consumer_baselines.R")'
library(testthat)
source("app/R/blsmm_helpers.R")

default_id <- read_default_baseline_id()
feb_file <- "scenarios/inputs/ai_s1_productivity.R"
preset_files <- c("scenarios/inputs/ai_s2_prod_lf.R",
                  "scenarios/inputs/alt_persistent_inflation.R",
                  "scenarios/inputs/alt_military_conflict.R")

test_that("the default baseline identifier is read from data/", {
  expect_identical(default_id, "spf_2026q4")
  expect_error(read_default_baseline_id(tempfile()), "Missing baseline identifier file")
})

test_that("the app's preset loader stops on a file that declares another baseline", {
  expect_error(load_scenario_file(feb_file, default_id),
               sprintf("Scenario file '%s' declares baseline 'cbo_2026_02', but it is being loaded for baseline 'spf_2026q4'",
                       feb_file), fixed = TRUE)
  for (f in preset_files) expect_identical(load_scenario_file(f, default_id)$baseline, NULL, info = f)
  # A file declared for the baseline it is loaded for passes.
  expect_identical(load_scenario_file(feb_file, "cbo_2026_02")$baseline, "cbo_2026_02")
  expect_error(load_scenario_file(feb_file), "baseline_id")
})

test_that("js/export-data.R stops on a preset that declares another baseline", {
  root <- tempfile("export-"); dir.create(root)
  on.exit(unlink(root, recursive = TRUE), add = TRUE)
  for (d in c("data", "app", "scenarios", "calibration")) dir.create(file.path(root, d))
  stopifnot(file.copy("js", root, recursive = TRUE), file.copy("model", root, recursive = TRUE),
            file.copy("app/R", file.path(root, "app"), recursive = TRUE),
            file.copy("scenarios/inputs", file.path(root, "scenarios"), recursive = TRUE),
            file.copy("calibration/inputs", file.path(root, "calibration"), recursive = TRUE),
            file.copy(list.files("data", full.names = TRUE, pattern = "\\.(csv|txt)$"), file.path(root, "data")))
  script <- readLines(file.path(root, "js/export-data.R"))
  line <- grep('"scenarios/inputs/alt_military_conflict.R"', script, fixed = TRUE)
  expect_length(line, 1L)
  script[line] <- paste0(script[line], ",\n  \"", feb_file, "\"")
  writeLines(script, file.path(root, "js/export-data.R"))
  rscript <- file.path(R.home("bin"), "Rscript")
  old <- setwd(root)
  out <- suppressWarnings(system2(rscript, c("--vanilla", "js/export-data.R"), stdout = TRUE, stderr = TRUE))
  setwd(old)
  expect_false(is.null(attr(out, "status")))
  expect_match(paste(out, collapse = "\n"),
               sprintf("Scenario file '%s' declares baseline 'cbo_2026_02'", feb_file), fixed = TRUE)
})
