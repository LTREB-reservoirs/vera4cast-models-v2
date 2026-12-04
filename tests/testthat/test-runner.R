ref <- as.Date("2026-06-01")
# The engine's parse_submission_filename(): <theme>-<YYYY-MM-DD>-<model_id>.<extension>
parse_name <- function(file) {
  m <- regmatches(file, regexec("^([^-]+)-([0-9]{4}-[0-9]{2}-[0-9]{2})-(.+)\\.(csv\\.gz|csv|nc|parquet)$", file))[[1]]
  list(theme = m[2], date = m[3], model_id = m[4])
}
variables <- tibble(variable = c("Temp_C_mean", "Chla_ugL_mean", "Bloom_binary_mean"),
                    duration = "P1D", max_horizon = 35)
binary <- list(Bloom_binary_mean = list(from = "Chla_ugL_mean", threshold = 20))

test_that("the binary variable follows the continuous one's position", {
  configured <- c("Chla_ugL_mean", "Bloom_binary_mean", "Chla_ugL_mean_shallowest", "Bloom_binary_mean_shallowest")
  expect_equal(binary_variable("Chla_ugL_mean", binary, configured)$variable, "Bloom_binary_mean")
  expect_equal(binary_variable("Chla_ugL_mean_shallowest", binary, configured)$variable, "Bloom_binary_mean_shallowest")
  expect_null(binary_variable("Chla_ugL_mean_deepest", binary, configured))   # not configured
  expect_null(binary_variable("Temp_C_mean", binary, configured))
})

test_that("a normal forecast becomes a probability of exceeding the threshold", {
  rows <- normal_rows(ref + 1:2, c(20, 30), c(5, 5))
  out <- to_binary_rows(rows, 20)
  expect_equal(out$family, rep("bernoulli", 2))
  expect_equal(out$parameter, rep("prob", 2))
  expect_equal(out$prediction[1], 0.5)
  expect_gt(out$prediction[2], 0.95)
})

test_that("an ensemble becomes the share of members above the threshold", {
  draws <- rbind(c(10, 25, 30, 15), c(1, 2, 3, 4))
  out <- to_binary_rows(ensemble_rows(ref + 1:2, draws), 20)
  expect_equal(out$prediction, c(0.5, 0))
})

test_that("a quantile forecast becomes the chance of exceeding the threshold", {
  levels <- seq(0.1, 0.9, by = 0.1)
  q <- rbind(qnorm(levels, 20, 5), qnorm(levels, 30, 5), qnorm(levels, 12, 2))
  rows <- quantile_rows(ref + 1:3, levels, q)
  out <- to_binary_rows(rows, 20)
  expect_equal(out$family, rep("bernoulli", 3))
  expect_equal(out$prediction[1], 0.5)                                  # at the median
  expect_equal(out$prediction[2], pnorm(20, 30, 5, lower.tail = FALSE))  # in the normal tail
  expect_equal(out$prediction[3], pnorm(20, 12, 2, lower.tail = FALSE))
  # Between levels the CDF is linear; at equal values it jumps.
  expect_equal(quantile_cdf(c(0.25, 0.75), c(1, 3), 1.5), 0.375)
  expect_equal(quantile_cdf(c(0.1, 0.3, 0.5, 0.9), c(1, 2, 2, 3), 2), 0.5)
  expect_equal(quantile_cdf(c(0.1, 0.5, 0.9), c(1, 2, 2), 2), 1)        # no spread above
  expect_equal(quantile_cdf(c(0.1, 0.5, 0.9), c(1, 1, 2), 0.5), 0)       # no spread below
})

test_that("a binary variable is made only from its continuous one, never from its own series", {
  expect_setequal(made_by_conversion(binary),
                  c("Bloom_binary_mean", "Bloom_binary_mean_shallowest", "Bloom_binary_mean_deepest"))
  tg <- synthetic_targets(ref)
  bloom <- dplyr::filter(tg, variable == "Chla_ugL_mean") |>
    dplyr::mutate(variable = "Bloom_binary_mean", observation = as.numeric(observation > 20))
  series <- daily_series(dplyr::bind_rows(tg, bloom), variables, ref)
  expect_true("Bloom_binary_mean" %in% vapply(series, `[[`, "", "variable"))   # in the targets
  made <- forecast_series("monthly_mean", model_monthly_mean, series, fast_settings(), ref, binary,
                          variables$variable)
  bloom_rows <- made$rows[made$rows$variable == "Bloom_binary_mean", ]
  expect_equal(unique(bloom_rows$family), "bernoulli")   # only the conversion of chlorophyll
  expect_equal(nrow(bloom_rows), 10)
})

test_that("forecast_series forecasts each series, adds the binary variable and survives a failure", {
  tg <- synthetic_targets(ref)
  series <- daily_series(tg, variables, ref)
  configured <- variables$variable
  made <- forecast_series("monthly_mean", model_monthly_mean, series, fast_settings(), ref, binary, configured)
  expect_equal(made$failed, 0L)
  expect_setequal(unique(made$rows$variable), c("Temp_C_mean", "Chla_ugL_mean", "Bloom_binary_mean"))
  bloom <- filter(made$rows, variable == "Bloom_binary_mean")
  expect_equal(unique(bloom$family), "bernoulli")
  expect_equal(unique(bloom$z), 1.6)

  flaky <- function(obs, ...) if (nrow(obs) > 0 && mean(obs$observation) > 18) stop("boom") else model_monthly_mean(obs, ...)
  expect_message(failed <- forecast_series("flaky", flaky, series, fast_settings(), ref), "boom")
  expect_gt(failed$failed, 0)
  expect_gt(nrow(failed$rows), 0)
})

