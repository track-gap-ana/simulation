#!/bin/bash
# TEMPLATE, stage 1 (CPU): muon generation + propagation for a (mass, eps) grid.
# One dataset folder (and condor cluster) per grid point, all inside GRIDDATADIR.
# When ALL jobs are done, run the photon stage on the grid folder:
#   ./ExecutePhoton_grid.sh <GRIDDATADIR>
set -e
cd "$(dirname "$0")"

# ======================= EDIT ME =======================
NJOBS=10
NEVENTS=100
DATASETID=221

GRIDDATADIR=/data/ana/BSM/LongLivedParticles/simulation/LongLivedParticles/grid/grid_dec26_50_events_50m_mingap_100m_margins_test_split/

REPODIR=/data/user/axelpo/track-gap-ana/simulation/
VENV=${REPODIR}.venv/bin/activate
ICETRAYENV=/data/user/axelpo/i3/icetray-axel/build/env-shell.sh

GRIDTOPDIR=${REPODIR}configs/sim-settings/grid/grid_26_11_26/
DEFAULTSIMCONFIGFILE=${GRIDTOPDIR}default_grid_50m_mingap_100m_margins.yaml
GRIDDIR=${GRIDTOPDIR}grid/

# condor job flavour (max wall time per job): espresso, microcentury, longlunch, workday,
# tomorrow, testmatch, nextweek. "" = don't set one (cluster default).
JOBFLAVOUR="espresso"
MEMORY=8GB

# pre-build PROPOSAL tables on the submit node before submitting, so jobs don't race to
# write them (true/false). Turn off if the tables were already built elsewhere.
BUILD_TABLES=false
# =======================================================

source ./split_common.sh

# build all tables first, so a failure stops before anything is submitted
for file in "$GRIDDIR"*.yaml; do
    build_proposal_tables "$file" "$DEFAULTSIMCONFIGFILE"
done
for file in "$GRIDDIR"*.yaml; do
    submit_muon_stage "$file" "$DEFAULTSIMCONFIGFILE" "$GRIDDATADIR" \
                      "$DATASETID" "$NJOBS" "$NEVENTS" "$(basename "$file" .yaml)"
done
