# Binary variables from a continuous forecast (v1's convert2binary.R): the chance that the
# continuous variable is above a threshold, as a Bernoulli forecast (`prob`) at the same site and
# position. Which binary variables exist, and from what, is `binary:` in models.yaml; a binary
# variable the challenge does not configure is not made.

POSITION_SUFFIXES <- c("", "_shallowest", "_deepest")

# The binary variable made from `variable`, or NULL: Chla_ugL_mean_deepest -> Bloom_binary_mean_deepest.
binary_variable <- function(variable, binary, configured) {
  for (name in names(binary)) {
    for (suffix in POSITION_SUFFIXES) {
      if (variable == paste0(binary[[name]]$from, suffix) && paste0(name, suffix) %in% configured) {
        return(list(variable = paste0(name, suffix), threshold = binary[[name]]$threshold))
      }
    }
  }
  NULL
}

#' The variables made from another one (`binary:` of models.yaml, with each position suffix): they are
#' never forecast from their own 0/1 series, only converted from the continuous forecast.
made_by_conversion <- function(binary) {
  as.vector(outer(names(binary), POSITION_SUFFIXES, paste0))
}

#' Convert one series' forecast to its binary variable
#'
#' @param rows The forecast rows of one series (`datetime`, `family`, `parameter`, `prediction`).
#' @param threshold The value the continuous variable must exceed.
to_binary_rows <- function(rows, threshold) {
  if (is.null(rows) || nrow(rows) == 0) return(NULL)
  family <- rows$family[1]
  if (family == "normal") {
    wide <- tidyr::pivot_wider(rows[c("datetime", "parameter", "prediction")],
                               names_from = "parameter", values_from = "prediction")
    prob <- stats::pnorm(threshold, mean = wide$mu, sd = wide$sigma, lower.tail = FALSE)
    datetime <- wide$datetime
  } else if (family == "quantile") {
    by_day <- dplyr::summarise(
      rows, prob = 1 - quantile_cdf(as.numeric(.data$parameter), .data$prediction, threshold),
      .by = "datetime")
    prob <- by_day$prob
    datetime <- by_day$datetime
  } else {
    by_day <- dplyr::summarise(rows, prob = mean(.data$prediction > threshold), .by = "datetime")
    prob <- by_day$prob
    datetime <- by_day$datetime
  }
  tibble::tibble(datetime = datetime, family = "bernoulli", parameter = "prob", prediction = prob)
}

#' The chance that a quantile forecast is at or below `x`
#'
#' The distribution score4cast scores a quantile forecast with: linear between the levels, and
#' beyond the outermost level on each side the normal through the two outermost levels on that side.
#'
#' @param levels,values The forecast's levels and its value at each (values not decreasing).
quantile_cdf <- function(levels, values, x) {
  o <- order(levels)
  t <- levels[o]
  q <- values[o]
  k <- length(t)
  tail_cdf <- function(i, j) {
    # The normal through levels i and j, at x (all its mass at q[i] if they have the same value).
    slope <- (q[j] - q[i]) / (stats::qnorm(t[j]) - stats::qnorm(t[i]))
    if (slope <= 0) return(if (x < q[i]) 0 else 1)
    stats::pnorm(stats::qnorm(t[i]) + (x - q[i]) / slope)
  }
  if (x < q[1]) return(tail_cdf(1, 2))
  if (x >= q[k]) return(max(t[k], tail_cdf(k, k - 1)))
  # Between levels; where several levels share a value, the CDF jumps to the highest of them.
  stats::approx(q, t, xout = x, ties = max)$y
}
