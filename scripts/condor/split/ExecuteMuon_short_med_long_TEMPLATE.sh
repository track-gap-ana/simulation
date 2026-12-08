#!/bin/bash
# TEMPLATE, stage 1 (CPU): muon generation + propagation for the LLPShort / LLPMed / LLPLong
# signal-validation sets. One dataset folder (and condor cluster) per set.
#   ./ExecuteMuon_short_med_long_XXX.sh              # all three
#   ./ExecuteMuon_short_med_long_XXX.sh short long   # only some
# When ALL jobs are done, run the photon stage on the dataset folders it created:
#   ./ExecutePhoton.sh <DATADIR>/DarkLeptonicScalar...<cluster1>/ <DATADIR>/DarkLeptonicScalar...<cluster2>/ ...
set -e
cd "$(dirname "$0")"

# ======================= EDIT ME =======================
NJOBS=2000
NEVENTS=500

# datasets go directly in here as <model>.mass-..._<date>.<clusterid>/ (one per set)
DATADIR=/data/ana/BSM/LongLivedParticles/simulation/LongLivedParticles/

REPODIR=/data/user/axelpo/track-gap-ana/simulation/
VENV=${REPODIR}.venv/bin/activate
ICETRAYENV=/data/user/axelpo/i3/icetray-axel/build/env-shell.sh

DEFAULTSIMCONFIGFILE=${REPODIR}configs/sim-settings/default_condor.yaml
CONFDIR=${REPODIR}configs/sim-settings/signal-validation/

declare -A SIMCONFIGFILE=(
    [short]=${CONFDIR}condor_LLPShort_100m_23031_icemodel_gcd.yaml
    [med]=${CONFDIR}condor_LLPMed_100m_23031_icemodel_gcd.yaml
    [long]=${CONFDIR}condor_LLPLong_100m_23031_icemodel_gcd.yaml
)
# keep distinct per set -> distinct runids (runid = DATASETID*100000 + procnum)
declare -A DATASETID=(
    [short]=453
    [med]=225
    [long]=339
)

# condor job flavour (max wall time per job): espresso, microcentury, longlunch, workday,
# tomorrow, testmatch, nextweek. "" = don't set one (cluster default).
JOBFLAVOUR="tomorrow"
MEMORY=4GB

# pre-build PROPOSAL tables on the submit node before submitting, so jobs don't race to
# write them (true/false). Turn off if the tables were already built elsewhere.
BUILD_TABLES=true
# =======================================================

source ./split_common.sh

sets=("$@"); [ ${#sets[@]} -eq 0 ] && sets=(short med long)
for s in "${sets[@]}"; do
    [ -n "${SIMCONFIGFILE[$s]}" ] || { echo "unknown set '$s' (short, med, long)"; exit 1; }
done
# build all tables first, so a failure stops before anything is submitted
for s in "${sets[@]}"; do
    build_proposal_tables "${SIMCONFIGFILE[$s]}" "$DEFAULTSIMCONFIGFILE"
done
for s in "${sets[@]}"; do
    submit_muon_stage "${SIMCONFIGFILE[$s]}" "$DEFAULTSIMCONFIGFILE" "$DATADIR" \
                      "${DATASETID[$s]}" "$NJOBS" "$NEVENTS" "LLP${s}"
done
