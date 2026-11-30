# ==============================================================================
# The Budget Lab's Small Macro Model (BLSMM) - Interactive Shiny Application
# ==============================================================================

# Pin dev port so docs/embed_preview.html has a stable URL across sessions.
# Change this (and the URL in embed_preview.html) if 8100 conflicts.
options(shiny.port = 8100)

# Load required libraries
library(shiny)
library(bslib)
library(plotly)
library(DT)
library(dplyr)
library(openxlsx)
library(shinyjs)

# Source model modules
source('model/v1_8/parameters.R')
source('model/v1_8/user_deltas.R')
source('model/v1_8/presim_block.R')
source('model/v1_8/neutral_rate.R')
source('model/v1_8/debt_proxy.R')
source('model/v1_8/equations.R')
source('model/v1_8/solver.R')
source('model/v1_8/forcing.R')
source('model/v1_8/simulation.R')

# Load data files (global for app)
baseline_exog_v1_8 <<- read.csv('data/blsmm_v1_8_forecast_exog.csv', check.names = FALSE)
baseline_resid_v1_8 <<- read.csv('data/blsmm_v1_8_forecast_resid.csv', check.names = FALSE)
hist_data_v1_8 <<- read.csv('data/blsmm_v1_8_historical.csv', check.names = FALSE)

# Fiscal years come from the default baseline: the first forecast year is the
# first exogenous row and the history year is the year before it.
FIRST_FORECAST_YEAR <<- baseline_exog_v1_8$year[1]
if (!any(hist_data_v1_8$year == FIRST_FORECAST_YEAR - 1)) {
  stop("data/blsmm_v1_8_historical.csv has no row for ", FIRST_FORECAST_YEAR - 1,
       ", the year before the first forecast year")
}

# Source modular app components
source('app/R/blsmm_theme.R')
source('app/R/blsmm_helpers.R')
if (nrow(baseline_exog_v1_8) != N_PERIODS) {
  stop("data/blsmm_v1_8_forecast_exog.csv has ", nrow(baseline_exog_v1_8),
       " forecast years; the app's input strips are built for N_PERIODS = ", N_PERIODS)
}
source('app/R/blsmm_ui.R')
source('app/R/blsmm_server.R')

# Run application
shinyApp(ui = ui, server = server)
