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
  } else {
    by_day <- dplyr::summarise(rows, prob = mean(.data$prediction > threshold), .by = "datetime")
    prob <- by_day$prob
    datetime <- by_day$datetime
  }
  tibble::tibble(datetime = datetime, family = "bernoulli", parameter = "prob", prediction = prob)
}
