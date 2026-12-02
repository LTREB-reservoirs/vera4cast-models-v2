# Inflow (tubr) forecast for FLARE-AED (model_id inflow_gefsClimAED): nutrients, CH4, CO2 and DIC
# from a day-of-year climatology (31 normal draws a day); Flow_cms_mean from a linear model on the
# day's and the 5-day precipitation, and Temp_C_mean from a linear model on the 5-day mean air
# temperature, both driven by the 31 members of the NOAA GEFS forecast. Other models use this
# forecast as a covariate.
#
# Ported to v2: targets come from the v2 targets through R/participant_adapter.R
# (v1_targets("inflow") and v1_targets("met"), only observations before the reference date; tubr has
# no positions); the forecast is made for reference_date() (REFERENCE_DATE or today) instead of
# Sys.Date(). Backfilling a missed day is `REFERENCE_DATE=YYYY-MM-DD Rscript ...`, so the v1 retro
# scripts (inflow_aed_retro.R, inflow_aed_retro_function.R, which reran missing dates found in the
# v1 archive) are removed. Weather: NOAA GEFS from dynamical.org, daily, instead of FLARE's
# gefs-v12 stage2/stage3 buckets (hourly): the past 10 days from the GEFS analysis
# (weather_past()), then the 31 members of the run of the day before the reference date, from the
# reference date on (as weather_future(), but keeping the reference date itself, which the 5-day
# windows need). The analysis has one member, so the past days are the same for every member.
# Fixed in the port: v1 summed the hourly precipitation_flux values (kg m-2 s-1) of a day, about
# 1/3600 of mm per day, while the flow model is fitted on Rain_mm_sum (mm per day), so its flow
# forecast was almost constant; the forecast precipitation is now the daily mean x 86400 (mm per
# day). Also fixed: the gap days added by right_join() were interpolated out of date order (they
# took the last value); and the nutrient members are numbered 0-30 like the others.
# The plots are removed, the variable range Flow_cms_mean:DIC_mgL_sample (which relied on the
# column order of the v1 file) is written as "every variable", and the day-0 rows are dropped
# (v2 only takes days after the reference date). Submission uses submit_v2() instead of
# vera4castHelpers::submit(). The method is unchanged.
#
# Run from the repository root: Rscript model_code/inflow_aed/inflow_aed.R

source("R/participant_adapter.R")
suppressPackageStartupMessages(library(tidyverse))

horizon <- 34
reference_datetime <- reference_date()
noaa_date <- reference_datetime - lubridate::days(1)
ensemble_members <- 31

inflow_targets <- v1_targets("inflow") |>
  filter(datetime < lubridate::as_datetime(reference_datetime)) |>
  mutate(datetime = lubridate::as_date(datetime)) |>
  arrange(datetime, variable)

inflow_hist_dates <- tibble(datetime = seq(min(inflow_targets$datetime), max(inflow_targets$datetime), by = "1 day"))

filled_targets_long <- inflow_targets |>
  filter(!variable %in% c("DN_mgL_sample", "DC_mgL_sample")) |>
  select(datetime, variable, observation) |>
  pivot_wider(names_from = variable, values_from = observation) |>
  right_join(inflow_hist_dates, by = "datetime") |>
  # right_join() appends the days with no observation at the end of the table: put them back in
  # date order, or na_interpolation() (which works along the rows) fills them with the last value.
  arrange(datetime) |>
  mutate(across(-datetime, imputeTS::na_interpolation)) |>
  tidyr::fill(-datetime, .direction = "up") |>
  tidyr::fill(-datetime, .direction = "down") |>
  pivot_longer(-datetime, names_to = "variable", values_to = "observation")

forecast_datetimes <- seq(reference_datetime, length.out = horizon, by = "1 day")

variables <- filled_targets_long |>
  filter(!variable %in% c("Flow_cms_mean","Temp_C_mean")) |>
  distinct(variable) |>
  pull(variable)

doy <- filled_targets_long |>
  mutate(observation = ifelse(variable == "Temp_C_mean", observation + 273.15, observation),
         observation = ifelse(observation == 0, 0.0001, observation),
         doy = lubridate::yday(datetime)) |>
  summarize(mean = mean(observation),
            sd = sd(observation),
            .by = c("doy", "variable"))

