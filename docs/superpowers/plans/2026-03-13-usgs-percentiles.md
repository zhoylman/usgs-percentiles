# USGS Streamflow Percentile Pipeline — Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a Dockerized R pipeline that caches 30 years of USGS streamflow history locally and computes daily empirical percentiles for all active CONUS stations.

**Architecture:** Two-mode CLI (`init` for historical pull, `update` for daily percentiles). Sequential API calls with rate limiting and exponential backoff. Data stored on a mounted volume outside the git repo. Output as GeoJSON.

**Tech Stack:** R, tidyverse, sf, httr2, dataRetrieval, lubridate, glue, Docker (rocker/r-ver)

**Spec:** `docs/superpowers/specs/2026-03-13-usgs-percentiles-design.md`

---

## File Map

| File | Responsibility |
|------|---------------|
| `R/stations.R` | Fetch active stations from USGS, spatial filter to CONUS |
| `R/history.R` | Pull and cache 30-year discharge history per station |
| `R/percentiles.R` | Compute empirical percentile from cached history |
| `R/main.R` | CLI entrypoint — parse args, dispatch init/update, daily_update orchestration |
| `Dockerfile` | Container image build |
| `.dockerignore` | Exclude docs, .git from image |
| `.gitignore` | Ignore data, .Rproj.user, etc. |
| `run.sh` | Convenience wrapper for docker run |
| `tests/test_percentiles.R` | Unit tests for percentile computation |

---

## Chunk 1: Core R Functions

### Task 1: Scaffold project and .gitignore

**Files:**
- Create: `.gitignore`

- [ ] **Step 1: Create .gitignore**

```
# R
.Rproj.user
.Rhistory
.RData
.Ruserdata
*.Rproj

# Data (lives outside repo)
*.rds
*.geojson

# OS
.DS_Store
Thumbs.db
```

- [ ] **Step 2: Create R directory**

Run: `mkdir -p R tests`

- [ ] **Step 3: Commit**

```bash
git add .gitignore
git commit -m "chore: add .gitignore and project scaffold"
```

---

### Task 2: Implement stations.R — get_active_stations()

**Files:**
- Create: `R/stations.R`

- [ ] **Step 1: Write get_active_stations()**

This function:
1. Hits the USGS CurrentConditions OData endpoint (single request)
2. Filters to parameter code 00060 (discharge)
3. Deduplicates by SiteNumber (takes first row per group)
4. Adds `STAID` column as `"USGS-{SiteNumber}"`
5. Converts to sf with CRS 4326
6. Filters to CONUS using a states boundary

```r
#' Fetch active USGS streamflow stations, filtered to CONUS
#'
#' @param states sf object of state boundaries for spatial filtering
#' @return sf tibble with columns: STAID, STANAME, current_value, Longitude, Latitude
get_active_stations <- function(states) {
  url <- paste0(
    "https://dashboard.waterdata.usgs.gov/service/cwis/1.0/odata/",
    "CurrentConditions?$top=15000",
    "&$filter=(AccessLevelCode%20eq%20%27P%27)",
    "%20and%20(1%20eq%201%20and%20true)%20and%20(true)",
    "%20and%20(SiteTypeCode%20%20in%20(%27ST%27%2C%27ST-CA%27%2C%27ST-DCH%27%2C%27ST-TS%27))",
    "%20and%20(ParameterCode%20in%20(%2700060%27))",
    "&$select=AgencyCode,SiteNumber,SiteName,Latitude,Longitude,",
    "ParameterCode,TimeLocal,Value,StatisticStatusCode",
    "&$orderby=SiteNumber,AgencyCode,ParameterCode,TimeLocal%20desc",
    "&caller=National%20Water%20Dashboard%20default"
  )

  httr2::request(url) |>
    httr2::req_perform() |>
    httr2::resp_body_json(simplifyVector = TRUE) |>
    purrr::pluck("value") |>
    tibble::as_tibble() |>
    dplyr::filter(ParameterCode == "00060") |>
    dplyr::group_by(SiteNumber) |>
    dplyr::slice(1) |>
    dplyr::ungroup() |>
    dplyr::mutate(STAID = paste0("USGS-", SiteNumber)) |>
    dplyr::rename(STANAME = SiteName, current_value = Value) |>
    dplyr::mutate(current_value = as.numeric(current_value)) |>
    dplyr::select(STAID, STANAME, current_value, Longitude, Latitude) |>
    sf::st_as_sf(coords = c("Longitude", "Latitude"), crs = 4326) |>
    sf::st_filter(states)
}

#' Load CONUS state boundaries
#'
#' @return sf object of CONUS state boundaries in EPSG:4326
get_conus_states <- function() {
  sf::st_read(
    "https://eric.clst.org/assets/wiki/uploads/Stuff/gz_2010_us_040_00_20m.json",
    quiet = TRUE
  ) |>
    sf::st_make_valid() |>
    dplyr::filter(
      !NAME %in% c("Virgin Islands", "Hawaii", "Alaska", "Puerto Rico")
    )
}
```

