#calculating flow for BVR using the Thornthwaite-mather water balance model
#modified to daily timestep - added in recharge to help with baseflow underestimation 11Jun2020
#Updated 4Sep2020 - change from GSOD temp/precip data to NLDAS for consistency
#Updated 23Sep21 - change to obs met data because forecasts look weird when going from glm to FLARE
#
# Ported to v2 (VERA Forecasting Challenge v2; run from the repository root):
#   Rscript model_code/inflow_tmwb/tmwb_inflow.R      (REFERENCE_DATE=YYYY-MM-DD, DRY_RUN=true)
# - One forecast per run, for reference_date() (REFERENCE_DATE or today UTC); the v1 loop that
#   backfilled every date since the last forecast in the archive is gone.
# - Weather: the NOAA GEFS 35-day forecast from dynamical.org (31 members, the run of the day
#   before the reference date, daily values) instead of the FLARE gefs-v12 stage2 bucket. If that
#   run is not complete yet the script exits quietly (v1 failed with "Path does not exist").
#   Daily max/min temperature are GEFS's own maximum/minimum 2 m temperature (see
#   create_inflow_forecast.R for how the hourly v1 logic became daily).
# - The historical water-balance run (stage3 weather, USGS gage via dataRetrieval) that wrote
#   model_output/inflow_tmwb/Flow_calcs_met.csv is gone: the forecast never used that file (it
#   starts every member from the same initial conditions, AW = 100, S = 0). In v1 it failed when
#   the stage3 weather had a missing value ("Error in if (Energy[i] > 0)"), which with the stage2
#   run not being ready was why about half the v1 runs failed.
# - Submission: submit_v2() (v2 parquet, checked, uploaded unless DRY_RUN=true) instead of
#   vera4castHelpers. No install.packages()/pacman; sf, raster, soilDB, elevatr, GSODR, foreign,
#   rMR (functions are in rMR_functions.R) and dataRetrieval are no longer needed (their code was
#   commented out or is gone with the historical run).
# - The nutrient and carbon variables need EDI_ACCESS_KEY (BVR inflow chemistry on EDI); see
#   inflow_prep.R. The science (water balance, temperature regression, DO saturation, nutrient
#   sampling) is unchanged.

source("R/participant_adapter.R")
suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
  library(lubridate)
})

source('./model_code/inflow_tmwb/EcoHydrology_functions.R')

## MAKE INFLOW FORECAST
message('Generating Inflow Forecast...')
source('./model_code/inflow_tmwb/create_inflow_forecast.R')
source('./model_code/inflow_tmwb/inflow_prep.R')

site = 'bvre'
model_name = 'tmwb_inflow'
forecast_date <- reference_date()
print(forecast_date)

## NOAA GEFS forecast (dynamical.org): the run of the day before the reference date, daily values
## for the reference date and the 34 days after it (the first day only starts the water balance).
sites <- dplyr::filter(vera_sites(), .data$site_id == site)
noaa_met <- tryCatch(
  challengetools::weather_forecast(sites, forecast_date - 1, horizon = 35,
                                   variables = c("temperature_2m", "maximum_temperature_2m",
                                                 "minimum_temperature_2m", "precipitation_surface"),
                                   max_back = 0),
  challengetools_not_ready = function(e) NULL)
if (is.null(noaa_met)) {
  message("The GEFS run of ", forecast_date - 1, " is not complete yet; no forecast today.")
  quit(save = "no", status = 0)
}

## make initial flow and temperature inflow forecast
inflow_forecast <- create_inflow_forecast(noaa_met = noaa_met,
                           site_id = site,
                           model_name = model_name,
                           forecast_date = forecast_date,
                           forecast_start_day = forecast_date - lubridate::days(1)) # day forecasts start

## add all other water quality variable inflow forecasts
inflow_build <- inflow_prep(inflow_forecast)

## format the output to match VERA submission
forecast_submit <- inflow_build |>
  #select(-c(Rain, SALT)) |>
  select(datetime = time,
         parameter = ensemble,
         Flow_cms_mean = FLOW,
         Temp_C_mean = TEMP,
         DO_mgL_mean = OXY_oxy,
         NH4_ugL_sample = NIT_amm, #using this instead of NH4_ugL
         NO3NO2_ugL_sample = NIT_nit, #using this instead of NO2NO3_ugL
         TP_ugL_sample = TP_ugL,
         SRP_ugL_sample = SRP_ugL,
         DOC_mgL_sample = DOC_mgL,
         DIC_mgL_sample = DIC_mgL,
         DRSI_mgL_sample = SIL_rsi,
         CH4_umolL_sample = CAR_ch4,
         Bluegreens_ugL_sample = PHY_cyano,
         GreenAlgaeCM_ugL_sample = PHY_green) |>
  pivot_longer(!c(datetime, parameter), names_to = "variable", values_to = "prediction") |>
  mutate(reference_datetime = forecast_date,
         model_id = model_name,
         site_id = site,
         family = 'ensemble',
         depth_m = NA,
         duration = 'P1D',
         project_id = 'vera4cast') |>
  select(datetime, reference_datetime, model_id, site_id, parameter, family, prediction, variable, depth_m, duration, project_id) |>
  # Ported to v2: only days after the reference date (create_inflow_forecast() adds a placeholder
  # row for the day before it, which v1 submitted with the constant variables filled in).
  filter(as.Date(datetime) > forecast_date)

## validate and submit forecast (v2 parquet; DRY_RUN=true only checks)
print('Validating and submitting...')
submit_v2(forecast_submit)
