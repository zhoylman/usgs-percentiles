#!/usr/bin/env Rscript

suppressPackageStartupMessages({
  library(tidyverse)
  library(sf)
  library(httr2)
  library(dataRetrieval)
  library(lubridate)
  library(glue)
})

# Source modules
source("R/stations.R")
source("R/history.R")
source("R/percentiles.R")

# Parse args
args <- commandArgs(trailingOnly = TRUE)
mode <- if (length(args) >= 1) args[1] else "update"
data_dir <- Sys.getenv("DATA_DIR", "/data")

if (!mode %in% c("init", "update")) {
  stop("Usage: Rscript R/main.R [init|update]\n  init   - pull historical data (one-time, resumable)\n  update - compute daily percentiles")
}

# Load CONUS boundaries
message("Loading CONUS state boundaries...")
states <- get_conus_states()

if (mode == "init") {
  message("=== INIT MODE: Pulling historical data ===")
  stations <- get_active_stations(states)
  pull_all_history(stations, data_dir)

} else if (mode == "update") {
  message("=== UPDATE MODE: Computing daily percentiles ===")
  message("Fetching current conditions...")
  stations <- get_active_stations(states)

  message(glue("Computing percentiles for {nrow(stations)} stations..."))
  result <- stations |>
    dplyr::mutate(
      percentile = purrr::map2_dbl(
        STAID, current_value,
        ~ compute_percentile(.x, .y, data_dir)
      ),
      time = format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
      fillColor = percentile_to_color(percentile)
    ) |>
    dplyr::mutate(value = percentile) |>
    dplyr::select(STAID, STANAME, time, value, fillColor)

  valid <- sum(!is.na(result$fillColor))
  message(glue("Computed percentiles for {valid} of {nrow(result)} stations."))

  # Write GeoJSON output
  out_path <- file.path(data_dir, "usgs_current_percentiles.geojson")
  result |>
    sf::st_write(out_path, delete_dsn = TRUE, quiet = TRUE)

  message(glue("Output written to {out_path}"))
}
