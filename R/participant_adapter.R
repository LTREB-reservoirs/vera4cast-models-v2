# Shared by the participants' models (model_code/ and R/<model>/, ported from
# LTREB-reservoirs/vera4cast_models): read the v2 targets in the shape the v1 code expects,
# read NOAA GEFS weather from dynamical.org in the shape of the v1 "stage" files, and turn a v1
# forecast into the v2 format and submit it. A participant script starts with
#
#   source("R/participant_adapter.R")
#
# and replaces its v1 reads (the daily-*-targets.csv.gz addresses, vera4castHelpers::noaa_stage*(),
# the flare/drivers/met/gefs-v12 buckets) and vera4castHelpers::submit() with the functions here.

suppressPackageStartupMessages({
  library(dplyr)
})
if (!exists("challenge_groups")) source("R/challenge.R")
if (!exists("write_forecast")) source("R/runner.R")

#' The forecast's reference date: REFERENCE_DATE in the environment (YYYY-MM-DD), else today (UTC)
reference_date <- function() {
  # A workflow input left blank arrives as an empty REFERENCE_DATE: that means today too.
  given <- Sys.getenv("REFERENCE_DATE")
  as.Date(if (nzchar(given)) given else format(Sys.time(), "%Y-%m-%d", tz = "UTC"))
}

#' The challenge's sites (site_id, latitude, longitude, ...)
vera_sites <- function() {
  readr::read_csv(challengetools::challenge_url("sites_url"), show_col_types = FALSE, progress = FALSE)
}

.targets_cache <- new.env()

#' The v2 targets of a target group as published (z and z_ref)
v2_targets <- function(group = c("Water", "Meteorology")) {
  group <- match.arg(group)
  if (is.null(.targets_cache[[group]])) {
    url <- Filter(function(g) g$name == group, challenge_groups())[[1]]$targets_url
    .targets_cache[[group]] <- challengetools::read_targets(url)
  }
  .targets_cache[[group]]
}

#' The v2 targets in the shape of a v1 targets file
#'
#' v1 had three files: in-situ (fcre and bvre), meteorology (fcre) and inflow (tubr), with
#' `depth_m`. Here `depth_m` is `z` for rows whose `z_ref` is `depth_m` and NA for rows with no
#' position. Rows measured as a height above the sediment (`z_ref = height_m`) have no v1 depth and
#' are left out; for the bottom of the water column use the `<variable>_deepest` series, and for the
#' surface `<variable>_shallowest`, which the v2 targets also contain (no position).
#'
#' @param kind `insitu`, `met` or `inflow`.
#' @return project_id, site_id, datetime, duration, depth_m, variable, observation.
v1_targets <- function(kind = c("insitu", "met", "inflow")) {
  kind <- match.arg(kind)
  t <- v2_targets(if (kind == "met") "Meteorology" else "Water")
  for (column in c("z", "z_ref")) if (!column %in% names(t)) t[[column]] <- NA
  t <- switch(kind,
              insitu = dplyr::filter(t, .data$site_id != "tubr"),
              inflow = dplyr::filter(t, .data$site_id == "tubr"),
              met = t)
  t |>
    dplyr::filter(is.na(.data$z_ref) | .data$z_ref == "depth_m") |>
    dplyr::transmute(project_id = "vera4cast", .data$site_id,
                     datetime = lubridate::as_datetime(.data$datetime), .data$duration,
                     depth_m = as.numeric(.data$z), .data$variable, .data$observation)
}

#' An EDI data portal address with the key, if there is one
#'
#' EDI (pasta.lternet.edu) refuses some anonymous downloads with "403". With the repository secret
#' EDI_ACCESS_KEY passed to the job (`secrets: [EDI_ACCESS_KEY]` in participants.yaml), the key is
#' added to the address, as the challenge's targets scripts do.
edi_url <- function(url) {
  key <- Sys.getenv("EDI_ACCESS_KEY")
  if (!nzchar(key)) return(url)
  paste0(url, if (grepl("[?]", url)) "&" else "?", "key=", key)
}

#' Read a CSV file from EDI, with the key if there is one, and say what to do when it is refused
read_edi_csv <- function(url, ...) {
  tryCatch(
    suppressWarnings(readr::read_csv(edi_url(url), show_col_types = FALSE, ...)),
    error = function(e) {
      stop("Could not read ", url, " from EDI (", conditionMessage(e), "). EDI may refuse it without a ",
           "key: set EDI_ACCESS_KEY (a repository secret, and `secrets: [EDI_ACCESS_KEY]` for the model in ",
           "participants.yaml).", call. = FALSE)
    })
}

# GEFS (dynamical.org) variables and their v1 "stage" names and units.
.gefs_variables <- tibble::tribble(
  ~gefs,                                          ~stage,                                         ~convert,
  "temperature_2m",                               "air_temperature",                              function(x) x + 273.15,   # degC -> K
  "relative_humidity_2m",                         "relative_humidity",                            function(x) x / 100,      # % -> proportion
  "precipitation_surface",                        "precipitation_flux",                           identity,                 # kg m-2 s-1
  "downward_short_wave_radiation_flux_surface",   "surface_downwelling_shortwave_flux_in_air",    identity,                 # W m-2
  "downward_long_wave_radiation_flux_surface",    "surface_downwelling_longwave_flux_in_air",     identity,                 # W m-2
  "wind_u_10m",                                   "eastward_wind",                                identity,                 # m s-1
  "wind_v_10m",                                   "northward_wind",                               identity,                 # m s-1
  "pressure_surface",                             "air_pressure",                                 identity                  # Pa
)

