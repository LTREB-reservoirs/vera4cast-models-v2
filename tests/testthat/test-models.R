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

test_that("prophet runs when its package is there", {
  skip_if_not_installed("prophet")
  out <- model_prophet(obs, ref, h, "Temp_C_mean", settings)
  expect_forecast_shape(out, "normal", c("mu", "sigma"))
})

test_that("EDM forecasts from its simplex projection", {
  skip_if_not_installed("rEDM")
  out <- model_edm(utils::tail(obs, 200), ref, 5, "Temp_C_mean", settings)
  expect_forecast_shape(out, "normal", c("mu", "sigma"), n_dates = 5)
})

test_that("chronos2 gives a normal and chronos2_quantile Chronos-2's own quantiles", {
  skip_if_not(reticulate::py_module_available("chronos"), "chronos is not installed")
  series <- utils::tail(obs, 400)
  bolt <- model_chronos(series, ref, h, "Temp_C_mean",
                        fast_settings(chronos_model = "amazon/chronos-bolt-small"))
  expect_forecast_shape(bolt, "normal", c("mu", "sigma"))
  expect_true(all(bolt$prediction[bolt$parameter == "sigma"] > 0))

  out <- model_chronos_quantile(series, ref, h, "Temp_C_mean",
                                fast_settings(chronos_model = "amazon/chronos-2"))
  levels <- c(0.01, 0.05, seq(0.1, 0.9, by = 0.05), 0.95, 0.99)
  expect_forecast_shape(out, "quantile", format_level(levels))
  expect_equal(nrow(out), h * 21)
  # Values do not decrease with the level, and the median is near the seasonal level.
  for (d in split(out, out$datetime)) {
    expect_false(is.unsorted(d$prediction[order(as.numeric(d$parameter))]))
  }
  expect_true(all(abs(out$prediction[out$parameter == "0.5"] - 21) < 4))
  # Both pipelines stay loaded, one per pretrained model.
  expect_setequal(ls(chronos_state), c("amazon/chronos-bolt-small", "amazon/chronos-2"))
})

test_that("quantile levels are written plainly", {
  expect_equal(format_level(c(0.01, 0.1, 0.5, 0.99, 0.025)), c("0.01", "0.1", "0.5", "0.99", "0.025"))
})

test_that("a model that cannot forecast a short series returns nothing", {
  short <- obs[1:10, ]
  expect_null(model_ets(short, ref, h, "Temp_C_mean", settings))
  expect_null(model_arima(short, ref, h, "Temp_C_mean", settings))
})

test_that("every model of models.yaml has a function", {
  settings <- run_settings(file.path(root, "models.yaml"))
  expect_setequal(names(settings$models), names(statistical_models))
  expect_equal(length(all_model_ids(settings)), 19)
  expect_false(any(c("ecmwf_ifs04", "bom_access_global_ensemble", "cfs") %in% all_model_ids(settings)))
  expect_equal(model_settings(settings, "fableNNETAR_benchmark")$train_days, 1095)
  expect_equal(model_settings(settings, "icon_seamless")$horizon, 7)
  expect_error(model_settings(settings, "nope"), "Unknown model")
})
