#!/usr/bin/env Rscript

suppressPackageStartupMessages({
  library(tidyverse)
  library(sf)
  library(httr2)
  library(dataRetrieval)
  library(lubridate)
  library(glue)
  library(jsonlite)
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

  # Read the reference time from the HHP KGML v2 streamflow ops pipeline
  # (mounted read-only from huc10-current-percentiles_latest.json; see run.sh)
  kgml_path <- Sys.getenv("KGML_LATEST_PATH", "/data/kgml_latest.json")
  ref_time <- tryCatch({
    jsonlite::fromJSON(kgml_path)$target_date
  }, error = function(e) {
    message(glue("Warning: could not read {kgml_path}, using yesterday's date"))
    as.character(Sys.Date() - 1)
  })

  result <- stations |>
    dplyr::mutate(
      percentile = purrr::map2_dbl(
        STAID, current_value,
        ~ compute_percentile(.x, .y, data_dir)
      ),
      fillColor = percentile_to_color(percentile),
      value = percentile
    )

  valid <- sum(!is.na(result$fillColor))
  message(glue("Computed percentiles for {valid} of {nrow(result)} stations."))

  # File 1: aligned to ML pipeline time step
  out_path <- file.path(data_dir, "usgs_current_percentiles.geojson")
  result |>
    dplyr::mutate(time = ref_time) |>
    dplyr::select(STAID, STANAME, time, value, fillColor) |>
    sf::st_write(out_path, delete_dsn = TRUE, quiet = TRUE)
  message(glue("Output written to {out_path} (time: {ref_time})"))

  # File 2: realtime with today's date
  realtime_path <- file.path(data_dir, "usgs_current_realtime_percentiles.geojson")
  result |>
    dplyr::mutate(time = as.character(Sys.Date())) |>
    dplyr::select(STAID, STANAME, time, value, fillColor) |>
    sf::st_write(realtime_path, delete_dsn = TRUE, quiet = TRUE)
  message(glue("Output written to {realtime_path} (time: {Sys.Date()})"))
}
