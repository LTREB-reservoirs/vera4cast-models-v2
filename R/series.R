# From a group's targets to the series a model fits: one per site, variable and position
# (`z`, `z_ref`), each a daily table of observations known before the reference date.

position_columns <- c("z", "z_ref")

#' Daily series from a group's targets
#'
#' @param targets The group's targets (see `challengetools::read_targets()`).
#' @param variables The variables to forecast (`variable`, `duration`, `max_horizon`).
#' @param reference_date The day the forecast is made: only observations before it are used.
#' @param min_observations,max_staleness_days,train_days See models.yaml.
#' @return A list of series: each has `site_id`, `variable`, `z`, `z_ref`, `max_horizon` and
#'   `obs`, a tibble of `datetime` (a Date) and `observation`, one value per day, in date order.
daily_series <- function(targets, variables, reference_date, min_observations = 30,
                         max_staleness_days = 400, train_days = NULL) {
  for (column in position_columns) if (!column %in% names(targets)) targets[[column]] <- NA
  targets$z <- as.numeric(targets$z)
  targets$z_ref <- as.character(targets$z_ref)
  reference_date <- as.Date(reference_date)
  start <- if (is.null(train_days)) as.Date("1900-01-01") else reference_date - train_days
  daily <- targets |>
    dplyr::filter(.data$variable %in% variables$variable, !is.na(.data$observation),
                  is.finite(.data$observation)) |>
    dplyr::mutate(date = as.Date(.data$datetime)) |>
    dplyr::filter(.data$date < reference_date, .data$date >= start) |>
    dplyr::summarise(observation = mean(.data$observation),
                     .by = c("site_id", "variable", "z", "z_ref", "date")) |>
    dplyr::arrange(.data$date)
  keys <- daily |>
    dplyr::summarise(n = dplyr::n(), last = max(.data$date),
                     .by = c("site_id", "variable", "z", "z_ref")) |>
    dplyr::filter(.data$n >= min_observations,
                  as.numeric(reference_date - .data$last) <= max_staleness_days) |>
    dplyr::arrange(.data$variable, .data$site_id, .data$z)
  horizons <- stats::setNames(variables$max_horizon, variables$variable)
  lapply(seq_len(nrow(keys)), function(i) {
    k <- keys[i, ]
    rows <- daily |>
      dplyr::filter(.data$site_id == k$site_id, .data$variable == k$variable,
                    .data$z %in% k$z | (is.na(.data$z) & is.na(k$z)),
                    .data$z_ref %in% k$z_ref | (is.na(.data$z_ref) & is.na(k$z_ref)))
    list(site_id = k$site_id, variable = k$variable, z = k$z, z_ref = k$z_ref,
         max_horizon = unname(horizons[k$variable]),
         obs = dplyr::transmute(rows, datetime = .data$date, .data$observation))
  })
}

#' Spread a series over every day, up to `to`, with a gap as NA
fill_days <- function(obs, to) {
  days <- seq(min(obs$datetime), as.Date(to), by = "day")
  tibble::tibble(datetime = days) |>
    dplyr::left_join(obs, by = "datetime")
}

#' Fill a series' gaps: the next observation backwards across the start, the last forwards
fill_forward <- function(x) {
  x <- imputeTS::na_locf(x, option = "nocb", na_remaining = "keep")
  imputeTS::na_locf(x, option = "locf", na_remaining = "keep")
}
