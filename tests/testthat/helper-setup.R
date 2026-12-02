suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
  library(lubridate)
})
root <- normalizePath(file.path(testthat::test_path(), "..", ".."))
for (f in setdiff(list.files(file.path(root, "R"), pattern = "[.]R$", full.names = TRUE),
                file.path(root, "R", "participant_adapter.R"))) source(f)   # the adapter is for the participants' scripts

# Two years of a seasonal daily series at one site (a gap in the middle), ending the day before `ref`.
synthetic_obs <- function(ref = as.Date("2026-06-01"), days = 730, seed = 1) {
  set.seed(seed)
  dates <- seq(ref - days, ref - 1, by = "day")
  value <- 15 + 8 * sin(2 * pi * (yday(dates) - 100) / 365) + rnorm(length(dates), 0, 0.5)
  tibble(datetime = dates, observation = value)[-(300:310), ]
}

# Targets in the published shape: Temp at fcre with two depths, Chla at the surface, a binary
# variable, a stale series and a short one.
synthetic_targets <- function(ref = as.Date("2026-06-01")) {
  one <- function(site_id, variable, z, z_ref, offset = 0, days = 400, end = ref - 1) {
    o <- synthetic_obs(end + 1, days)
    tibble(project_id = "vera4cast", site_id = site_id, datetime = as.POSIXct(format(o$datetime), tz = "UTC"),
           duration = "P1D", variable = variable, z = z, z_ref = z_ref,
           observation = pmax(o$observation + offset, 0.1))
  }
  bind_rows(
    one("fcre", "Temp_C_mean", 1.6, "depth_m"),
    one("fcre", "Temp_C_mean", 9, "depth_m", -3),
    one("bvre", "Temp_C_mean", NA, NA),
    one("fcre", "Chla_ugL_mean", 1.6, "depth_m", 6),
    one("fcre", "Stale_mean", NA, NA, end = ref - 800, days = 100),
    one("fcre", "Short_mean", NA, NA, days = 10))
}

fast_settings <- function(...) modifyList(
  list(horizon = 10, n_members = 20, min_observations = 30, max_staleness_days = 400, train_days = NULL), list(...))
