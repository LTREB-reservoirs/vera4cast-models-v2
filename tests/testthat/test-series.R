ref <- as.Date("2026-06-01")
variables <- tibble(variable = c("Temp_C_mean", "Chla_ugL_mean", "Stale_mean", "Short_mean"),
                    duration = "P1D", max_horizon = 35)

test_that("series are made per site, variable and position, from what was known before the date", {
  series <- daily_series(synthetic_targets(ref), variables, ref)
  keys <- vapply(series, function(s) paste(s$variable, s$site_id, s$z), "")
  expect_setequal(keys, c("Chla_ugL_mean fcre 1.6", "Temp_C_mean bvre NA", "Temp_C_mean fcre 1.6",
                          "Temp_C_mean fcre 9"))
  s <- series[[which(keys == "Temp_C_mean fcre 9")]]
  expect_equal(s$z_ref, "depth_m")
  expect_equal(s$max_horizon, 35)
  expect_true(all(s$obs$datetime < ref))
  expect_false(is.unsorted(s$obs$datetime))
  # An earlier date sees less.
  early <- daily_series(synthetic_targets(ref), variables, ref - 100)
  expect_true(all(vapply(early, function(s) max(s$obs$datetime) < ref - 100, TRUE)))
})

test_that("the training window and the observation limits apply", {
  tg <- synthetic_targets(ref)
  windowed <- daily_series(tg, variables, ref, train_days = 60)
  expect_true(all(vapply(windowed, function(s) min(s$obs$datetime) >= ref - 60, TRUE)))
  expect_length(daily_series(tg, variables, ref, min_observations = 1000), 0)
  # Several rows on a day are averaged.
  twice <- bind_rows(tg, mutate(tg, observation = observation + 2))
  a <- daily_series(tg, variables, ref)[[1]]$obs$observation
  b <- daily_series(twice, variables, ref)[[1]]$obs$observation
  expect_equal(b, a + 1)
})

test_that("targets without position columns are series without positions", {
  tg <- synthetic_targets(ref) |> filter(site_id == "bvre") |> select(-z, -z_ref)
  series <- daily_series(tg, variables, ref)
  expect_length(series, 1)
  expect_true(is.na(series[[1]]$z) && is.na(series[[1]]$z_ref))
})
