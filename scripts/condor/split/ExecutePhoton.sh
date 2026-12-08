#!/bin/bash
# Stage 2 (GPU): photon propagation + detector simulation for regular (non-grid) datasets.
# Run it once ALL muon jobs of the dataset are done. One GPU cluster per dataset folder.
#   ./ExecutePhoton.sh /data/ana/BSM/LongLivedParticles/simulation/LongLivedParticles/<model>.mass-..._<date>.<cluster>/ [more dataset folders...]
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

if [ $# -eq 0 ]; then
    echo "usage: $0 <datasetdir> [<datasetdir> ...]"
    echo "  datasetdir = LongLivedParticles/<model>.mass-..._<date>.<cluster>/"
    exit 1
fi

source ./split_common.sh

for dataset in "$@"; do
    submit_photon_dataset "$dataset" || echo "[photon] -> skipped $dataset"
done
