# Secchi depth forecast: mean of the last 3 observations, carried forward week by week, with a
# residual SD per forecast week from 730 days of hindcasts (model_id secchi_last3obs_mean).
#
# Ported to v2: targets come from the v2 Water targets through R/participant_adapter.R
# (v1_targets("insitu"), only observations before the reference date); the forecast is made for
# reference_date() (REFERENCE_DATE or today) instead of Sys.Date(); submission uses submit_v2()
# instead of writing a CSV and vera4castHelpers::forecast_output_validator()/submit().
# Secchi_m_sample has no position in v1 or v2. v2 only takes days after the reference date, so the
# day-0 rows (datetime == reference date) are dropped. The method is unchanged.
#
# Run from the repository root: Rscript model_code/secchi_kkh/secchi_mean3_kkh.R

source("R/participant_adapter.R")
source("R/secchi_mean3_kkh/secchi_forecast.R")

forecast_start <- reference_date()

targets <- v1_targets("insitu") |>
  dplyr::filter(.data$datetime < lubridate::as_datetime(forecast_start)) |>
  dplyr::mutate(datetime = as.Date(.data$datetime))

forecast_output <- secchi_forecast(forecast_start = forecast_start,
                                   se_period = 730,
                                   weeks = 4,
                                   mean_obs = 3,
                                   sites = c("fcre", "bvre"),
                                   forecast_variable = "Secchi_m_sample",
                                   targets_all = targets)

forecast_output |>
  dplyr::filter(as.Date(.data$datetime) > forecast_start) |>
  submit_v2()
