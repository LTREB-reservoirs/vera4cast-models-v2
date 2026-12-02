# The statistical models. Each is a function of ONE series:
#
#   model_<name>(obs, reference_date, horizon, variable, settings)
#
# `obs` is the series' daily observations before the reference date (`datetime`, `observation`),
# `horizon` the days ahead to forecast (the forecast is for the days after the reference date),
# and the result a tibble with `datetime` (a Date), `family`, `parameter` and `prediction`, or
# NULL when the model cannot forecast the series. The runner (run_model.R) does the rest: it
# finds the series, adds the site and position, and writes and submits the file.
# Ported from the v1 scripts of LTREB-reservoirs/vera4cast (baseline_models/ and R/).

normal_rows <- function(dates, mu, sigma) {
  n <- length(dates)
  tibble::tibble(datetime = rep(dates, 2), family = "normal",
                 parameter = rep(c("mu", "sigma"), each = n),
                 prediction = c(rep_len(mu, n), rep_len(sigma, n)))
}

ensemble_rows <- function(dates, draws) {
  # draws: one row per date, one column per member
  tibble::tibble(datetime = rep(dates, times = ncol(draws)), family = "ensemble",
                 parameter = as.character(rep(seq_len(ncol(draws)), each = length(dates))),
                 prediction = as.vector(draws))
}

forecast_days <- function(reference_date, horizon) as.Date(reference_date) + seq_len(horizon)

# Variables forecast on the log scale (strictly positive, skewed), as in v1.
on_log_scale <- function(variable) grepl("^Chla_ugL_mean", variable)

# A tsibble ending on the reference date, gaps filled as `fill` says.
series_tsibble <- function(obs, reference_date, fill = TRUE) {
  full <- fill_days(obs, reference_date)
  if (fill) full$observation <- fill_forward(full$observation)
  full <- full[!is.na(full$observation), ]
  tsibble::as_tsibble(full, index = "datetime")
}

# Monthly mean: each forecast day gets the mean of its calendar month over the whole record, and
# the median of the months' standard deviations as its spread.
model_monthly_mean <- function(obs, reference_date, horizon, variable, settings) {
  dates <- forecast_days(reference_date, horizon)
  by_month <- obs |>
    dplyr::mutate(month = lubridate::month(.data$datetime)) |>
    dplyr::summarise(mean = mean(.data$observation), sd = stats::sd(.data$observation),
                     .by = "month")
  months <- lubridate::month(dates)
  mu <- by_month$mean[match(months, by_month$month)]
  if (sum(!is.na(mu)) < 3) return(NULL)
  mu <- imputeTS::na_interpolation(mu)
  sigma <- stats::median(by_month$sd[by_month$month %in% months], na.rm = TRUE)
  if (!is.finite(sigma)) return(NULL)
  normal_rows(dates, mu, sigma)
}

# Persistence with a constant spread: the last observation carried forward, with the standard
# deviation of the day-to-day changes (a random walk's residuals).
model_persistence_constantSD <- function(obs, reference_date, horizon, variable, settings) {
  full <- fill_days(obs, max(obs$datetime))
  changes <- diff(full$observation)
  sigma <- stats::sd(changes, na.rm = TRUE)
  if (!is.finite(sigma)) return(NULL)
  dates <- forecast_days(reference_date, horizon)
  normal_rows(dates, rep(utils::tail(obs$observation, 1), horizon), sigma)
}

# Exponential smoothing (fable::ETS) with a bootstrapped ensemble.
model_ets <- function(obs, reference_date, horizon, variable, settings) {
  if (nrow(obs) < settings$min_observations) return(NULL)
  ts <- series_tsibble(obs, reference_date)
  fit <- if (on_log_scale(variable)) {
    fabletools::model(ts, ets = fable::ETS(log(observation + 0.001)))
  } else {
    fabletools::model(ts, ets = fable::ETS(observation))
  }
  bootstrapped_ensemble(fit, reference_date, horizon, settings$n_members)
}

# A neural network autoregression (fable::NNETAR) with a bootstrapped ensemble.
model_nnetar <- function(obs, reference_date, horizon, variable, settings) {
  if (nrow(obs) < settings$min_observations) return(NULL)
  ts <- series_tsibble(obs, reference_date)
  fit <- if (on_log_scale(variable)) {
    fabletools::model(ts, nnar = fable::NNETAR(log(observation + 0.001)))
  } else {
    fabletools::model(ts, nnar = fable::NNETAR(observation))
  }
  bootstrapped_ensemble(fit, reference_date, horizon, settings$n_members)
}

# A fitted fable model's bootstrapped forecast as ensemble rows.
bootstrapped_ensemble <- function(fit, reference_date, horizon, n_members) {
  if (nrow(fabletools::glance(fit)) == 0) return(NULL)
  fc <- fabletools::forecast(fit, h = horizon, bootstrap = TRUE, times = n_members)
  draws <- do.call(rbind, lapply(fc$observation, function(d) unlist(d)))
  if (is.null(draws) || ncol(draws) < n_members) return(NULL)
  ensemble_rows(forecast_days(reference_date, horizon), draws[, seq_len(n_members), drop = FALSE])
}

