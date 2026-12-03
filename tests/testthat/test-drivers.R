ref <- as.Date("2026-06-01")

# Open-Meteo hourly ensemble output: two members, hours from the reference day to day 3.
fake_raw <- function(model_hours = seq(as.POSIXct("2026-06-01 00:00", tz = "UTC"), by = "hour", length.out = 24 * 3 - 5)) {
  tidyr::expand_grid(datetime = model_hours, ensemble = c("0", "1"),
                     variable = c("temperature_2m", "precipitation", "relative_humidity_2m",
                                  "wind_speed_10m", "shortwave_radiation", "surface_pressure")) |>
    mutate(prediction = case_when(variable == "temperature_2m" ~ 10 + as.numeric(ensemble),
                                  variable == "precipitation" ~ 1, variable == "relative_humidity_2m" ~ 60,
                                  variable == "wind_speed_10m" ~ 3, variable == "shortwave_radiation" ~ 100,
                                  variable == "surface_pressure" ~ 970),
           unit = "x", site_id = "fcre", model_id = "m", reference_datetime = ref)
}
met <- c("AirTemp_C_mean", "Rain_mm_sum", "RH_percent_mean", "WindSpeed_ms_mean",
         "ShortwaveRadiationUp_Wm2_mean", "BP_kPa_mean")

test_that("hourly values become daily variables, with only complete days after the reference date", {
  out <- driver_rows(fake_raw(), ref, met)
  expect_setequal(out$variable, met)
  # Day 0 is the reference day and day 3 is cut short: only 2026-06-02 is kept.
  expect_equal(unique(out$datetime), as.Date("2026-06-02"))
  expect_equal(unique(out$family), "ensemble")
  expect_setequal(out$parameter, c("0", "1"))
  get <- function(v, m) out$prediction[out$variable == v & out$parameter == m]
  expect_equal(get("AirTemp_C_mean", "1"), 11)
  expect_equal(get("Rain_mm_sum", "0"), 24)       # summed over 24 hours
  expect_equal(get("BP_kPa_mean", "0"), 97)       # hPa to kPa
})

test_that("only the challenge's variables are kept, and a model without one just lacks it", {
  out <- driver_rows(fake_raw(), ref, c("AirTemp_C_mean"))
  expect_equal(unique(out$variable), "AirTemp_C_mean")
  raw <- fake_raw() |> filter(variable != "shortwave_radiation")
  expect_false("ShortwaveRadiationUp_Wm2_mean" %in% driver_rows(raw, ref, met)$variable)
})

test_that("a six-hourly seasonal forecast needs four values for a day", {
  hours <- seq(as.POSIXct("2026-06-01 00:00", tz = "UTC"), by = "6 hours", length.out = 10)
  out <- driver_rows(fake_raw(hours), ref, met, per_day = 4)
  expect_equal(sort(unique(out$datetime)), as.Date(c("2026-06-02")))
})

test_that("a variable the model gives only as NA is left out, not summed to zero", {
  raw <- fake_raw() |> mutate(prediction = ifelse(variable == "precipitation", NA, prediction))
  out <- driver_rows(raw, ref, met)
  expect_false("Rain_mm_sum" %in% out$variable)
  expect_true("AirTemp_C_mean" %in% out$variable)
})

test_that("dynamical.org hourly GEFS becomes the Open-Meteo shape, averages moved to the hour's start", {
  hours <- as.POSIXct("2026-12-01 00:00", tz = "UTC") + 3600 * 1:48
  wide <- tidyr::expand_grid(ensemble_member = 0:1, datetime = hours) |>
    dplyr::mutate(temperature_2m = 10, relative_humidity_2m = 50, precipitation_surface = 1 / 3600,
                  wind_u_10m = 3, wind_v_10m = 4, downward_short_wave_radiation_flux_surface = 100,
                  pressure_surface = 97000)
  raw <- dynamical_as_openmeteo(wide)
  expect_equal(unique(raw$prediction[raw$variable == "wind_speed_10m"]), 5)
  expect_equal(unique(raw$prediction[raw$variable == "surface_pressure"]), 970)
  expect_equal(min(raw$datetime[raw$variable == "precipitation"]), hours[1] - 3600)
  out <- driver_rows(raw, as.Date("2026-12-01"), met)
  # 2026-12-01 has hours 01-23 of the instants only, so the first complete day is 2026-12-02.
  expect_equal(unique(out$datetime), as.Date("2026-12-02"))
  expect_equal(out$prediction[out$variable == "Rain_mm_sum" & out$parameter == "0"], 24)   # 1 mm an hour
  expect_equal(out$prediction[out$variable == "BP_kPa_mean" & out$parameter == "0"], 97)
})
