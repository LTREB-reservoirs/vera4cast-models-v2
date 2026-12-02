# Run DCM depth model and submit to VERA forecasting challenge
# Author: MP
# Date: February 2025

# Purpose: forecast Deep Chlorophyll Maximum (DCM) depth using
# thermocline depth, Schmidt stability, and Secchi depth (photic zone proxy) as covariates

# Ported to v2: one forecast for the reference date; by default yesterday (UTC), as the v1 script
# intended (its v1 workflow was never scheduled), set REFERENCE_DATE to forecast another day.
# Targets come from v1_targets("insitu"), weather from dynamical.org (see the notes at the top of
# R/fDCMdepth_mp/helper_functions.R, which also explain a fix to the final model fit) and the
# forecast is submitted with submit_v2() instead of vera4castHelpers (which was commented out).
# ChlorophyllMaximum_depth_sample has no position in v2 either (fcre). The diagnostic plots that
# followed and mp_reforecast.R (which scored reforecasts with files not in this repository) are
# removed. Run from the repository root.

source("R/participant_adapter.R")

library(tidyverse)
library(lubridate)
library(zoo)

curr_reference_datetime <- if (nzchar(Sys.getenv("REFERENCE_DATE"))) reference_date() else reference_date() - 1

# Load helper functions
source("./R/fDCMdepth_mp/helper_functions.R")

#### set function inputs
forecast_date <- curr_reference_datetime
sites <- c("fcre") #maybe can change to just one or the other
forecast_depths <- 'focal'

forecast_horizon <- 34
n_members <- 31
calibration_start_date <- ymd("2022-11-11")
model_id <- "fDCMdepth_mp"
targets <- v1_targets("insitu")

var <- "ChlorophyllMaximum_depth_sample"
project_id <- "vera4cast"

all_output <- list()

for (i in sites){

  site <- i
  print(site)

  ## run function
  all_output[[site]] <- generate_DCMdepth_forecast(forecast_date = forecast_date,
                                                   forecast_horizon = forecast_horizon,
                                                   n_members = n_members,
                                                   output_folder = NULL,
                                                   model_id = model_id,
                                                   targets = targets,
                                                   var = var,
                                                   site = site,
                                                   forecast_depths = forecast_depths,
                                                   project_id = project_id,
                                                   calibration_start_date = calibration_start_date)

} # end loop

## convert to v2, check and submit (DRY_RUN=true only checks); days the model skipped (no FLARE
## covariates that far ahead) are NA and are dropped
submit_v2(dplyr::bind_rows(all_output))
