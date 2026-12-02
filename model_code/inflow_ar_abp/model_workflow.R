# Run inflow model and submit to VERA forecasting challenge
#Author: ABP from DWH (organized be ADD)
#Date: 29July2024

#Purpose: AR model of Tunnel Branch inflow (Flow_cms_mean at tubr) on its three previous days
# and the previous day's precipitation, driven by the NOAA GEFS precipitation ensemble
#
# Ported to v2:
# - targets from the v2 targets through R/participant_adapter.R (v1_targets("inflow") and
#   v1_targets("met")), only observations before the reference date;
# - the forecast is for reference_date() (REFERENCE_DATE or today; v1 used Sys.Date() - 1);
# - NOAA GEFS precipitation from dynamical.org (weather_future(), daily) instead of the FLARE
#   gefs-v12 stage2 bucket: the run of the day before the reference date for the days after it
#   (v1: the run of the reference date), and the run of 4 days before for the days up to the
#   reference date (v1: 3 days before). The values are daily, so the daily precipitation is the
#   daily mean flux * 86400 (v1 summed 24 hourly values each converted to mm/day, 24x the total);
# - v2 only takes days after the reference date, so the day-0 rows are dropped;
# - submitted with submit_v2() instead of vera4castHelpers::forecast_output_validator()/submit().
# The model (covariates, parameter, initial-condition and process uncertainty) is unchanged.
#
# Run from the repository root: Rscript model_code/inflow_ar_abp/model_workflow.R

source("R/participant_adapter.R")
suppressPackageStartupMessages({
  library(tidyverse)
  library(lubridate)
})

#Load data formatting functions
source("./R/inflow_ar_abp/inflow_ar_helper_script.R")

#### set function inputs
forecast_date <- reference_date()  # the reference date for this forecast
forecast_horizon <- 34     # integer: number of days ahead (e.g. 34)
n_members <- 31            # integer: number of ensemble members (e.g. 31)
model_id <- "inflow_ar_abp"            # string: model identifier for vera output
calibration_start_date <- as.Date("2015-07-07")
project_id <- "vera4cast"
var <- "Flow_cms_mean"
site <- "tubr"
met_site <- "fcre"

gefs_future <- weather_future(met_site, reference = forecast_date, horizon = forecast_horizon)
if (is.null(gefs_future)) {
  message("The NOAA GEFS forecast for ", forecast_date, " is not ready yet; no forecast made.")
  quit(save = "no", status = 0)
}
gefs_recent <- weather_future(met_site, reference = forecast_date - lubridate::days(3), horizon = 3)
if (is.null(gefs_recent)) stop("No NOAA GEFS run for ", forecast_date - lubridate::days(4), ".")

##run function
forecast_output <- generate_inflow_forecast(forecast_date = forecast_date,
                                            forecast_horizon = forecast_horizon,
                                            n_members = n_members,
                                            model_id = model_id,
                                            inflow_targets = v1_targets("inflow"),
                                            met_targets = v1_targets("met"),
                                            gefs_future = gefs_future,
                                            gefs_recent = gefs_recent,
                                            var = var,
                                            site = site,
                                            project_id = project_id,
                                            calibration_start_date = calibration_start_date)

forecast_output |>
  dplyr::filter(as.Date(.data$datetime) > forecast_date) |>
  submit_v2()
