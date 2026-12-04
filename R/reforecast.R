# Reforecasts: the statistical models run for the past dates (reference dates) of one of the challenge's
# reforecast sets (the `reforecasts` block of its configuration), each on the targets the challenge
# published as known at that reference date, its `train` file, never the real-time targets. The forecasts go
# to the submissions bucket under reforecasts/<set id>/ (`challenge submit --reforecast`), where the
# challenge scores them on the set's eval files and shows them on its Reforecasts page.

#' Stop at once if the installed challengetools predates reforecasts (before v0.2.0-rc.6)
check_reforecast_tools <- function() {
  if (!exists("reforecast_get", envir = asNamespace("challengetools"), inherits = FALSE)) {
    stop("This challengetools (", as.character(utils::packageVersion("challengetools")), ") predates ",
         "reforecasts: set ENGINE_REF in the Dockerfile to v0.2.0-rc.6 or later and rebuild the image ",
         "(the image workflow).", call. = FALSE)
  }
  invisible(TRUE)
}

#' One of the challenge's reforecast sets
#'
#' @param id The set's id.
#' @param settings_path challenge.yaml.
#' @return A list: `id`, `group`, `variables` (NULL: the group's), `sites` (NULL: all), `reference_dates`
#'   (Dates) and `horizon` (NULL: the variables').
reforecast_spec <- function(id, settings_path = "challenge.yaml") {
  settings <- challengetools::challenge_settings(settings_path)
  config <- challengetools:::challenge_config(settings$config)
  found <- Filter(function(e) identical(e$id, id), config$reforecasts %||% list())
  if (length(found) == 0) {
    known <- vapply(config$reforecasts %||% list(), function(e) as.character(e$id), "")
    stop("The challenge has no reforecast set '", id, "' (its sets: ",
         if (length(known)) toString(known) else "none", ").", call. = FALSE)
  }
  e <- found[[1]]
  list(id = id, group = e$group %||% names(config$target_groups)[1],
       variables = if (!is.null(e$variables)) as.character(unlist(e$variables)),
       sites = if (!is.null(e$sites)) as.character(unlist(e$sites)),
       reference_dates = reforecast_reference_dates(e$reference_dates), horizon = e$horizon)
}

#' The reference dates of a set: a list of dates, or `from`, `to` and `every` (as the challenge reads them)
reforecast_reference_dates <- function(dates) {
  if (is.list(dates) && !is.null(dates$from)) {
    every <- dates$every %||% "P7D"
    m <- regmatches(every, regexec("^P(?:([0-9]+)W)?(?:([0-9]+)D)?$", every))[[1]]
    if (length(m) == 0) stop("`every` must be whole days or weeks, such as P7D: ", every, call. = FALSE)
    n <- suppressWarnings(as.numeric(m[-1]))
    step <- sum(c(7, 1) * ifelse(is.na(n), 0, n))
    return(seq(as.Date(dates$from), as.Date(dates$to), by = step))
  }
  sort(unique(as.Date(as.character(unlist(dates)))))
}

#' The reference dates this job forecasts: those asked for (or all), then its share of them
#'
#' @param reference dates All of the set's reference dates.
#' @param wanted Reference dates to forecast (a comma-separated string, or NULL for all).
#' @param chunk `"i/n"`: this job's share of them (every n-th reference date from the i-th).
reforecast_job_reference_dates <- function(reference_dates, wanted = NULL, chunk = "1/1") {
  if (!is.null(wanted) && nzchar(wanted)) {
    asked <- as.Date(trimws(strsplit(wanted, ",")[[1]]))
    unknown <- asked[!asked %in% reference_dates]
    if (length(unknown) > 0) stop("Not reference dates of the set: ", toString(unknown), call. = FALSE)
    reference_dates <- asked
  }
  n <- as.integer(sub(".*/", "", chunk))
  i <- as.integer(sub("/.*", "", chunk))
  reference_dates[(seq_along(reference_dates) - 1L) %% n == (i - 1L)]
}

#' The targets known at a reference date: the set's `train` file, as the challenge published it
#'
#' @return A tibble in the targets' shape (`site_id`, `datetime`, `variable`, `z`, `z_ref`, ...).
reforecast_train <- function(id, reference_date, out = tempfile("reforecast")) {
  files <- challengetools::reforecast_get(id, reference_date, out = out)
  if (is.null(files$train)) stop("The set ", id, " has no train file for ", reference_date, " (not built?).",
                                 call. = FALSE)
  files$train
}

#' Whether the challenge has already processed this model's reforecast of a reference date
already_reforecast <- function(model_id, id, reference_date, results_url = NULL) {
  results_url <- results_url %||% tryCatch(challengetools::challenge_url("results_url"),
                                           error = function(e) NULL)
  if (is.null(results_url)) return(FALSE)
  results <- tryCatch(utils::read.csv(paste0(results_url, "/", model_id, ".csv"),
                                      stringsAsFactors = FALSE),
                      error = function(e) NULL, warning = function(w) NULL)
  if (is.null(results) || !all(c("file", "status") %in% names(results))) return(FALSE)
  pattern <- paste0("^reforecasts/", id, "/.*-", as.Date(reference_date), "-", model_id, "\\.parquet$")
  any(results$status == "processed" & grepl(pattern, results$file))
}
