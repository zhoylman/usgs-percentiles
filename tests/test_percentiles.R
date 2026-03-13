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