forecast_nutrient_df <- NULL

for(i in 1:length(forecast_datetimes)){
  for(k in 1:length(variables)){

    curr <- doy |> filter(doy == lubridate::yday(forecast_datetimes[i]),
                          variable == variables[k])

    samples <- rnorm(ensemble_members, mean = curr$mean, sd = curr$sd)
    current_df <- tibble(datetime = forecast_datetimes[i],
                         variable = variables[k],
                         prediction = samples,
                         parameter = 0:(ensemble_members - 1)) |>   # members 0-30, as for flow and temperature
      mutate(prediction = ifelse(prediction < 0, 0, prediction))

    forecast_nutrient_df <- bind_rows(forecast_nutrient_df, current_df)
  }
}

forecast_nutrient_df <- forecast_nutrient_df |>
  mutate(prediction = ifelse(variable == "Temp_C_mean", prediction - 273.15, prediction))

# Forecast CMS and Temp
df_met <- v1_targets("met") |>
  filter(site_id == "fcre", datetime < lubridate::as_datetime(reference_datetime))

df_met_precip <- df_met |>
  filter(variable == "Rain_mm_sum" ) |>
  mutate(date = lubridate::as_date(datetime)) |>
  group_by(date) |>
  summarise(precip = sum(observation, na.rm = TRUE)) |>
  mutate(lag = lag(precip),
         tenday = zoo::rollsum(precip, k = 10, align = "right", fill = NA),
         fiveday = zoo::rollsum(precip, k = 5, align = "right", fill = NA),
         twentyday = zoo::rollsum(precip, k = 20, align = "right", fill = NA)) |>
  rename(datetime = date)

# Weather (NOAA GEFS, dynamical.org, daily). The forecast: the 31 members of the run of noaa_date,
# from the reference date on; not made when that run is not complete yet.
weather_variables <- c("temperature_2m", "precipitation_surface")
sites <- filter(vera_sites(), site_id == "fcre")
future_wide <- tryCatch(
  challengetools::weather_forecast(sites, noaa_date, horizon = horizon + 1,
                                   variables = weather_variables, max_back = 0),
  challengetools_not_ready = function(e) NULL)
if (is.null(future_wide)) {
  message("The GEFS run of ", noaa_date, " is not complete yet; no forecast made.")
  quit(save = "no", status = 0)
}

to_v1_names <- function(df) {
  df |>
    filter(variable %in% c("precipitation_flux","air_temperature")) |>
    rename(ensemble = parameter) |>
    mutate(prediction = ifelse(variable == "precipitation_flux", prediction * 86400, prediction),  # kg m-2 s-1 (= mm s-1) daily mean -> mm per day, the units of Rain_mm_sum the flow model is fitted on
           variable = ifelse(variable == "precipitation_flux", "precipitation", variable),
           variable = ifelse(variable == "air_temperature", "temperature_2m", variable),
           prediction = ifelse(variable == "temperature_2m", prediction - 273.15, prediction))
}

df_future <- stage_long(future_wide, members = TRUE) |>
  filter(lubridate::as_date(datetime) >= reference_datetime) |>
  select(datetime, parameter, variable, prediction) |>
  to_v1_names()

min_datetime <- min(df_future$datetime)

# The past 10 days, from the GEFS analysis (one member), given to every member
past_date <- reference_datetime - lubridate::days(10)
df_past <- weather_past("fcre", end = noaa_date, days = 10) |>
  filter(lubridate::as_datetime(datetime) < lubridate::as_datetime(min_datetime),
         lubridate::as_datetime(datetime) > lubridate::as_datetime(past_date)) |>
  select(datetime, variable, prediction) |>
  tidyr::crossing(parameter = sort(unique(df_future$ensemble))) |>
  to_v1_names()

df <- bind_rows(df_future, df_past) |>
  arrange(variable, datetime, ensemble)

inflow_merged_precip <- inflow_targets |>
  filter(variable == "Flow_cms_mean" & datetime > lubridate::as_date("2022-07-01") & datetime < lubridate::as_date("2023-06-01")) |>
  left_join(df_met_precip, by = "datetime") |>
  filter(!is.na(observation)) |>
  mutate(month = lubridate::month(datetime),
         season = ifelse(month > 4 & month < 11, "winter", "summer"),
         month = as.factor(month),
         season = as.factor(season))

