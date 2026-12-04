test_that("a set's reference dates come from a list or a rule, and a job takes its share", {
  expect_equal(reforecast_reference_dates(list("2024-01-08", "2024-01-01")), as.Date(c("2024-01-01", "2024-01-08")))
  rule <- reforecast_reference_dates(list(from = "2024-01-07", to = "2024-12-29", every = "P7D"))
  expect_length(rule, 52)
  expect_equal(reforecast_reference_dates(list(from = "2024-01-01", to = "2024-01-29", every = "P2W")),
               as.Date(c("2024-01-01", "2024-01-15", "2024-01-29")))
  # Four jobs share the 52 reference dates, each reference date once.
  shares <- lapply(1:4, function(i) reforecast_job_reference_dates(rule, chunk = paste0(i, "/4")))
  expect_equal(sort(do.call(c, shares)), rule)
  expect_equal(lengths(shares), rep(13, 4))
  expect_equal(reforecast_job_reference_dates(rule, "2024-07-07,2024-07-14"), as.Date(c("2024-07-07", "2024-07-14")))
  expect_error(reforecast_job_reference_dates(rule, "2024-07-08"), "Not reference dates")
})

test_that("a set is read from the challenge's configuration", {
  dir <- withr::local_tempdir()
  writeLines(c("project_id: vera4cast", "target_groups:", "  Water:", "    group_vars:",
               "      Temp_C_mean: {duration: P1D, max_horizon: 35}",
               "reforecasts:", "  - id: s1", "    group: Water", "    variables: [Temp_C_mean]",
               "    reference_dates: {from: 2024-01-07, to: 2024-02-04, every: P7D}", "    horizon: 21"),
             file.path(dir, "config.yaml"))
  yaml::write_yaml(list(project_id = "vera4cast", config = file.path(dir, "config.yaml")),
                   file.path(dir, "challenge.yaml"))
  spec <- reforecast_spec("s1", file.path(dir, "challenge.yaml"))
  expect_equal(spec$group, "Water")
  expect_equal(spec$variables, "Temp_C_mean")
  expect_length(spec$reference_dates, 5)
  expect_equal(spec$horizon, 21)
  expect_error(reforecast_spec("nope", file.path(dir, "challenge.yaml")), "no reforecast set 'nope'")
})

test_that("a model forecasts a reference date from the targets known then only", {
  ref <- as.Date("2026-06-01")
  train <- synthetic_targets(ref)
  vars <- tibble(variable = "Temp_C_mean", duration = "P1D", max_horizon = 35)
  series <- daily_series(train, vars, ref)
  made <- forecast_series("monthly_mean", statistical_models$monthly_mean, series, fast_settings(), ref)
  expect_gt(nrow(made$rows), 0)
  expect_true(all(as.Date(made$rows$datetime) > ref))
})

test_that("a processed reforecast is found in the published results", {
  dir <- withr::local_tempdir()
  write.csv(data.frame(file = c("reforecasts/s1/normal-2024-07-07-ETS.parquet", "normal-2024-07-14-ETS.parquet"),
                       status = "processed"), file.path(dir, "ETS.csv"), row.names = FALSE)
  expect_true(already_reforecast("ETS", "s1", as.Date("2024-07-07"), results_url = dir))
  expect_false(already_reforecast("ETS", "s1", as.Date("2024-07-14"), results_url = dir))   # real time
  expect_false(already_reforecast("ETS", "s2", as.Date("2024-07-07"), results_url = dir))
})
