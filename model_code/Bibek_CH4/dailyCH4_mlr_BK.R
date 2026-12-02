# Daily CH4 flux forecast at FCR (model_id beebake_CH4flux_ID; Bibek Kandel): a linear regression
# of CH4flux_umolm2s_mean on daily mean air temperature and wind speed, driven by the NOAA GEFS
# ensemble, with residual-SD noise added to each member (R/Bibek_CH4/example_CH4_model_unc.R).
#
# Ported to v2: targets come from the v2 targets through R/participant_adapter.R
# (v1_targets("insitu") and v1_targets("met"), only observations before the reference date); the
# forecast is made for reference_date() (REFERENCE_DATE or today) instead of Sys.Date(). Future
# weather comes from weather_future() (NOAA GEFS on dynamical.org, 31 members, daily) instead of
# vera4castHelpers::noaa_stage3(): v1 asked stage 3 (past weather) for future dates, which could
# only return the first hours of the forecast day, so the GEFS forecast is what the code meant.
# The weather is daily, so the wind speed is computed from the daily mean eastward and northward
# wind (v1 averaged hourly wind speeds; the daily value is somewhat lower when the wind turns).
# The v1 "sd" rows (parameter NA in an ensemble file) are not ensemble members and are dropped.
# Submission uses submit_v2() instead of vera4castHelpers::forecast_output_validator()/submit().
# CH4flux_umolm2s_mean has no position in v1 or v2. The method is unchanged.
#
# Run from the repository root: Rscript model_code/Bibek_CH4/dailyCH4_mlr_BK.R

source("R/participant_adapter.R")
suppressPackageStartupMessages(library(tidyverse))

# SETUP
forecast_date <- reference_date()
horizon <- 30

# LOAD CH4 TARGETS (before the reference date only)
targets <- v1_targets("insitu") |>
  filter(site_id  == 'fcre',
         variable == 'CH4flux_umolm2s_mean',
         duration == 'P1D',
         datetime < lubridate::as_datetime(forecast_date))

# LOAD HISTORICAL MET TARGETS FOR MODEL FITTING
targets_met <- v1_targets("met") |>
  filter(site_id == 'fcre',
         datetime < lubridate::as_datetime(forecast_date))

# Combine CH4 and met targets for model fitting
targets_combined <- bind_rows(targets, targets_met)

# FUTURE WEATHER (daily, 31 GEFS members; NULL when the run is not complete yet)
weather <- weather_future('fcre', reference = forecast_date, horizon = horizon)
if (is.null(weather)) {
  message("The GEFS run for ", forecast_date, " is not complete yet; no forecast made.")
  quit(save = "no", status = 0)
}

future_weather <- weather |>
  filter(variable %in% c("air_temperature",
                         "eastward_wind",
                         "northward_wind")) |>
  mutate(date = as.Date(datetime)) |>
  select(date, site_id, parameter, variable, prediction) |>
  pivot_wider(names_from = variable,
              values_from = prediction) |>
  mutate(
    air_temperature = air_temperature - 273.15,
    wind_speed = sqrt(eastward_wind^2 + northward_wind^2)
  ) |>
  group_by(date, site_id, parameter) |>
  summarise(
    AirTemp_C_mean = mean(air_temperature, na.rm = TRUE),
    WindSpeed_ms_mean = mean(wind_speed, na.rm = TRUE),
    .groups = "drop"
  ) |>
  rename(datetime = date) |>
  mutate(datetime = lubridate::as_datetime(datetime))

# SOURCE MODEL FUNCTION
source("R/Bibek_CH4/example_CH4_model_unc.R")

# RUN MODEL
forecast_df <- example_CH4_model(forecast_date = forecast_date,
                                 model_id = 'beebake_CH4flux_ID',
                                 horizon = horizon,
                                 forecast_variable = 'CH4flux_umolm2s_mean',
                                 site = 'fcre',
                                 project_id = 'vera4cast')

forecast_df |>
  filter(!is.na(parameter)) |>
  submit_v2()
