ref <- as.Date("2026-06-01")
obs <- synthetic_obs(ref)
settings <- fast_settings()
h <- 10

expect_forecast_shape <- function(out, families, parameters, n_dates = h) {
  expect_named(out, c("datetime", "family", "parameter", "prediction"))
  expect_true(all(out$family %in% families))
  expect_setequal(unique(out$parameter), parameters)
  expect_equal(sort(unique(out$datetime)), ref + seq_len(n_dates))
  expect_false(anyNA(out$prediction))
}

test_that("monthly_mean gives a normal forecast from each month's mean", {
  out <- model_monthly_mean(obs, ref, h, "Temp_C_mean", settings)
  expect_forecast_shape(out, "normal", c("mu", "sigma"))
  june <- obs |> filter(month(datetime) == 6) |> pull(observation) |> mean()
  expect_equal(out$prediction[out$parameter == "mu"][1], june)
})

test_that("persistence_constantSD carries the last value with a constant spread", {
  out <- model_persistence_constantSD(obs, ref, h, "Temp_C_mean", settings)
  expect_forecast_shape(out, "normal", c("mu", "sigma"))
  mu <- out$prediction[out$parameter == "mu"]
  expect_equal(unique(mu), tail(obs$observation, 1))
  expect_length(unique(out$prediction[out$parameter == "sigma"]), 1)
})

test_that("ETS makes an ensemble of the asked size, on the log scale for chlorophyll", {
  skip_if_not_installed("fable")
  out <- model_ets(obs, ref, h, "Temp_C_mean", settings)
  expect_forecast_shape(out, "ensemble", as.character(1:20))
  expect_equal(nrow(out), 20 * h)
  positive <- model_ets(mutate(obs, observation = observation + 20), ref, h, "Chla_ugL_mean", settings)
  expect_true(all(positive$prediction > 0))
})

test_that("a series that ends before the day before the reference date is still forecast from the reference date", {
  skip_if_not_installed("fable")
  old <- obs[obs$datetime < ref - 20, ]
  out <- model_ets(old, ref, h, "Temp_C_mean", settings)
  expect_equal(sort(unique(out$datetime)), ref + seq_len(h))
  arima <- model_arima(old, ref, h, "Temp_C_mean", settings)
  expect_equal(sort(unique(arima$datetime)), ref + seq_len(h))
})

test_that("ARIMA gives a normal forecast", {
  skip_if_not_installed("fable")
  out <- model_arima(obs, ref, h, "Temp_C_mean", settings)
  expect_forecast_shape(out, "normal", c("mu", "sigma"))
  expect_true(all(out$prediction[out$parameter == "sigma"] > 0))
})

test_that("NNETAR makes an ensemble", {
  skip_if_not_installed("fable")
  out <- model_nnetar(utils::tail(obs, 300), ref, h, "Temp_C_mean", fast_settings(n_members = 10))
  expect_forecast_shape(out, "ensemble", as.character(1:10))
})

test_that("prophet, EDM and Chronos run when their packages are there", {
  skip_if_not_installed("prophet")
  out <- model_prophet(obs, ref, h, "Temp_C_mean", settings)
  expect_forecast_shape(out, "normal", c("mu", "sigma"))
})

test_that("EDM forecasts from its simplex projection", {
  skip_if_not_installed("rEDM")
  out <- model_edm(utils::tail(obs, 200), ref, 5, "Temp_C_mean", settings)
  expect_forecast_shape(out, "normal", c("mu", "sigma"), n_dates = 5)
})

test_that("a model that cannot forecast a short series returns nothing", {
  short <- obs[1:10, ]
  expect_null(model_ets(short, ref, h, "Temp_C_mean", settings))
  expect_null(model_arima(short, ref, h, "Temp_C_mean", settings))
})

test_that("every model of models.yaml has a function", {
  settings <- run_settings(file.path(root, "models.yaml"))
  expect_setequal(names(settings$models), names(statistical_models))
  expect_equal(length(all_model_ids(settings)), 17)
  expect_false(any(c("ecmwf_ifs04", "bom_access_global_ensemble", "cfs") %in% all_model_ids(settings)))
  expect_equal(model_settings(settings, "fableNNETAR_benchmark")$train_days, 1095)
  expect_equal(model_settings(settings, "icon_seamless")$horizon, 7)
  expect_error(model_settings(settings, "nope"), "Unknown model")
})