# ARIMA (fable::ARIMA, orders chosen by the model) as a normal distribution at each day.
model_arima <- function(obs, reference_date, horizon, variable, settings) {
  if (nrow(obs) < settings$min_observations) return(NULL)
  ts <- tsibble::as_tsibble(fill_days(obs, max(obs$datetime)), index = "datetime")
  fit <- fabletools::model(ts, arima = fable::ARIMA(observation))
  if (nrow(fabletools::glance(fit)) == 0) return(NULL)
  # From the last observed day: the days between it and the reference date are steps too.
  steps <- as.numeric(as.Date(reference_date) - max(obs$datetime)) + horizon
  fc <- fabletools::forecast(fit, h = steps)
  parameters <- distributional::parameters(fc$observation)
  keep <- fc$datetime > as.Date(reference_date)
  normal_rows(fc$datetime[keep], parameters$mu[keep], parameters$sigma[keep])
}

# Prophet: trend and seasonality, its 80% interval turned into a standard deviation.
model_prophet <- function(obs, reference_date, horizon, variable, settings) {
  rlang::check_installed("prophet")
  if (nrow(obs) < settings$min_observations) return(NULL)
  history <- data.frame(ds = obs$datetime, y = obs$observation)
  m <- suppressMessages(prophet::prophet(history, daily.seasonality = "auto", verbose = FALSE))
  raw <- stats::predict(m, data.frame(ds = forecast_days(reference_date, horizon)))
  sigma <- (raw$yhat_upper - raw$yhat_lower) / (2 * stats::qnorm(0.9))
  normal_rows(as.Date(raw$ds), raw$yhat, sigma)
}

# Empirical dynamic modelling (rEDM simplex projection), one day at a time; the spread grows with
# the square root of the lead time.
model_edm <- function(obs, reference_date, horizon, variable, settings) {
  rlang::check_installed("rEDM")
  if (nrow(obs) < settings$min_observations) return(NULL)
  full <- fill_days(obs, max(obs$datetime))
  y <- imputeTS::na_interpolation(full$observation)
  frame <- data.frame(t = seq_along(y), y = y)
  n <- nrow(frame)
  embed <- rEDM::EmbedDimension(dataFrame = frame, lib = c(1, n), pred = c(1, n), target = "y",
                                columns = "y", maxE = 10, showPlot = FALSE)
  best_e <- embed$E[which.max(embed$rho)]
  insample <- rEDM::Simplex(dataFrame = frame, lib = c(1, n), pred = c(1, n), target = "y",
                            columns = "y", E = best_e, Tp = 1)
  sigma_base <- sqrt(mean((insample$Predictions - insample$Observations)^2, na.rm = TRUE))
  # The days between the last observation and the reference date are projected too.
  steps <- as.numeric(as.Date(reference_date) - max(obs$datetime)) + horizon
  current <- frame
  mu <- numeric(steps)
  for (step in seq_len(steps)) {
    n_now <- nrow(current)
    extended <- dplyr::bind_rows(current, data.frame(t = n_now + 1L, y = utils::tail(current$y, 1)))
    out <- rEDM::Simplex(dataFrame = extended, lib = c(1, n_now),
                         pred = c(max(1L, n_now - best_e + 1L), n_now), target = "y",
                         columns = "y", E = best_e, Tp = 1, showPlot = FALSE)
    mu[step] <- out$Predictions[nrow(out)]
    current <- dplyr::bind_rows(current, data.frame(t = n_now + 1L, y = mu[step]))
  }
  dates <- max(obs$datetime) + seq_len(steps)
  keep <- dates > as.Date(reference_date)
  normal_rows(dates[keep], mu[keep], (sigma_base * sqrt(seq_len(steps)))[keep])
}

# Chronos-Bolt (Amazon's pretrained time-series model, through Python): the median as the mean
# and the 10-90% range as a standard deviation. The pipeline is loaded once per run.
chronos_state <- new.env()

# Load Python and the pretrained pipeline once. run_model.R calls it before the first series, so a
# broken Python setup fails the run once with its own message, not once per series.
chronos_load <- function(settings) {
  if (!is.null(chronos_state$pipeline)) return(invisible(chronos_state))
  rlang::check_installed("reticulate")
  chronos <- reticulate::import("chronos")
  torch <- reticulate::import("torch")
  chronos_state$torch <- torch
  chronos_state$pipeline <- chronos$BaseChronosPipeline$from_pretrained(
    settings$chronos_model %||% "amazon/chronos-bolt-small", device_map = "cpu",
    torch_dtype = torch$float32)
  invisible(chronos_state)
}

model_chronos <- function(obs, reference_date, horizon, variable, settings) {
  if (nrow(obs) < settings$min_observations) return(NULL)
  chronos_load(settings)
  full <- fill_days(obs, max(obs$datetime))
  values <- imputeTS::na_interpolation(full$observation)
  steps <- as.numeric(as.Date(reference_date) - max(obs$datetime)) + horizon
  context <- chronos_state$torch$tensor(values, dtype = chronos_state$torch$float32)
  raw <- chronos_state$pipeline$predict(context, as.integer(steps))
  quantiles <- reticulate::py_to_r(raw$numpy())
  dates <- max(obs$datetime) + seq_len(steps)
  keep <- dates > as.Date(reference_date)
  mu <- as.vector(quantiles[1, 5, ])
  sigma <- (as.vector(quantiles[1, 9, ]) - as.vector(quantiles[1, 1, ])) / (2 * stats::qnorm(0.9))
  normal_rows(dates[keep], mu[keep], sigma[keep])
}

# The models of this repository: model id -> function.
statistical_models <- list(
  ETS = model_ets,
  arima_no_covariate = model_arima,
  fableNNETAR_benchmark = model_nnetar,
  vera_prophet = model_prophet,
  EDM = model_edm,
  chronos2 = model_chronos,
  monthly_mean = model_monthly_mean,
  persistence_constantSD = model_persistence_constantSD
)
