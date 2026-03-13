# USGS Streamflow Percentile Pipeline — Design Spec

## Problem

USGS WaterWatch is defunct. We need a replacement that computes daily streamflow percentiles for all active CONUS stations using 30 years of historical data. The old approach (`mt-climate-office/usgs-discharge`) hit the API live for every station on every run, which is slow and rate-limited. The new approach caches historical data locally and only makes a single API call daily for current conditions.

## Architecture

A Dockerized R pipeline with two modes:

- **`init`**: One-time historical data pull. Throttled at 1 req/sec with exponential backoff. Resumable — skips stations that already have an RDS file on disk. Saves one RDS per station to a mounted data volume.
- **`update`**: Daily run. Single API call for current conditions, then computes percentiles from cached local history. Writes a GeoJSON output file.

The container runs once and exits. The host invokes it daily via cron or systemd timer.

## Data Flow

1. `get_active_stations()` calls the USGS CurrentConditions OData endpoint (single request, returns all active streamflow stations).
2. Stations are filtered to CONUS using a states boundary polygon.
3. In `init` mode: `pull_all_history()` iterates through stations sequentially at 1 req/sec, calling `get_discharge_history()` for each. Each station's 30-year daily discharge record is saved as an RDS file. Stations with existing RDS files are skipped.
4. In `update` mode: `compute_percentile()` reads each station's RDS from disk, extracts historical values within a +/-7 day-of-year window, and computes `mean(current >= historical) * 100`.
5. Output is written as `current_percentiles.geojson` to the data directory.

## Data Storage

All data lives outside the git repo at `~/usgs-percentiles-data/`, mounted into the container at `/data`.

Contents:
- `history/USGS-{site_number}.rds` — one per station, ~10K+ files
- `current_percentiles.geojson` — overwritten daily by `update`

## Rate Limiting Strategy

- Sequential requests only (no parallel workers)
- 1 second delay between requests
- Exponential backoff on HTTP errors (2s, 4s, 8s, 16s, max 60s)
- After 5 consecutive failures on a station, skip it and move on
- Resumable: re-run `init` to retry skipped/failed stations

## Percentile Computation

- Method: empirical percentile
- Formula: `round(mean(current_value >= historical_doy_values) * 100, 1)`
- Day-of-year window: +/- 7 days (15-day window total)
- Minimum sample size: 10 observations, otherwise `NA`
- Historical period: 31 years back from yesterday

## Station Filtering

- Source: USGS CurrentConditions endpoint filtered to parameter code 00060 (discharge) and site types ST, ST-CA, ST-DCH, ST-TS
- Spatial filter: CONUS states boundary (excludes AK, HI, PR, VI)
- Boundary source: US Census 20m cartographic boundary via public GeoJSON URL

## Output Format

GeoJSON (`current_percentiles.geojson`) with fields:
- `STAID`: station ID (e.g., "USGS-01234567")
- `STANAME`: station name
- `current_value`: today's discharge value (cfs)
- `percentile`: computed empirical percentile (0-100, or NA)
- geometry: point (EPSG:4326 for GeoJSON interoperability)

## Project Structure

```
~/usgs-percentiles/
├── R/
│   ├── stations.R        # get_active_stations()
│   ├── history.R         # get_discharge_history(), pull_all_history()
│   ├── percentiles.R     # compute_percentile()
│   └── main.R            # CLI entrypoint: init vs update
├── Dockerfile
├── .dockerignore
├── .gitignore
└── run.sh                # convenience wrapper for docker run
```

## Docker

- Base image: `rocker/r-ver` (latest R)
- System deps: libgdal, libproj, libudunits2 (for sf)
- R deps: tidyverse, sf, httr2, dataRetrieval, lubridate
- No parallel packages needed (sequential only)
- Entrypoint: `Rscript R/main.R`
- CMD argument: `init` or `update`
- Volume mount: `-v ~/usgs-percentiles-data:/data`

## Convenience Script (`run.sh`)

```bash
docker run --rm -v ~/usgs-percentiles-data:/data usgs-percentiles [init|update]
```

## Dependencies

- R packages: tidyverse, sf, httr2, dataRetrieval, lubridate, glue
- No furrr/future needed (sequential processing)