stage_long <- function(wide, members) {
  present <- .gefs_variables[.gefs_variables$gefs %in% names(wide), ]
  out <- lapply(seq_len(nrow(present)), function(i) {
    tibble::tibble(site_id = wide$site_id,
                   datetime = lubridate::as_datetime(as.Date(wide$date)),
                   parameter = if (members) as.integer(wide$ensemble_member) else 0L,
                   variable = present$stage[i],
                   prediction = present$convert[[i]](wide[[present$gefs[i]]]))
  })
  dplyr::bind_rows(out)
}

#' Past weather at sites, daily, like v1's noaa_stage3()
#'
#' From the NOAA GEFS analysis on dynamical.org (one value a day; v1's stage 3 was hourly, so
#' code that averaged it to days gets the same kind of value). Variables and units as in the v1
#' stage files: air_temperature (K), relative_humidity (0-1), precipitation_flux (kg m-2 s-1),
#' surface_downwelling_shortwave_flux_in_air and _longwave_ (W m-2), eastward_wind and
#' northward_wind (m s-1), air_pressure (Pa).
#'
#' @param site_ids Site ids from the challenge's site list.
#' @param end The last day (default: the day before the reference date).
#' @param days Days back from `end`.
#' @return site_id, datetime (UTC midnight), parameter (0), variable, prediction.
weather_past <- function(site_ids, end = reference_date() - 1, days = 365 * 3) {
  sites <- dplyr::filter(vera_sites(), .data$site_id %in% site_ids)
  wide <- challengetools::weather_history(sites, as.Date(end), days = days,
                                           variables = .gefs_variables$gefs)
  stage_long(wide, members = FALSE)
}

#' The weather forecast at sites, daily, like v1's noaa_stage2()
#'
#' The 31 members of the NOAA GEFS 35-day forecast on dynamical.org, from the run of the day before
#' the reference date (the newest complete one; see the example submission). Only days after the
#' reference date are kept. Same variables and units as [weather_past()].
#'
#' @return site_id, reference_datetime, datetime, parameter (member 0-30), variable, prediction;
#'   NULL when the run is not complete yet.
weather_future <- function(site_ids, reference = reference_date(), horizon = 35,
                           include_reference = FALSE) {
  sites <- dplyr::filter(vera_sites(), .data$site_id %in% site_ids)
  wide <- tryCatch(
    challengetools::weather_forecast(sites, as.Date(reference) - 1, horizon = horizon + 1,
                                     variables = .gefs_variables$gefs, max_back = 0),
    challengetools_not_ready = function(e) NULL)
  if (is.null(wide)) return(NULL)
  stage_long(wide, members = TRUE) |>
    dplyr::filter(as.Date(.data$datetime) > as.Date(reference) |
                    (include_reference & as.Date(.data$datetime) == as.Date(reference))) |>
    dplyr::mutate(reference_datetime = lubridate::as_datetime(as.Date(reference)), .after = "site_id")
}

#' A v1 forecast in the v2 format
#'
#' `depth_m` becomes the position `z` with `z_ref = depth_m` (NA stays no position). A depth the
#' v2 targets do not have is dropped by the challenge with a warning; forecast `_shallowest` or
#' `_deepest` variables (no position) for the surface and bottom instead.
to_v2_forecast <- function(fc) {
  fc <- dplyr::ungroup(tibble::as_tibble(fc))
  depth <- if ("depth_m" %in% names(fc)) as.numeric(fc$depth_m) else rep(NA_real_, nrow(fc))
  if ("z" %in% names(fc)) depth <- dplyr::coalesce(as.numeric(fc$z), depth)
  z_ref <- if ("z_ref" %in% names(fc)) as.character(fc$z_ref) else rep(NA_character_, nrow(fc))
  z_ref <- ifelse(is.na(depth), NA_character_, dplyr::coalesce(z_ref, "depth_m"))
  tibble::tibble(
    project_id = "vera4cast",
    model_id = as.character(fc$model_id),
    reference_datetime = lubridate::as_datetime(as.Date(fc$reference_datetime)),
    datetime = lubridate::as_datetime(as.Date(fc$datetime)),
    duration = if ("duration" %in% names(fc)) as.character(fc$duration) else "P1D",
    site_id = as.character(fc$site_id),
    z = depth,
    z_ref = z_ref,
    variable = as.character(fc$variable),
    family = as.character(fc$family),
    parameter = as.character(fc$parameter),
    prediction = as.numeric(fc$prediction)
  ) |>
    dplyr::filter(is.finite(.data$prediction))
}

#' Convert, check and upload a participant's forecast (one family per file; DRY_RUN=true checks only)
#'
#' @param fc The forecast, v1 (depth_m) or v2 (z, z_ref) columns. One model and reference date.
#' @return The files written, invisibly.
submit_v2 <- function(fc) {
  table <- to_v2_forecast(fc)
  if (nrow(table) == 0) stop("The forecast has no rows to submit.", call. = FALSE)
  model_id <- unique(table$model_id)
  reference <- unique(as.Date(table$reference_datetime))
  if (length(model_id) != 1 || length(reference) != 1) {
    stop("A forecast file holds one model and one reference date.", call. = FALSE)
  }
  paths <- write_forecast(table, model_id, reference)
  for (path in paths) submit_file(path)
  invisible(paths)
}
