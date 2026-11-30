# Figure scripts stop before plotting when they combine scenarios run on
# different baselines. From the repository root:
#   Rscript --vanilla -e 'source("tests/test_figure_baselines.R")'
library(testthat)
source("scenarios/lib/figure_baselines.R")

result <- function(id) readRDS(file.path("scenarios/results", paste0(id, ".rds")))
ai_ids <- c("baseline", "ai_s1_productivity", "ai_s2_prod_lf", "ai_s3a_prod_lf_ui", "ai_s3b_prod_lf_ssmc")

test_that("the AI article set mixes baselines and stops with the published-figure message", {
  expect_error(
    check_figure_baselines(setNames(lapply(ai_ids, result), ai_ids), ai_ids, "AI article", published_ai_article),
    "AI article figures combine scenarios that were not run on the same baseline")
  expect_error(
    check_figure_baselines(setNames(lapply(ai_ids, result), ai_ids), ai_ids, "AI article", published_ai_article),
    "built on the February 2026 CBO baseline.*tag v1\\.8\\.0")
})

test_that("scenarios that share a baseline pass", {
  default_ids <- c("baseline", "ai_s2_prod_lf", "alt_persistent_inflation", "alt_military_conflict")
  expect_identical(check_figure_baselines(setNames(lapply(default_ids, result), default_ids), default_ids, "test", ""), "default")
  feb_ids <- c("ai_s1_productivity", "ai_s3a_prod_lf_ui", "ai_s3b_prod_lf_ssmc")
  expect_identical(check_figure_baselines(setNames(lapply(feb_ids, result), feb_ids), feb_ids, "test", ""), "cbo_2026_02")
})

test_that("results covering different years stop even when the declarations agree", {
  shifted <- result("ai_s2_prod_lf"); shifted$year <- shifted$year - 1L
  expect_error(check_figure_baselines(list(baseline = result("baseline"), ai_s2_prod_lf = shifted),
                                      c("baseline", "ai_s2_prod_lf"), "test", ""),
               "not run on the same baseline")
})

test_that("the AI and alternate-scenarios figure scripts stop before writing any figure", {
  library(ggplot2)
  for (script in c("figures_ai_article.R", "figures_alt_article.R")) {
    out_dir <- file.path("scenarios/figures", sub("^figures_(.*)\\.R$", "\\1", script))
    existed <- dir.exists(out_dir)
    before <- if (existed) list.files(out_dir) else character()
    expect_error(source(file.path("scenarios/lib", script), local = new.env()),
                 "were not run on the same baseline", info = script)
    after <- if (dir.exists(out_dir)) list.files(out_dir) else character()
    expect_identical(after, before, info = script)
    expect_identical(dir.exists(out_dir), existed, info = script)
  }
})
