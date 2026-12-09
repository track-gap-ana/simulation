#!/bin/bash
# TEMPLATE, stage 1 (CPU): muon generation + propagation for a uniform-decay LLP production.
# Copy this file, edit the block below and run it. When ALL jobs are done, run the photon
# stage on the dataset folder it created:
#   ./ExecutePhoton.sh <DATADIR>/DLSUniformDecay.mass-..._<date>.<cluster>/
set -e
cd "$(dirname "$0")"

# ======================= EDIT ME =======================
NJOBS=50
NEVENTS=10000
DATASETID=135

# dataset goes directly in here as <model>.mass-..._<date>.<clusterid>/
DATADIR=/data/ana/BSM/LongLivedParticles/simulation/LongLivedParticles/

REPODIR=/data/user/axelpo/track-gap-ana/simulation/
VENV=${REPODIR}.venv/bin/activate
ICETRAYENV=/data/user/axelpo/i3/icetray-axel/build/env-shell.sh

# physics config: propagatephotons/usegpus in it are ignored (always off here). The photon/
# detector settings in it (icemodel, holeice, keep_mc_*, ...) are used by the photon stage.
SIMCONFIGFILE=${REPODIR}configs/sim-settings/condor_uniform_decay_250m_gap_cut.yaml
DEFAULTSIMCONFIGFILE=${REPODIR}configs/sim-settings/default_condor.yaml

# condor job flavour (max wall time per job): espresso, microcentury, longlunch, workday,
# tomorrow, testmatch, nextweek. "" = don't set one (cluster default).
# espresso     = 20 minutes
# microcentury = 1 hour
# longlunch    = 2 hours
# workday      = 8 hours
# tomorrow     = 1 day
# testmatch    = 3 days
# nextweek     = 1 week
JOBFLAVOUR="workday"
MEMORY=8GB

# pre-build PROPOSAL tables on the submit node before submitting, so jobs don't race to
# write them (true/false). Turn off if the tables were already built elsewhere.
BUILD_TABLES=false
# =======================================================

source ./split_common.sh

build_proposal_tables "$SIMCONFIGFILE" "$DEFAULTSIMCONFIGFILE"
submit_muon_stage "$SIMCONFIGFILE" "$DEFAULTSIMCONFIGFILE" "$DATADIR" \
                  "$DATASETID" "$NJOBS" "$NEVENTS" uniform_decay