test_that("the horizon is the variable's own when it is shorter", {
  tg <- synthetic_targets(ref)
  short <- variables; short$max_horizon <- 3
  series <- daily_series(tg, short, ref)
  made <- forecast_series("m", model_monthly_mean, series, fast_settings(horizon = 10), ref)
  expect_equal(as.numeric(max(made$rows$datetime) - ref), 3)
})

test_that("the forecast table has the challenge's columns and no z_ref without z", {
  rows <- bind_rows(
    mutate(normal_rows(ref + 1, 1, 1), site_id = "fcre", variable = "Temp_C_mean", z = 1.6, z_ref = "depth_m"),
    mutate(normal_rows(ref + 1, 1, 1), site_id = "bvre", variable = "Temp_C_mean", z = NA_real_, z_ref = "depth_m"))
  table <- forecast_table(rows, "ETS", ref, "vera4cast")
  expect_named(table, c("project_id", "model_id", "reference_datetime", "datetime", "duration", "site_id",
                        "z", "z_ref", "variable", "family", "parameter", "prediction"))
  expect_equal(table$z_ref, c("depth_m", "depth_m", NA, NA))
  expect_equal(unique(table$reference_datetime), as.POSIXct("2026-06-01", tz = "UTC"))
  expect_equal(unique(table$datetime), as.POSIXct("2026-06-02", tz = "UTC"))
  expect_equal(unique(table$model_id), "ETS")
})

test_that("a forecast file is parquet named for the model, the date and the shard", {
  skip_if_not_installed("nanoparquet")
  rows <- mutate(normal_rows(ref + 1, 1, 1), site_id = "fcre", variable = "x", z = NA_real_, z_ref = NA_character_)
  dir <- withr::local_tempdir()
  path <- write_forecast(forecast_table(rows, "ETS", ref, "p"), "ETS", ref, 2, dir)
  expect_equal(basename(path), "normal_s2-2026-06-01-ETS.parquet")
  back <- nanoparquet::read_parquet(path)
  expect_equal(nrow(back), 2)
  expect_true(inherits(back$datetime, "POSIXct"))
})

test_that("a model with binary variables writes one file per family", {
  skip_if_not_installed("nanoparquet")
  normal <- mutate(normal_rows(ref + 1, 1, 1), site_id = "fcre", variable = "Chla", z = NA_real_, z_ref = NA_character_)
  bern <- mutate(to_binary_rows(normal, 0), site_id = "fcre", variable = "Bloom", z = NA_real_, z_ref = NA_character_)
  dir <- withr::local_tempdir()
  paths <- write_forecast(forecast_table(bind_rows(normal, bern), "ETS", ref, "p"), "ETS", ref, NULL, dir)
  expect_setequal(basename(paths), c("normal-2026-06-01-ETS.parquet", "bernoulli-2026-06-01-ETS.parquet"))
  expect_true(all(vapply(paths, function(p) length(unique(nanoparquet::read_parquet(p)$family)), 1L) == 1))
})

test_that("shards split the series evenly and together make all of them", {
  series <- as.list(1:10)
  parts <- lapply(1:3, function(i) unlist(shard_of(series, i, 3)))
  expect_setequal(unlist(parts), 1:10)
  expect_equal(length(unique(unlist(parts))), 10)
  expect_equal(unlist(shard_of(series, 1, 1)), 1:10)
})

test_that("a model already processed is recognised from the published results, and failures mean no", {
  dir <- withr::local_tempdir()
  utils::write.csv(data.frame(file = c("normal-2026-06-01-ETS.parquet", "normal-2026-06-02-ETS.parquet"),
                              status = c("processed", "invalid")), file.path(dir, "ETS.csv"), row.names = FALSE)
  expect_true(already_processed("ETS", "2026-06-01", dir))
  expect_false(already_processed("ETS", "2026-06-02", dir))   # not processed
  expect_false(already_processed("ETS", "2026-06-05", dir))
  expect_false(already_processed("nothing", "2026-06-01", dir))
})

test_that("the file names follow the bucket route's pattern, so the challenge reads the model from them", {
  skip_if_not_installed("nanoparquet")
  rows <- mutate(normal_rows(ref + 1, 1, 1), site_id = "fcre", variable = "x", z = NA_real_, z_ref = NA_character_)
  dir <- withr::local_tempdir()
  for (id in c("ETS", "monthly_mean", "persistence_constantSD", "ecmwf_seasonal_seamless")) {
    path <- write_forecast(forecast_table(rows, id, ref, "p"), id, ref, 3, dir)
    parsed <- parse_name(basename(path))
    expect_equal(parsed$model_id, id)
    expect_equal(parsed$date, "2026-06-01")
  }
})