- [ ] **Step 2: Smoke test — run interactively**

Run in R console:
```r
source("R/stations.R")
states <- get_conus_states()
stations <- get_active_stations(states)
cat("Stations:", nrow(stations), "\n")
print(head(stations))
```

Expected: ~8,000-12,000 stations returned, all within CONUS.

- [ ] **Step 3: Commit**

```bash
git add R/stations.R
git commit -m "feat: add get_active_stations() and get_conus_states()"
```

---

### Task 3: Implement history.R — historical data pull with rate limiting

**Files:**
- Create: `R/history.R`

- [ ] **Step 1: Write get_discharge_history()**

Pulls 31 years of daily discharge for a single station. Returns a tibble or NULL on failure.

```r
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
```

- [ ] **Step 2: Write pull_all_history()**

Sequential loop with 1 req/sec throttling. Per-station retry with exponential backoff (2s, 4s, 8s, 16s, max 60s). Skips a station after 5 consecutive failures.

```r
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
```

- [ ] **Step 3: Smoke test — pull a single station**

```r
source("R/history.R")
result <- get_discharge_history("USGS-06054500")
cat("Rows:", nrow(result), "\n")
print(head(result))
```

Expected: tibble with ~11,000 rows of daily discharge data.

- [ ] **Step 4: Commit**

```bash
git add R/history.R
git commit -m "feat: add historical data pull with rate limiting and resumability"
```

---

### Task 4: Implement percentiles.R — percentile computation

**Files:**
- Create: `R/percentiles.R`
- Create: `tests/test_percentiles.R`

- [ ] **Step 1: Write compute_percentile()**

```r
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
```

- [ ] **Step 2: Write unit test for compute_percentile()**

```r
# tests/test_percentiles.R
# Run with: Rscript tests/test_percentiles.R

library(lubridate)
source("R/percentiles.R")

test_dir <- tempdir()
history_dir <- file.path(test_dir, "history")
dir.create(history_dir, showWarnings = FALSE)

# Create fake 30-year history: values 1-100 for every day
dates <- seq(as.Date("1995-01-01"), as.Date("2025-12-31"), by = "day")
fake_hist <- tibble::tibble(
  date = dates,
  val = rep(1:100, length.out = length(dates)),
  qualcode = "A"
)
saveRDS(fake_hist, file.path(history_dir, "USGS-99999999.rds"))

# Test 1: value at median should be ~50%
p <- compute_percentile("USGS-99999999", 50, test_dir)
stopifnot(
  !is.na(p),
  p > 40 && p < 60
)
cat("PASS: median value gives ~50th percentile (", p, ")\n")

# Test 2: value higher than all historical should be ~100%
p_high <- compute_percentile("USGS-99999999", 200, test_dir)
stopifnot(p_high == 100)
cat("PASS: extreme high value gives 100th percentile\n")

# Test 3: value lower than all historical should be ~0%
p_low <- compute_percentile("USGS-99999999", 0, test_dir)
stopifnot(p_low < 5)
cat("PASS: extreme low value gives ~0th percentile\n")

# Test 4: missing station returns NA
p_missing <- compute_percentile("USGS-00000000", 50, test_dir)
stopifnot(is.na(p_missing))
cat("PASS: missing station returns NA\n")

# Test 5: NA current value returns NA
p_na <- compute_percentile("USGS-99999999", NA, test_dir)
stopifnot(is.na(p_na))
cat("PASS: NA current value returns NA\n")

# Cleanup
unlink(test_dir, recursive = TRUE)

cat("\nAll tests passed!\n")
```

