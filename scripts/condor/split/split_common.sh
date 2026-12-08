#!/bin/bash
# Shared functions for the split LLP chain:
#   stage 1 "muon"   : MuonGun + PROPOSAL(LLP)         -> CPU only  (llp_sim_job.py --muon-only)
#   stage 2 "photon" : PPC photons + detector/trigger  -> GPU       (photon_detector_job.py)
# Sourced by the ExecuteMuon_*.sh and ExecutePhoton*.sh scripts, not meant to be run directly.
# Settings come from the EDIT ME block of the calling script.

# ---------------- environment ----------------
# REPODIR, VENV and ICETRAYENV must be set by the calling script
for _v in REPODIR VENV ICETRAYENV; do
    if [ -z "${!_v}" ]; then echo "ERROR: $_v not set in $0" >&2; exit 1; fi
done
: "${LOGSCRATCHDIR:=/scratch/axelpo/}"
: "${OUTPUTDIR:=/data/user/axelpo/condor-logs/output/}"
: "${ERRORDIR:=/data/user/axelpo/condor-logs/error/}"

# ---------------- resources (defaults) ----------------
: "${NCPUS:=1}"
: "${MEMORY:=4GB}"
: "${DISK:=2GB}"
: "${JOBFLAVOUR=}"          # "" = no +JobFlavour line (cluster default)
: "${BUILD_TABLES:=true}"     # muon scripts: pre-build PROPOSAL tables before submitting

# ---------------- framework files ----------------
SPLITDIR="${REPODIR}scripts/condor/split/"
MUON_PYTHONSCRIPT="${REPODIR}scripts/condor/llp_sim_job.py"
PHOTON_PYTHONSCRIPT="${SPLITDIR}photon_detector_job.py"
TABLES_PYTHONSCRIPT="${SPLITDIR}build_proposal_tables.py"
MUON_SUBTEMPLATE="${SPLITDIR}templates/MuonSimLLP_template.sub"
PHOTON_SUBTEMPLATE="${SPLITDIR}templates/PhotonDetectorLLP_template.sub"
JOBFILETEMPLATE="${REPODIR}scripts/condor/templates/job_template.sh"
EXEBASE="${SPLITDIR}condor_exe_dirs/"

_make_jobsh() { # <exedir>
    sed -e 's#<icetrayenv>#'"$ICETRAYENV"'#g' \
        -e 's#<venv>#'"$VENV"'#g' \
        "$JOBFILETEMPLATE" > "$1/job.sh"
    chmod +x "$1/job.sh"
}

_jobflavour_sed() { # <flavour> -> sed args: fill placeholder, or drop the line if empty
    if [ -n "$1" ]; then echo "s#<jobflavour>#$1#g"; else echo "/<jobflavour>/d"; fi
}

_yaml_value() { # <yamlfile> <key>   (flat keys written by yaml.dump, one per line)
    sed -n "s#^$2: *##p" "$1" | head -1
}

# build_proposal_tables <simconfig> <defaultconfig>
#   Builds (or just reads, if they exist) the PROPOSAL tables for this config on the submit
#   node, in the same icetray env + venv as the jobs, so the condor jobs never race to write
#   them. Fails (and stops the Execute script, set -e) if PROPOSAL can't build/read the
#   tables, e.g. because a killed job left a truncated table file behind.
build_proposal_tables() {
    [ "$BUILD_TABLES" = true ] || return 0
    echo "[tables] building/checking PROPOSAL tables for $(basename "$1") ..."
    (
        eval "$(/cvmfs/icecube.opensciencegrid.org/py3-v4.3.0/setup.sh)"
        "$ICETRAYENV" bash -c 'source "$0" && python "$1" --config-file "$2" --default-config-file "$3"' \
            "$VENV" "$TABLES_PYTHONSCRIPT" "$1" "$2"
    ) || {
        echo "[tables] FAILED for $1, nothing submitted." \
             "A truncated table file in path_to_tables? Check the log above." >&2
        return 1
    }
}

