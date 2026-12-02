# Run ARIMA model for specific conductance and submit to VERA forecasting challenge
#Author: DWH (organized be ADD)
#Date: 29July2024

#Purpose: AR model of specific conductance at FCR 1.6 m on its three previous days and the
# log water residence time from the inflow_gefsClimAED inflow forecast (31 members)
#
# Ported to v2:
# - targets from the v2 Water targets through R/participant_adapter.R (v1_targets("insitu"):
#   SpCond_uScm_mean at fcre, z = 1.6 depth_m, which v2 has), only observations before the
#   reference date;
# - the forecast is for reference_date() (REFERENCE_DATE or today; v1 used Sys.Date() - 1);
#   the inflow_gefsClimAED forecast of that date is still read, read-only, from the v1 forecast
#   archive (bio230121-bucket01/vera4cast/forecasts/archive-parquet); when it is not there yet the
#   script exits without a forecast (v1 stopped with an error);
# - v2 only takes days after the reference date, so the day-0 rows are dropped;
# - submitted with submit_v2() instead of vera4castHelpers::forecast_output_validator()/submit().
# The model (covariates, initial-condition and process uncertainty) is unchanged.
#
# Run from the repository root: Rscript model_code/spcond_ar_abp/model_workflow.R

Sys.setenv(TZ = "UTC")  # as.Date() of the archive's times as on the v1 runner
source("R/participant_adapter.R")
suppressPackageStartupMessages({
  library(tidyverse)
  library(lubridate)
  library(zoo)
})

#Load data formatting functions
source("./R/spcond_ar_abp/ar_helper_scripts.R")

#### set function inputs
forecast_date <- reference_date()
site <- "fcre"
forecast_depths <- 'focal'

forecast_horizon <- 34
n_members <- 31
calibration_start_date <- ymd("2019-01-01")
model_id <- "spcond_AR_abp"

inflow_4cast_url <- 'bio230121-bucket01/vera4cast/forecasts/archive-parquet/project_id=vera4cast/duration=P1D'

var <- "SpCond_uScm_mean"
project_id <- "vera4cast"

##run function
forecast_output <- generate_spcond_forecast(forecast_date = forecast_date,
                                            forecast_horizon = forecast_horizon,
                                            n_members = n_members,
                                            model_id = model_id,
                                            targets = v1_targets("insitu"),
                                            inflow_4cast_url = inflow_4cast_url,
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
