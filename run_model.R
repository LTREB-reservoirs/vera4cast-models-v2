# Runs one model of this repository and submits its forecast to the VERA challenge.
#
#   Rscript run_model.R <model_id> [--date YYYY-MM-DD] [--from YYYY-MM-DD --to YYYY-MM-DD]
#                                  [--shard i/n] [--force]
#
# <model_id>   one of models.yaml (the statistical models and the Open-Meteo driver models)
# --date       the reference date (default: today, UTC)
# --from/--to  a backfill: every date from one to the other (statistical models only)
# --shard i/n  this job's share of the series (i of n, from 1): heavy models are split across jobs
# --force      forecast a date the challenge has already processed
#
# Environment: S3_ACCESS_KEY_ID and S3_SECRET_ACCESS_KEY (the key for the submissions folder),
# DRY_RUN=true (make and check the file, upload nothing). Every other setting, the variables,
# sites, positions and horizons, comes from the challenge's configuration (challenge.yaml).

suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
  library(lubridate)
})
for (f in list.files("R", pattern = "[.]R$", full.names = TRUE)) source(f)

args <- commandArgs(trailingOnly = TRUE)
option <- function(name, default = NULL) {
  i <- match(paste0("--", name), args)
  if (is.na(i)) default else args[i + 1]
}
if (length(args) == 0 || startsWith(args[1], "--")) stop("Usage: Rscript run_model.R <model_id> [options]; see the header.")
model_id <- args[1]
today <- as.Date(format(Sys.time(), "%Y-%m-%d", tz = "UTC"))
settings <- run_settings()
ms <- model_settings(settings, model_id)
# A dynamical.org GEFS run is complete the day after it starts: by default, yesterday's run.
dynamical <- identical(ms$product, "dynamical")
default_date <- if (dynamical) today - 1 else today
dates <- if (!is.null(option("from"))) {
  seq(as.Date(option("from")), as.Date(option("to", format(default_date))), by = "day")
} else {
  as.Date(option("date", format(default_date)))
}
shard <- option("shard", "1/1")
n_shards <- as.integer(sub(".*/", "", shard))
shard_i <- as.integer(sub("/.*", "", shard))
force <- "--force" %in% args
shard_label <- if (n_shards > 1) shard_i else NULL

is_driver <- model_id %in% names(settings$drivers)
project_id <- challengetools::challenge_settings()$project_id
groups <- challenge_groups()
variables <- configured_variables(groups)
failures <- 0L

if (is_driver) {
  # Weather models: today's forecast for the sites of the meteorology group.
  group <- settings$drivers_group
  sites <- readr::read_csv(challengetools::challenge_url("sites_url"), show_col_types = FALSE, progress = FALSE)
  sites <- sites[sites[[tolower(group)]] %in% c(1, TRUE), ]
  met_variables <- variables$variable[variables$group == group]
  if (!is.null(ms$variables)) met_variables <- intersect(met_variables, unlist(ms$variables))
  for (date in as.list(dates)) {
    date <- as.Date(date, origin = "1970-01-01")
    if (!dynamical && date != today) {
      message("An Open-Meteo forecast is of the moment: ", date, " is not today; skipped.")
      next
    }
    if (!force && already_processed(model_id, date)) {
      message(model_id, " for ", date, " is already processed.")
      next
    }
    rows <- lapply(seq_len(nrow(sites)), function(i) {
      raw <- download_driver(model_id, ms, sites[i, ], date)
      if (is.null(raw)) return(NULL)
      driver_rows(raw, date, met_variables, per_day = if (identical(ms$product, "seasonal")) 4 else 24) |>
        mutate(site_id = sites$site_id[i], z = NA_real_, z_ref = NA_character_)
    }) |> bind_rows()
    if (dynamical && nrow(rows) == 0) {
      message("The GEFS run of ", date, " is not complete yet; a later run makes it.")
      next
    }
    if (nrow(rows) == 0) stop("No complete forecast days for ", model_id, ".")
    paths <- write_forecast(forecast_table(rows, model_id, date, project_id), model_id, date)
    message("Wrote ", toString(paths), " (", nrow(rows), " rows)")
    for (path in paths) submit_file(path)
  }
} else {
  model_fn <- statistical_models[[model_id]]
  if (model_id == "chronos2") chronos_load(ms)   # a broken Python setup fails here, once
  targets <- lapply(groups, function(g) challengetools::read_targets(g$targets_url))
  for (date in as.list(dates)) {
    date <- as.Date(date, origin = "1970-01-01")
    if (!force && already_processed(model_id, date)) {
      message(model_id, " for ", date, " is already processed.")
      next
    }
    message("== ", model_id, " for ", date, if (n_shards > 1) paste0(" (shard ", shard_i, "/", n_shards, ")"))
    made <- lapply(seq_along(groups), function(i) {
      g <- groups[[i]]
      series <- daily_series(targets[[i]], g$variables, date, ms$min_observations,
                             ms$max_staleness_days, ms$train_days)
      series <- shard_of(series, shard_i, n_shards)
      message(g$name, ": ", length(series), " series")
      forecast_series(model_id, model_fn, series, ms, date, settings$binary, variables$variable)
    })
    rows <- bind_rows(lapply(made, `[[`, "rows"))
    failed <- sum(vapply(made, `[[`, 0L, "failed"))
    n_series <- sum(vapply(made, `[[`, 0L, "n_series"))
    message(nrow(rows), " rows from ", n_series, " series; ", failed, " failed")
    if (nrow(rows) == 0) stop("No forecast was made for ", date, ".")
    if (failed > n_series / 2) {
      stop(failed, " of ", n_series, " series failed; not submitting a forecast that is mostly gaps.")
    }
    paths <- write_forecast(forecast_table(rows, model_id, date, project_id), model_id, date, shard_label)
    for (path in paths) submit_file(path)
    failures <- failures + failed
  }
}
message("Done.")
