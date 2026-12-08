#!/usr/bin/env bash
# Nightly cron entry: run the update, then push the percentile GeoJSON to
# the public-facing app server.
#
#   0. docker run usgs-percentiles update  -> writes $DATA_DIR/usgs_current_percentiles.geojson
#   1. rsync --checksum the file to fcfc-mcoapps.cfc.umt.edu:/home/zhoylman/operational-usgs/
#
# Config via env:
#   USGS_DATA_DIR   local data dir (default: $HOME/usgs-percentiles-data)
#   USGS_PUSH_DEST  rsync destination (default: fcfc-mcoapps operational-usgs)
set -euo pipefail

REPO=/home/zhoylman/usgs-percentiles
cd "$REPO"

DATA_DIR="${USGS_DATA_DIR:-$HOME/usgs-percentiles-data}"
DEST="${USGS_PUSH_DEST:-zhoylman@fcfc-mcoapps.cfc.umt.edu:/home/zhoylman/operational-usgs/}"

stamp(){ printf '[%s] %s\n' "$(date '+%F %T')" "$*"; }

stamp "=== usgs-percentiles nightly update start ==="

./run.sh update
stamp "update OK"

rsync -a --checksum "$DATA_DIR/usgs_current_percentiles.geojson" "$DEST"
stamp "pushed usgs_current_percentiles.geojson -> $DEST"

stamp "=== usgs-percentiles nightly update done ==="
