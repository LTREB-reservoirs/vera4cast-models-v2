# What the challenge forecasts, read from its configuration through challengetools: the target
# groups, their variables and horizons, where each group's targets are, and the position columns.
# Nothing about variables or sites is written in this repository.

`%||%` <- function(a, b) if (is.null(a)) b else a

#' The run settings of this repository (models.yaml)
run_settings <- function(path = "models.yaml") {
  s <- yaml::read_yaml(path)
  s$defaults <- modifyList(list(horizon = 35, n_members = 100, min_observations = 30,
                                max_staleness_days = 400, train_days = NULL), s$defaults %||% list())
  s
}

#' The settings of one model: the defaults, then its own
model_settings <- function(settings, model_id) {
  own <- settings$models[[model_id]] %||% settings$drivers[[model_id]]
  if (is.null(own)) stop("Unknown model '", model_id, "': see models.yaml.", call. = FALSE)
  modifyList(settings$defaults, own)
}

#' Every model id this repository runs
all_model_ids <- function(settings = run_settings()) c(names(settings$models), names(settings$drivers))

#' The challenge's target groups
#'
#' A list with one entry per group: `name`, `targets_url`, and `variables`, a tibble of the
#' group's variables with `variable`, `duration` and `max_horizon`. Only daily variables are
#' returned: the models forecast `P1D`.
#'
#' @param settings_path challenge.yaml.
challenge_groups <- function(settings_path = "challenge.yaml") {
  settings <- challengetools::challenge_settings(settings_path)
  config <- challengetools:::challenge_config(settings$config)
  groups <- challengetools:::config_groups(config)
  lapply(names(groups), function(name) {
    g <- groups[[name]]
    one <- tempfile(fileext = ".yaml")
    yaml::write_yaml(list(project_id = settings$project_id, config = settings$config,
                          group = name), one)
    vars <- g$group_vars
    variables <- tibble::tibble(
      variable = names(vars),
      duration = vapply(vars, function(v) as.character(v$duration %||% "P1D"), ""),
      max_horizon = vapply(vars, function(v) as.numeric(v$max_horizon %||% NA), 0))
    list(name = name,
         targets_url = challengetools::challenge_url("targets_url", path = one),
         variables = variables[variables$duration == "P1D", ])
  })
}

#' The groups' variables as one table, with the group
configured_variables <- function(groups) {
  dplyr::bind_rows(lapply(groups, function(g) dplyr::mutate(g$variables, group = g$name)))
}
