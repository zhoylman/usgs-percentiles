#!/usr/bin/env bash
set -euo pipefail

DATA_DIR="${USGS_DATA_DIR:-$HOME/usgs-percentiles-data}"
IMAGE_NAME="usgs-percentiles"

mkdir -p "$DATA_DIR/history"

docker run --rm \
  -v "$DATA_DIR:/data" \
  -v /data/ssd2/streamflow-ml-data-operational/operational-current-percentiles/time.txt:/data/ssd2/streamflow-ml-data-operational/operational-current-percentiles/time.txt:ro \
  "$IMAGE_NAME" \
  "${1:-update}"