forecast_met <- df |>
  filter(variable == "precipitation" ) |>
  mutate(date = lubridate::as_date(datetime)) |>
  summarise(precip = sum(prediction, na.rm = TRUE), .by = c("date", "ensemble")) |>
  arrange(date, ensemble) |>
  group_by(ensemble) |>
  mutate(fiveday = RcppRoll::roll_sum(precip, n = 5, fill = NA,align = "right")) |>
  rename(datetime = date) |>
  mutate(month = lubridate::month(datetime),
         season = ifelse(month > 4 & month < 11, "winter", "summer"),
         #month = as.factor(month),
         season = as.factor(season))

fit1 = lm(observation ~ precip + fiveday, inflow_merged_precip)

flow_predicted <- forecast_met |>
  mutate(month = as.factor(month)) |>
  filter(datetime >= reference_datetime) |>
  modelr::add_predictions(fit1)

forecast_flow_df <- flow_predicted |>
  ungroup() |>
  select(datetime, ensemble, pred) |>
  rename(prediction = pred,
         parameter = ensemble) |>
  mutate(parameter = as.numeric(parameter)) |>
  mutate(variable = "Flow_cms_mean") |>
  na.omit() |>
  arrange(datetime, parameter)


####

df_met_temperature <- df_met |>
  filter(variable == "AirTemp_C_mean") |>
  mutate(date = lubridate::as_date(datetime)) |>
  summarise(AirTemp_C_mean = mean(observation, na.rm = TRUE), .by = "date") |>
  mutate(lag = lag(AirTemp_C_mean),
         tenday = zoo::rollmean(AirTemp_C_mean, k = 10, align = "right", fill = NA),
         fiveday = zoo::rollmean(AirTemp_C_mean, k = 5, align = "right", fill = NA),
         twentyday = zoo::rollmean(AirTemp_C_mean, k = 20, align = "right", fill = NA)) |>
  rename(datetime = date)

inflow_merged_temp <- inflow_targets |>
  filter(variable == "Temp_C_mean") |>
  left_join(df_met_temperature, by = "datetime") |>
  filter(!is.na(observation)) |>
  mutate(month = lubridate::month(datetime),
         season = ifelse(month > 4 & month < 11, "winter", "summer"),
         month = as.factor(month),
         season = as.factor(season))

forecast_met <- df |>
  filter(variable == "temperature_2m" ) |>
  mutate(date = lubridate::as_date(datetime)) |>
  summarise(temp = mean(prediction, na.rm = TRUE), .by = c("date", "ensemble")) |>
  arrange(date, ensemble) |>
  group_by(ensemble) |>
  mutate(fiveday = RcppRoll::roll_mean(temp, n = 5, fill = NA)) |>
  rename(datetime = date) |>
  mutate(month = lubridate::month(datetime),
         season = ifelse(month > 4 & month < 11, "winter", "summer"),
         month = as.factor(month),
         season = as.factor(season))


fit1 = lm(observation ~ fiveday, inflow_merged_temp)

temp_predicted <-  forecast_met |>
  modelr::add_predictions(fit1)

forecast_temp_df <- temp_predicted |>
  ungroup() |>
  select(datetime, ensemble, pred) |>
  rename(prediction = pred,
         parameter = ensemble) |>
  mutate(parameter = as.numeric(parameter)) |>
  mutate(variable = "Temp_C_mean") |>
  na.omit() |>
  arrange(datetime, parameter)

### combine and submit

forecast_df <- bind_rows(forecast_nutrient_df, forecast_flow_df, forecast_temp_df) |>
  mutate(project_id = "vera4cast",
         model_id = "inflow_gefsClimAED",
         family = "ensemble",
         site_id = "tubr",
         duration = "P1D",
         depth_m = NA,
         datetime = lubridate::as_datetime(datetime),
         reference_datetime = lubridate::as_datetime(reference_datetime)) |>
  filter(datetime > reference_datetime)

submit_v2(forecast_df)
