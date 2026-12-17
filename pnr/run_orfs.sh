#!/usr/bin/env bash
set -euo pipefail

DESIGN="${1:?Usage: run_orfs.sh <design_name>}"
WORK_DIR="/workspace/pnr/work/${DESIGN}"
CFG="/workspace/pnr/designs/${DESIGN}/config.mk"

mkdir -p "${WORK_DIR}"
source /OpenROAD-flow-scripts/env.sh
cd /OpenROAD-flow-scripts/flow

echo "================================================================"
echo "  Running Full OpenROAD RTL-to-GDSII (ASAP7 7nm): ${DESIGN}"
echo "================================================================"

make DESIGN_CONFIG="${CFG}" \
     WORK_HOME="${WORK_DIR}" \
     NUM_CORES="$(nproc)" \
     finish

/workspace/pnr/extract_and_render.sh "${DESIGN}"
