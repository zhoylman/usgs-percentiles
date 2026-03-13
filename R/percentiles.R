#' Compute empirical percentile for a station's current value
#'
#' Compares current_value against historical values for the same
#' day-of-year (+/- 7 days) from the cached RDS file.
#'
#' @param staid Station ID
#' @param current_value Current discharge value (cfs)
#' @param data_dir Path to data directory
#' @return Percentile (0-100) or NA
compute_percentile <- function(staid, current_value, data_dir) {
  path <- file.path(data_dir, "history", paste0(staid, ".rds"))
  if (!file.exists(path) || is.na(current_value)) return(NA_real_)

  hist <- readRDS(path)
  doy <- lubridate::yday(Sys.Date())

  # +/- 7 day window around today's day-of-year
  # Use absolute day difference to handle year boundaries correctly
  hist_vals <- hist |>
    dplyr::mutate(hist_doy = lubridate::yday(date)) |>
    dplyr::filter(
      pmin(abs(hist_doy - doy), 365 - abs(hist_doy - doy)) <= 7,
      !is.na(val)
    ) |>
    dplyr::pull(val)

  if (length(hist_vals) < 10) return(NA_real_)

  round(mean(current_value >= hist_vals) * 100, 1)
}
