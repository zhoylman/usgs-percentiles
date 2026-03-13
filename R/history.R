#' Fetch 31-year daily discharge history for one station
#'
#' @param staid Station ID (e.g., "USGS-01234567")
#' @return tibble with columns date, val, qualcode; or NULL on error/empty
get_discharge_history <- function(staid) {
  end_date <- lubridate::as_date(Sys.time()) - 1
  start_date <- end_date - lubridate::years(31)

  dat <- tryCatch({
    dataRetrieval::read_waterdata_daily(
      monitoring_location_id = staid,
      parameter_code = "00060",
      statistic_id = "00003",
      time = c(as.character(start_date), as.character(end_date))
    )
  }, error = function(e) {
    message(glue::glue("  Error fetching {staid}: {e$message}"))
    tibble::tibble()
  })

  if (nrow(dat) == 0) return(NULL)

  tibble::tibble(
    date = dat$time,
    val = as.numeric(dat$value),
    qualcode = dat$approval_status
  )
}

#' Pull and cache discharge history for all stations
#'
#' Skips stations that already have an RDS file in data_dir/history/.
#' Sequential with 1s delay between requests. Retries failed stations
#' with exponential backoff (2s, 4s, 8s...) up to 5 attempts before skipping.
#'
#' @param stations sf tibble with STAID column
#' @param data_dir Path to data directory (e.g., "/data")
pull_all_history <- function(stations, data_dir) {
  history_dir <- file.path(data_dir, "history")
  dir.create(history_dir, showWarnings = FALSE, recursive = TRUE)

  # Find stations not yet downloaded
  done <- tools::file_path_sans_ext(list.files(history_dir, pattern = "\\.rds$"))
  todo <- stations |> dplyr::filter(!STAID %in% done)

  message(glue::glue(
    "{nrow(todo)} stations remaining of {nrow(stations)} total"
  ))

  if (nrow(todo) == 0) {
    message("All stations already downloaded.")
    return(invisible(NULL))
  }

  for (i in seq_len(nrow(todo))) {
    staid <- todo$STAID[i]
    message(glue::glue("[{i}/{nrow(todo)}] Fetching {staid}..."))

    # Per-station retry with exponential backoff
    result <- NULL
    max_retries <- 5
    for (attempt in seq_len(max_retries)) {
      result <- get_discharge_history(staid)
      if (!is.null(result)) break

      if (attempt < max_retries) {
        backoff <- min(2^attempt, 60)
        message(glue::glue(
          "  Attempt {attempt}/{max_retries} failed. Retrying in {backoff}s..."
        ))
        Sys.sleep(backoff)
      } else {
        message(glue::glue("  Skipping {staid} after {max_retries} failures."))
      }
    }

    if (!is.null(result)) {
      if (nrow(result) > 365) {
        saveRDS(result, file.path(history_dir, paste0(staid, ".rds")))
        message(glue::glue("  Saved {nrow(result)} records."))
      } else {
        message(glue::glue("  Skipped — only {nrow(result)} records."))
      }
    }

    Sys.sleep(1)  # rate limit: 1 req/sec
  }

  message("Done. Re-run to retry any skipped stations.")
}
