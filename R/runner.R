# Running one model for one reference date: find the series, forecast each, write the file and
# submit it. A series that fails is logged and skipped; the run fails at the end only when it made
# nothing, or when most series failed.

#' The forecast rows of a model for every series of a group
#'
#' @param model_fn A function of one series (see R/models.R).
#' @param series The group's series from [daily_series()].
#' @param settings The model's settings from [model_settings()].
#' @param binary,configured `binary:` of models.yaml and the challenge's variable names.
#' @return A list: `rows` (a tibble with the series' columns added) and `failed` (a count).
forecast_series <- function(model_id, model_fn, series, settings, reference_date, binary = list(),
                            configured = character()) {
  # A binary variable comes only from its continuous one (below), never from its own 0/1 series.
  series <- Filter(function(s) !s$variable %in% made_by_conversion(binary), series)
  rows <- list()
  failed <- 0L
  for (s in series) {
    horizon <- min(settings$horizon, s$max_horizon, na.rm = TRUE)
    made <- tryCatch(model_fn(s$obs, reference_date, horizon, s$variable, settings),
                     error = function(e) {
                       message("  ", model_id, " failed for ", s$variable, " at ", s$site_id,
                               if (!is.na(s$z)) paste0(" (z = ", s$z, ")"), ": ", conditionMessage(e))
                       failed <<- failed + 1L
                       NULL
                     })
    if (is.null(made) || nrow(made) == 0) next
    made <- dplyr::filter(made, is.finite(.data$prediction))
    add <- function(df, variable) {
      df$site_id <- s$site_id
      df$variable <- variable
      df$z <- s$z
      df$z_ref <- s$z_ref
      df
    }
    rows[[length(rows) + 1]] <- add(made, s$variable)
    to <- binary_variable(s$variable, binary, configured)
    if (!is.null(to)) {
      converted <- to_binary_rows(made, to$threshold)
      if (!is.null(converted)) rows[[length(rows) + 1]] <- add(converted, to$variable)
    }
  }
  list(rows = dplyr::bind_rows(rows), failed = failed, n_series = length(series))
}

#' The file a model submits: the challenge's columns, one row per forecast value
#'
#' @param rows Forecast rows from [forecast_series()] or [driver_rows()] (with `site_id`).
forecast_table <- function(rows, model_id, reference_date, project_id) {
  reference <- as.POSIXct(format(as.Date(reference_date)), tz = "UTC")
  tibble::tibble(
    project_id = project_id,
    model_id = model_id,
    reference_datetime = reference,
    datetime = as.POSIXct(format(as.Date(rows$datetime)), tz = "UTC"),
    duration = "P1D",
    site_id = rows$site_id,
    z = as.numeric(rows$z),
    z_ref = ifelse(is.na(rows$z), NA_character_, as.character(rows$z_ref)),
    variable = rows$variable,
    family = rows$family,
    parameter = rows$parameter,
    prediction = rows$prediction
  )
}

#' Write a forecast table as parquet files, one per family
#'
#' A file holds one family (`normal`, `ensemble`, `quantile` or `bernoulli`), so a model that also makes
#' binary variables writes two. The challenge's bucket route reads a file's model from its name,
#' `<first part>-<YYYY-MM-DD>-<model_id>.parquet`, where the first part has no `-`: here the family,
#' and `_s<i>` for a shard, so the files of one model and day do not share a name.
#'
#' @return The paths written.
write_forecast <- function(table, model_id, reference_date, shard = NULL, dir = "forecasts") {
  dir.create(dir, showWarnings = FALSE, recursive = TRUE)
  parts <- split(table, table$family)
  vapply(names(parts), function(family) {
    name <- paste0(family, if (!is.null(shard)) paste0("_s", shard), "-", as.Date(reference_date),
                   "-", model_id, ".parquet")
    path <- file.path(dir, name)
    nanoparquet::write_parquet(as.data.frame(parts[[family]]), path)
    path
  }, "", USE.NAMES = FALSE)
}

#' Has the challenge already processed this model's forecast for a date?
#'
#' Reads the results the challenge publishes for the model. Only a shortcut: a forecast sent twice
#' is harmless (the challenge keeps the first), so any failure to read them means "no".
already_processed <- function(model_id, reference_date, results_url = NULL) {
  results_url <- results_url %||% tryCatch(challengetools::challenge_url("results_url"),
                                           error = function(e) NULL)
  if (is.null(results_url)) return(FALSE)
  results <- tryCatch(utils::read.csv(paste0(results_url, "/", model_id, ".csv"),
                                      stringsAsFactors = FALSE),
                      error = function(e) NULL, warning = function(w) NULL)
  if (is.null(results) || !all(c("file", "status") %in% names(results))) return(FALSE)
  any(results$status == "processed" &
        grepl(paste0("-", as.Date(reference_date), "-", model_id, "\\.parquet$"), results$file))
}

#' Check a forecast file and upload it (`DRY_RUN=true` checks only)
submit_file <- function(path, reforecast = NULL) {
  dry <- tolower(Sys.getenv("DRY_RUN")) %in% c("true", "1", "yes")
  # A reforecast goes under reforecasts/<set id>/ in the bucket, checked against its set.
  ok <- if (is.null(reforecast)) challengetools::submit_forecast(path, dry_run = dry) else
    challengetools::submit_forecast(path, dry_run = dry, reforecast = reforecast)
  if (!ok) stop("The challenge refused ", path, ".", call. = FALSE)
  invisible(path)
}

#' The share of a shard: every n-th series, so shards are balanced across variables
shard_of <- function(series, shard, n_shards) {
  if (n_shards <= 1) return(series)
  series[seq_along(series) %% n_shards == (shard %% n_shards)]
}
