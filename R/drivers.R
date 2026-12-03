# The Open-Meteo weather models: for the met station site, each model's ensemble forecast of
# daily meteorology, submitted as a forecast of the challenge's meteorology variables. They need
# no targets. Ported from v1's drivers/ (download_ensemble_forecast.R, submit_met_forecast.R and
# download_seasonal_forecast.R), which wrote the downloads to a store for FLARE first; here the
# download goes straight to the forecast file.

# Hourly (or 6-hourly) Open-Meteo values summarised to the challenge's daily variables. A day
# that is not complete is dropped.
daily_meteorology <- function(raw, per_day) {
  wide <- raw |>
    dplyr::mutate(date = lubridate::as_date(.data$datetime)) |>
    dplyr::select(-dplyr::any_of("unit")) |>
    tidyr::pivot_wider(names_from = "variable", values_from = "prediction")
  # A variable the model does not give, or gives incompletely, is left out (not summed to zero).
  # A day needs all of its values: a model's run that ends mid-day, or a model with holes, gives NA.
  summarise_day <- function(values, fn) if (sum(!is.na(values)) < per_day) NA_real_ else fn(values, na.rm = TRUE)
  column <- function(name) if (name %in% names(wide)) wide[[name]] else rep(NA_real_, nrow(wide))
  wide$relative_humidity_2m <- column("relative_humidity_2m")
  wide$precipitation <- column("precipitation")
  wide$wind_speed_10m <- column("wind_speed_10m")
  wide$temperature_2m <- column("temperature_2m")
  wide$shortwave_radiation <- column("shortwave_radiation")
  wide$surface_pressure <- column("surface_pressure")
  wide |>
    dplyr::summarise(
      n = dplyr::n(),
      RH_percent_mean = summarise_day(.data$relative_humidity_2m, mean),
      Rain_mm_sum = summarise_day(.data$precipitation, sum),
      WindSpeed_ms_mean = summarise_day(.data$wind_speed_10m, mean),
      AirTemp_C_mean = summarise_day(.data$temperature_2m, mean),
      ShortwaveRadiationUp_Wm2_mean = summarise_day(.data$shortwave_radiation, mean),
      # Open-Meteo gives surface pressure in hPa; the challenge's BP_kPa_mean is kPa.
      BP_kPa_mean = summarise_day(.data$surface_pressure, mean) * 0.1,
      .by = c("date", "ensemble")) |>
    dplyr::filter(.data$n == per_day) |>
    dplyr::select(-"n") |>
    tidyr::pivot_longer(-c("date", "ensemble"), names_to = "variable", values_to = "prediction") |>
    dplyr::filter(is.finite(.data$prediction))
}

#' One driver model's forecast, from its raw Open-Meteo ensemble
#'
#' @param raw The ensemble as `ropenmeteo` returns it (`datetime`, `ensemble`, `variable`,
#'   `prediction`).
#' @param reference_date The day the forecast is made; only later days are kept.
#' @param variables The variables the challenge configures (others are left out).
#' @param per_day Values per complete day: 24 hourly, 4 six-hourly.
driver_rows <- function(raw, reference_date, variables, per_day = 24) {
  daily_meteorology(raw, per_day) |>
    dplyr::filter(.data$date > as.Date(reference_date), .data$variable %in% variables) |>
    dplyr::transmute(datetime = .data$date, family = "ensemble",
                     parameter = as.character(as.integer(.data$ensemble)),
                     .data$variable, prediction = .data$prediction)
}

#' Download one driver model's ensemble for a site
#'
#' @param model_id An Open-Meteo model name (a key of `drivers:` in models.yaml).
#' @param settings That model's settings: `horizon`, `product` (`seasonal` or the default
#'   ensemble).
#' @param site One row of the site list with `site_id`, `latitude` and `longitude`.
download_driver <- function(model_id, settings, site, reference_date = NULL) {
  if (identical(settings$product, "dynamical")) return(download_dynamical(site, reference_date, settings))
  rlang::check_installed("ropenmeteo")
  seasonal <- identical(settings$product, "seasonal")
  raw <- if (seasonal) {
    ropenmeteo::get_seasonal_forecast(
      latitude = site$latitude, longitude = site$longitude, site_id = site$site_id,
      forecast_days = settings$horizon, past_days = 0, model = model_id,
      variables = ropenmeteo::glm_variables(product = "seasonal_forecast", time_step = "6hourly"))
  } else {
    ropenmeteo::get_ensemble_forecast(
      latitude = site$latitude, longitude = site$longitude, site_id = site$site_id,
      forecast_days = settings$horizon, past_days = 0, model = model_id,
      variables = ropenmeteo::glm_variables(product = "ensemble_forecast", time_step = "hourly"))
  }
  raw
}

# NOAA GEFS from dynamical.org: the 00 UTC run of the reference date, hourly (the tools' reader makes
# hourly values from the 3-/6-hourly steps; see `challenge weather --help`), in the shape the
# Open-Meteo downloads have, so daily_meteorology() summarises it the same way. Wind speed is worked
# out at each hour from the u and v components. An average (precipitation, radiation) is given for
# the hour ending at its datetime: it is moved to the hour's start, so each day gets its own 24
# hours. NULL when the run is not complete in the dataset yet.
download_dynamical <- function(site, reference_date, settings) {
  variables <- c("temperature_2m", "relative_humidity_2m", "precipitation_surface", "wind_u_10m",
                 "wind_v_10m", "downward_short_wave_radiation_flux_surface", "pressure_surface")
  wide <- tryCatch(
    challengetools::weather_forecast(as.data.frame(site[c("site_id", "latitude", "longitude")]),
                                     as.Date(reference_date), horizon = settings$horizon,
                                     variables = variables, max_back = 0, hourly = TRUE),
    challengetools_not_ready = function(e) NULL)
  if (is.null(wide)) return(NULL)
  dynamical_as_openmeteo(wide)
}

dynamical_as_openmeteo <- function(wide) {
  hour <- lubridate::hours(1)
  instant <- function(name, value) {
    tibble::tibble(datetime = wide$datetime, ensemble = as.character(wide$ensemble_member),
                   variable = name, prediction = value)
  }
  average <- function(name, value) dplyr::mutate(instant(name, value), datetime = .data$datetime - hour)
  dplyr::bind_rows(
    instant("temperature_2m", wide$temperature_2m),
    instant("relative_humidity_2m", wide$relative_humidity_2m),
    instant("wind_speed_10m", sqrt(wide$wind_u_10m^2 + wide$wind_v_10m^2)),
    instant("surface_pressure", wide$pressure_surface / 100),                  # Pa -> hPa
    average("precipitation", wide$precipitation_surface * 3600),               # mm s-1 -> mm per hour
    average("shortwave_radiation", wide$downward_short_wave_radiation_flux_surface)
  )
}
