#!/usr/bin/env bash
set -euo pipefail

DATA_DIR="${USGS_DATA_DIR:-$HOME/usgs-percentiles-data}"
IMAGE_NAME="usgs-percentiles"
KGML_LATEST_HOST_PATH="${KGML_LATEST_HOST_PATH:-/data/ssd3/inference-outputs-ops/huc10-current-percentiles_latest.json}"

mkdir -p "$DATA_DIR/history"

docker run --rm \
  -v "$DATA_DIR:/data" \
  -v "$KGML_LATEST_HOST_PATH:/data/kgml_latest.json:ro" \
  "$IMAGE_NAME" \
  "${1:-update}"