# submit_muon_stage <simconfig> <defaultconfig> <datadir> <datasetid> <njobs> <nevents> <tag>
#   One condor cluster of CPU jobs. Output lands in
#   <datadir>/<model>.mass-..._<date>.<clusterid>/LLPSimulation.<clusterid>.<procnum>/
submit_muon_stage() {
    local simconfig=$1 defaultconfig=$2 datadir=$3 datasetid=$4 njobs=$5 nevents=$6 tag=$7
    local exedir="${EXEBASE}muon-$(date +%Y%m%d-%H%M%S)-$$-${tag}"
    mkdir -p "$exedir" "$datadir"

    sed -e 's#<pythonscript>#'"$MUON_PYTHONSCRIPT"'#g' \
        -e 's#<simconfigfile>#'"$simconfig"'#g' \
        -e 's#<defaultsimconfigfile>#'"$defaultconfig"'#g' \
        -e 's#<logscratchdir>#'"$LOGSCRATCHDIR"'#g' \
        -e 's#<outputdir>#'"$OUTPUTDIR"'#g' \
        -e 's#<errordir>#'"$ERRORDIR"'#g' \
        -e 's#<ncpus>#'"$NCPUS"'#g' \
        -e 's#<memory>#'"$MEMORY"'#g' \
        -e 's#<disk>#'"$DISK"'#g' \
        -e 's#<njobs>#'"$njobs"'#g' \
        -e 's#<currentdate>#'"$(date +%y%m%d)"'#g' \
        -e 's#<nevents>#'"$nevents"'#g' \
        -e 's#<datasetid>#'"$datasetid"'#g' \
        -e 's#<datadir>#'"$datadir"'#g' \
        -e "$(_jobflavour_sed "$JOBFLAVOUR")" \
        "$MUON_SUBTEMPLATE" > "$exedir/condor.submit"
    _make_jobsh "$exedir"

    echo "[muon] submitting $njobs x $nevents events, config $(basename "$simconfig"), flavour '${JOBFLAVOUR}'"
    (cd "$exedir" && condor_submit condor.submit)
}

# submit_photon_dataset <datasetdir>
#   Run once ALL muon jobs of the dataset are done. <datasetdir> is one
#   <model>.mass-..._<date>.<clusterid>/ folder. Submits ONE GPU cluster with one job per
#   LLPSimulation.<cluster>.<proc>/ job dir in it. Muon jobs without an output file (failed)
#   are skipped and listed.
submit_photon_dataset() {
    local dataset=${1%/}
    if [ ! -d "$dataset" ]; then
        echo "[photon] not a directory: $dataset" >&2; return 1
    fi
    local name
    name=$(basename "$dataset")
    local exedir="${EXEBASE}photon-$(date +%Y%m%d-%H%M%S)-$$-${name}"
    mkdir -p "$exedir"
    local list="${exedir}/configs.txt"
    : > "$list"
    local cfg out n=0 n_missing=0

    # depth 2 = <dataset>/LLPSimulation.*/sim_settings.yaml only, so passing a parent folder
    # (e.g. all of LongLivedParticles/) by mistake finds nothing instead of everything
    while IFS= read -r cfg; do
        out=$(_yaml_value "$cfg" outputfile)
        if [ ! -s "$out" ]; then
            echo "[photon]   skipping, no muon output: $(basename "$(dirname "$cfg")")"
            n_missing=$((n_missing+1)); continue
        fi
        echo "$cfg" >> "$list"
        n=$((n+1))
    done < <(find "$dataset" -mindepth 2 -maxdepth 2 -name sim_settings.yaml | sort)

    echo "[photon] $name: $n jobs, $n_missing skipped (no muon output), flavour '${JOBFLAVOUR}'"
    if [ "$n" -eq 0 ]; then
        echo "[photon]   nothing to submit (is this a <model>.mass-...<cluster>/ dataset dir?)" >&2
        rm -r "$exedir"; return 1
    fi

    sed -e 's#<pythonscript>#'"$PHOTON_PYTHONSCRIPT"'#g' \
        -e 's#<configlist>#'"$list"'#g' \
        -e 's#<logscratchdir>#'"$LOGSCRATCHDIR"'#g' \
        -e 's#<outputdir>#'"$OUTPUTDIR"'#g' \
        -e 's#<errordir>#'"$ERRORDIR"'#g' \
        -e 's#<ncpus>#'"$NCPUS"'#g' \
        -e 's#<memory>#'"$MEMORY"'#g' \
        -e 's#<disk>#'"$DISK"'#g' \
        -e 's#<njobs>#'"$n"'#g' \
        -e "$(_jobflavour_sed "$JOBFLAVOUR")" \
        "$PHOTON_SUBTEMPLATE" > "$exedir/condor.submit"
    _make_jobsh "$exedir"
    (cd "$exedir" && condor_submit condor.submit)
}
