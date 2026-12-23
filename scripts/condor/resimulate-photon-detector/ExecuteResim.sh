#!/bin/bash
# Rerun photons + detector on OLD (unsplit, full chain) datasets. One GPU cluster per dataset.
#   ./ExecuteResim.sh <datasetdir> [<datasetdir> ...]
#   datasetdir = <model>.mass-..._<date>.<cluster>/ containing LLPSimulation.<cluster>.<proc>/ job dirs
# Writes <PREFIX>* files into each job dir, or into OUTBASE/<dataset>/<jobdir>/ if OUTBASE is set.
# Job dirs that already have <PREFIX>summary.json are skipped, so rerunning resubmits only failures.
set -e
cd "$(dirname "$0")"

# ======================= EDIT ME =======================
REPODIR=/data/user/axelpo/track-gap-ana/simulation/
VENV=${REPODIR}.venv/bin/activate
ICETRAYENV=/data/user/axelpo/i3/icetray-axel/build/env-shell.sh

CUSTOMCONFIG=""       # optional yaml with new settings, e.g. efficiency: 0.9. Empty = old settings
PREFIX=Resim_         # output name prefix, change it per variation
OUTBASE=""            # empty = write next to the old files

MEMORY=2GB
NCPUS=1
DISK=1GB
LOGSCRATCHDIR=/scratch/axelpo/
OUTPUTDIR=/data/user/axelpo/condor-logs/output/
ERRORDIR=/data/user/axelpo/condor-logs/error/
# =======================================================

RESIMDIR="${REPODIR}scripts/condor/resimulate-photon-detector/"
PYTHONSCRIPT="${RESIMDIR}resimulate_photon_detector.py"
SUBTEMPLATE="${RESIMDIR}templates/Resim_template.sub"
JOBFILETEMPLATE="${REPODIR}scripts/condor/templates/job_template.sh"
DEFAULTCONFIG="${REPODIR}configs/sim-settings/default_condor.yaml"
EXEBASE="${RESIMDIR}condor_exe_dirs/"

if [ $# -eq 0 ]; then
    echo "usage: $0 <datasetdir> [<datasetdir> ...]"; exit 1
fi
CUSTOMARG=""
if [ -n "$CUSTOMCONFIG" ]; then
    CUSTOMCONFIG=$(realpath -s "$CUSTOMCONFIG")
    CUSTOMARG="--custom-config $CUSTOMCONFIG"
fi

for dataset in "$@"; do
    dataset=$(realpath -s "$dataset")
    name=$(basename "$dataset")
    exedir="${EXEBASE}resim-$(date +%Y%m%d-%H%M%S)-$$-${name}"
    mkdir -p "$exedir"
    list="$exedir/configs.txt"
    exec 3> "$list"   # open once: appending line by line is slow on /data/user
    n=0; n_skip=0; n_seen=0

    # Pure bash inside the loop (no dirname/basename/sed): a dataset has ~1000s of job dirs
    # and every extra process or file access costs time on the network filesystems.
    while IFS= read -r cfg; do
        n_seen=$((n_seen+1))
        if (( n_seen % 200 == 0 )); then echo "[resim]   ... $n_seen job dirs checked"; fi
        jobdir=${cfg%/*}
        outdir=$jobdir
        [ -n "$OUTBASE" ] && outdir="${OUTBASE%/}/$name/${jobdir#$dataset/}"
        if [ -f "$outdir/${PREFIX}summary.json" ]; then
            n_skip=$((n_skip+1)); continue   # already done
        fi
        pp=""; orig=""
        while IFS= read -r line; do
            case $line in
                propagatephotons:*) pp=${line#propagatephotons:}; pp=${pp# } ;;
                outputfile:*)       orig=${line#outputfile:};     orig=${orig# } ;;
            esac
        done < "$cfg"
        if [ "$pp" != "true" ]; then
            echo "[resim]   skipping, muon-only (split) job, use ../split/ExecutePhoton.sh: ${jobdir##*/}"
            n_skip=$((n_skip+1)); continue
        fi
        if [ ! -s "$jobdir/${orig##*/}" ] && [ ! -s "$orig" ]; then
            echo "[resim]   skipping, no old output file: ${jobdir##*/}"
            n_skip=$((n_skip+1)); continue
        fi
        echo "$cfg, $outdir" >&3
        n=$((n+1))
    done < <(find "$dataset" -mindepth 2 -maxdepth 3 -path '*/LLPSimulation.*/sim_settings.yaml' | sort)
    exec 3>&-

    echo "[resim] $name: $n jobs, $n_skip skipped"
    if [ "$n" -eq 0 ]; then rm -r "$exedir"; continue; fi

    sed -e 's#<pythonscript>#'"$PYTHONSCRIPT"'#g' \
        -e 's#<configlist>#'"$list"'#g' \
        -e 's#<defaultconfig>#'"$DEFAULTCONFIG"'#g' \
        -e 's#<customconfigarg>#'"$CUSTOMARG"'#g' \
        -e 's#<prefix>#'"$PREFIX"'#g' \
        -e 's#<logscratchdir>#'"$LOGSCRATCHDIR"'#g' \
        -e 's#<outputdir>#'"$OUTPUTDIR"'#g' \
        -e 's#<errordir>#'"$ERRORDIR"'#g' \
        -e 's#<ncpus>#'"$NCPUS"'#g' \
        -e 's#<memory>#'"$MEMORY"'#g' \
        -e 's#<disk>#'"$DISK"'#g' \
        -e 's#<njobs>#'"$n"'#g' \
        "$SUBTEMPLATE" > "$exedir/condor.submit"
    sed -e 's#<icetrayenv>#'"$ICETRAYENV"'#g' -e 's#<venv>#'"$VENV"'#g' \
        "$JOBFILETEMPLATE" > "$exedir/job.sh"
    chmod +x "$exedir/job.sh"
    (cd "$exedir" && condor_submit condor.submit)
done
