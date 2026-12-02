# Run random forest model for spcond and submit to VERA forecasting challenge
#Author: ABP
#Date: 02 April 2026

#Purpose: random forest of specific conductance at FCR 1.6 m on inflow (Flow_cms_mean) and water
# temperature at 1.6 m, driven by the inflow_gefsClimAED flow forecast and the FLARE
# glm_aed_flare_v3 temperature forecast (ensemble means), normal distribution with the RF's
# hold-out residual SD
#
# Ported to v2:
# - targets from the v2 targets through R/participant_adapter.R (v1_targets("insitu"):
#   SpCond_uScm_mean and Temp_C_mean at fcre z = 1.6 depth_m; v1_targets("inflow"): Flow_cms_mean
#   at tubr), only observations before the reference date;
# - the forecast is for reference_date() (REFERENCE_DATE or today; v1 used Sys.Date() - 1);
#   the covariate forecasts of that date are still read, read-only, from the v1 forecast archive
#   (bio230121-bucket01/vera4cast/forecasts/archive-parquet, inflow_gefsClimAED) and the FLARE
#   forecasts (bio230121-bucket01/flare/forecasts/parquet, glm_aed_flare_v3); when either is not
#   there the script exits without a forecast (v1 stopped with an error);
# - submitted with submit_v2() instead of vera4castHelpers::forecast_output_validator()/submit().
# The model is unchanged.
#
# Run from the repository root: Rscript model_code/spcond_rf_abp/model_workflow.R

Sys.setenv(TZ = "UTC")  # as.Date() of the archive's times as on the v1 runner
source("R/participant_adapter.R")
suppressPackageStartupMessages({
  library(tidyverse)
  library(lubridate)
  library(zoo)
  library(randomForest)
})

#Load data formatting functions
source("./R/spcond_rf_abp/RF_model_helper.R")

#### set function inputs
forecast_date <- reference_date()
site <- "fcre"
forecast_depths <- 'focal'

forecast_horizon <- 34
calibration_start_date <- ymd("2019-01-01")
model_id <- "spcond_RF_abp"

wtr_4cast_url <- "bio230121-bucket01/vt_backup/forecasts/parquet/"  # unused (as in v1)

inflow_4cast_url <- 'bio230121-bucket01/vera4cast/forecasts/archive-parquet/project_id=vera4cast/duration=P1D'

var <- "SpCond_uScm_mean"
project_id <- "vera4cast"

##run function
forecast_output <- generate_spcond_rf_forecast(forecast_date = forecast_date,
                                               forecast_horizon = forecast_horizon,
                                               model_id = model_id,
                                               targets = v1_targets("insitu"),
                                               targets_inflow = v1_targets("inflow"),
                                               inflow_4cast_url = inflow_4cast_url,
                                               wtr_4cast_url = wtr_4cast_url,
                                               var = var,
                                               site = site,
                                               forecast_depths = forecast_depths,
                                               project_id = project_id,
                                               calibration_start_date = calibration_start_date)

if (is.null(forecast_output)) {
  message("No forecast made for ", forecast_date, ".")
  quit(save = "no", status = 0)
}

forecast_output |>
  dplyr::filter(as.Date(.data$datetime) > forecast_date) |>
  submit_v2()
