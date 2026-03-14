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

#' Map percentile values to fill colors
#'
#' Uses the same color ramp and bins as the old mt-climate-office/usgs-discharge package.
#' Bins: 0-2-5-10-20-30-70-80-90-95-98-100
#' Colors: dark red (low) -> white (normal) -> dark blue (high)
#'
#' @param percentile Numeric vector of percentile values (0-100)
#' @return Character vector of hex color strings (NA -> "#7f7f7f")
percentile_to_color <- function(percentile) {
  breaks <- c(0, 2, 5, 10, 20, 30, 70, 80, 90, 95, 98, 100)
  colors <- c(
    "#730000",  # 0-2
    "#E60000",  # 2-5
    "#FFAA00",  # 5-10
    "#FCD37F",  # 10-20
    "#FFFF00",  # 20-30
    "#FFFFFF",  # 30-70
    "#82FCF9",  # 70-80
    "#32E1FA",  # 80-90
    "#325CFE",  # 90-95
    "#4030E3",  # 95-98
    "#303B83"   # 98-100
  )

  idx <- findInterval(percentile, breaks, rightmost.closed = TRUE)
  idx[idx == 0] <- NA
  result <- colors[idx]
  result[is.na(percentile)] <- "#7f7f7f"
  result
}