- [ ] **Step 3: Run tests**

Run: `Rscript tests/test_percentiles.R`
Expected: All 5 tests pass.

- [ ] **Step 4: Commit**

```bash
git add R/percentiles.R tests/test_percentiles.R
git commit -m "feat: add percentile computation with unit tests"
```

---

### Task 5: Implement main.R — CLI entrypoint

**Files:**
- Create: `R/main.R`

- [ ] **Step 1: Write main.R**

Parses command line args (`init` or `update`), sources the other files, and dispatches.

```r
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
      )
    )

  valid <- sum(!is.na(result$percentile))
  message(glue("Computed percentiles for {valid} of {nrow(result)} stations."))

  # Write GeoJSON output
  out_path <- file.path(data_dir, "current_percentiles.geojson")
  result |>
    sf::st_transform(4326) |>
    sf::st_write(out_path, delete_dsn = TRUE, quiet = TRUE)

  message(glue("Output written to {out_path}"))
}
```

- [ ] **Step 2: Test locally with update mode**

Requires at least a few historical RDS files in the data directory. If you ran the init smoke test from Task 3, you can test with:

```bash
DATA_DIR=~/usgs-percentiles-data Rscript R/main.R update
```

Expected: Fetches current conditions, computes percentiles (most will be NA if history hasn't been pulled yet), writes GeoJSON.

- [ ] **Step 3: Commit**

```bash
git add R/main.R
git commit -m "feat: add CLI entrypoint with init and update modes"
```

---

## Chunk 2: Docker and Deployment

### Task 6: Create Dockerfile

**Files:**
- Create: `Dockerfile`

- [ ] **Step 1: Write Dockerfile**

```dockerfile
FROM rocker/r-ver:4.4.0

# System dependencies for sf
RUN apt-get update && apt-get install -y --no-install-recommends \
    libgdal-dev \
    libgeos-dev \
    libproj-dev \
    libudunits2-dev \
    libssl-dev \
    libcurl4-openssl-dev \
    && rm -rf /var/lib/apt/lists/*

# Install R packages
RUN install2.r --error --skipinstalled \
    tidyverse \
    sf \
    httr2 \
    dataRetrieval \
    lubridate \
    glue

# Copy R code
WORKDIR /app
COPY R/ R/

ENTRYPOINT ["Rscript", "R/main.R"]
CMD ["update"]
```

- [ ] **Step 2: Commit**

```bash
git add Dockerfile
git commit -m "feat: add Dockerfile"
```

---

### Task 7: Create .dockerignore, run.sh, finalize

**Files:**
- Create: `.dockerignore`
- Create: `run.sh`

- [ ] **Step 1: Write .dockerignore**

```
.git
docs
tests
*.md
*.rds
*.geojson
```

- [ ] **Step 2: Write run.sh**

```bash
#!/usr/bin/env bash
set -euo pipefail

DATA_DIR="${USGS_DATA_DIR:-$HOME/usgs-percentiles-data}"
IMAGE_NAME="usgs-percentiles"

mkdir -p "$DATA_DIR/history"

docker run --rm \
  -v "$DATA_DIR:/data" \
  "$IMAGE_NAME" \
  "${1:-update}"
```

- [ ] **Step 3: Make run.sh executable**

Run: `chmod +x run.sh`

- [ ] **Step 4: Commit**

```bash
git add .dockerignore run.sh
git commit -m "feat: add .dockerignore and run.sh convenience wrapper"
```

---

### Task 8: Build and test Docker image

- [ ] **Step 1: Build the image**

Run: `docker build -t usgs-percentiles .`
Expected: Image builds successfully. R package installation takes a few minutes.

- [ ] **Step 2: Test update mode**

Run: `./run.sh update`
Expected: Container starts, fetches current conditions, computes percentiles (mostly NA without history), writes GeoJSON, exits.

- [ ] **Step 3: Test init mode (brief)**

Run: `./run.sh init`
Let it run for ~30 seconds to verify it starts pulling stations, then Ctrl+C. Re-running should skip already-downloaded stations.

- [ ] **Step 4: Commit any fixes**

If any issues were found and fixed during testing, stage the specific changed files and commit:
```bash
git add <changed-files>
git commit -m "fix: address issues found during Docker testing"
```
