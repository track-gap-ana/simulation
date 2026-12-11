#!/bin/bash
# Run memleak_test.py in four variants, one after the other, to find what leaks in the muon
# stage. Each variant switches one thing off compared to the first:
#   1_wrapper      as in the condor jobs: our python propagator wrapper, config_SM.json as is
#   2_plain        the C++ PROPOSAL propagator directly, no python wrapper or LLPEventCounter
#   3_loss_inside  as 1, but only_loss_inside_detector = true (much smaller I3MCTrees)
#   4_no_llp       as 1, but bias = -1 (no LLP production)
#
# How to read the KB/muon in the summary at the end:
#   2 much lower than 1    -> the leak is in the python wrapper / LLPEventCounter
#   2 about the same as 1  -> the leak is in PROPOSAL or icetray
#   3 much lower than 1    -> it scales with the number of saved losses
#   4 much lower than 1    -> it is tied to LLP production
#
# Run on an interactive node (cobalt), not the submit node. Sets up the job environment itself:
#   ./run_memleak_tests.sh
# ~10-15 min per variant with 1e6 muons. Quick check that everything starts:
#   NMUONS=20000 EVERY=2000 ./run_memleak_tests.sh

# ======================= EDIT ME =======================
REPODIR=/data/user/axelpo/track-gap-ana/simulation/
VENV=${REPODIR}.venv/bin/activate
ICETRAYENV=/data/user/axelpo/i3/icetray-axel/build/env-shell.sh

GRIDTOPDIR=${REPODIR}configs/sim-settings/grid/grid_26_11_26/
DEFAULTSIMCONFIGFILE=${GRIDTOPDIR}default_grid_50m_mingap_100m_margins.yaml
# cluster 38123146 in the dec26 grid (tau = 1e-5 s), all 10 jobs failed
SIMCONFIGFILE=${GRIDTOPDIR}grid/mass_0.107_eps_2.32e-07_bias_9.26e+10.yaml

: "${NMUONS:=1000000}"   # muons per variant. The leak is ~1-2 KB/muon, so use many.
: "${EVERY:=50000}"      # print the memory every this many muons
: "${OUTDIR:=$PWD/memleak_$(date +%y%m%d_%H%M%S)/}"
# =======================================================

set -o pipefail
OUTDIR=${OUTDIR%/}/
TESTSCRIPT=${REPODIR}scripts/checks/memory-leak/memleak_test.py

for f in "$VENV" "$ICETRAYENV" "$DEFAULTSIMCONFIGFILE" "$SIMCONFIGFILE" "$TESTSCRIPT"; do
    if [ ! -e "$f" ]; then echo "ERROR: not found: $f" >&2; exit 1; fi
done
mkdir -p "$OUTDIR" || exit 1

# same grid point without LLP production
NOLLPCONFIGFILE=${OUTDIR}no_llp.yaml
sed 's#^bias:.*#bias: -1.0#' "$SIMCONFIGFILE" > "$NOLLPCONFIGFILE"
grep -q '^bias: -1.0$' "$NOLLPCONFIGFILE" || { echo "ERROR: no bias in $SIMCONFIGFILE" >&2; exit 1; }

eval "$(/cvmfs/icecube.opensciencegrid.org/py3-v4.3.0/setup.sh)"

NAMES=()
FAILED=" "
run_variant() { # <name> <simconfig> [memleak_test.py options]
    local name=$1 config=$2
    shift 2
    NAMES+=("$name")
    echo
    echo "===== $name ($(date +%H:%M:%S)) ====="
    "$ICETRAYENV" bash -c 'source "$0" && exec python "$@"' "$VENV" "$TESTSCRIPT" \
        --config-file "$config" --default-config-file "$DEFAULTSIMCONFIGFILE" \
        --nmuons "$NMUONS" --every "$EVERY" "$@" 2>&1 | tee "${OUTDIR}${name}.txt" \
        || { echo "FAILED: $name, see ${OUTDIR}${name}.txt"; FAILED+="$name "; }
}

run_variant 1_wrapper     "$SIMCONFIGFILE"   --propagator wrapper
run_variant 2_plain       "$SIMCONFIGFILE"   --propagator plain
run_variant 3_loss_inside "$SIMCONFIGFILE"   --propagator wrapper --only-loss-inside true
run_variant 4_no_llp      "$NOLLPCONFIGFILE" --propagator wrapper

# growth over the second half of each run, so memory filled during start-up doesn't count
{
    echo
    echo "===== summary: $(basename "$SIMCONFIGFILE"), $NMUONS muons ====="
    printf "%-14s %9s %9s %9s\n" variant muons end_MB KB/muon
    for name in "${NAMES[@]}"; do
        if [[ $FAILED == *" $name "* ]]; then
            printf "%-14s %9s\n" "$name" FAILED
            continue
        fi
        # table rows of memleak_test.py: muons RSS_MB dRSS_MB KB/muon tree_size time s
        awk -v name="$name" '
            NF == 7 && $7 == "s" && $1 ~ /^[0-9]+$/ { n++; mu[n] = $1; mb[n] = $2 }
            END {
                if (n < 2) { printf "%-14s too few rows, lower EVERY\n", name; exit }
                h = int((n + 1) / 2)
                printf "%-14s %9d %9d %9.2f\n", name, mu[n], mb[n], (mb[n]-mb[h])*1024/(mu[n]-mu[h])
            }' "${OUTDIR}${name}.txt"
    done
} | tee "${OUTDIR}summary.txt"
echo "output in $OUTDIR"
[ "$FAILED" = " " ]
