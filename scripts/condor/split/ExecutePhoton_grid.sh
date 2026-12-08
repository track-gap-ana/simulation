#!/bin/bash
# Stage 2 (GPU): photon propagation + detector simulation for a whole grid.
# Run it once ALL muon jobs of the grid are done. One GPU cluster per grid point.
#   ./ExecutePhoton_grid.sh /data/ana/BSM/LongLivedParticles/simulation/LongLivedParticles/grid/<gridname>/
# Writes Detector_*.i3.gz next to each muon output file.
set -e
cd "$(dirname "$0")"

# ======================= EDIT ME =======================
REPODIR=/data/user/axelpo/track-gap-ana/simulation/
VENV=${REPODIR}.venv/bin/activate
ICETRAYENV=/data/user/axelpo/i3/icetray-axel/build/env-shell.sh

# condor job flavour (max wall time per job): espresso, microcentury, longlunch, workday,
# tomorrow, testmatch, nextweek. "" = don't set one (cluster default).
JOBFLAVOUR="longlunch"
MEMORY=8GB
# =======================================================

if [ $# -ne 1 ] || [ ! -d "$1" ]; then
    echo "usage: $0 <griddir>"
    echo "  griddir = LongLivedParticles/grid/<gridname>/ (contains one dataset folder per grid point)"
    exit 1
fi

source ./split_common.sh

GRIDDATADIR=${1%/}/
for dataset in "$GRIDDATADIR"*/; do
    submit_photon_dataset "$dataset" || echo "[photon] -> skipped $dataset"
done
