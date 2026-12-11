#!/bin/bash
# TEMPLATE, stage 1 (CPU): muon generation + propagation for a (mass, eps) grid, where each
# grid point gets its own number of jobs and events per job, based on how fast it was in an
# earlier run of the same grid. Use this instead of ExecuteMuon_grid_TEMPLATE.sh when some
# lifetimes are so slow that a fixed NEVENTS per job runs into the 48h limit.
#
# Rules, per grid point:
#   1. speed: s/event from the earlier run REFGRIDDATADIR
#        = wall time of its finished jobs (LOGDIR/muon.log.<cluster>.<proc>)
#          / events they saved ("nevents" in llp_counter.json)
#   2. how many events in total:
#        NEVENTS_TOTAL        normally
#        NEVENTS_TOTAL_RISKY  if slower than RISKY_S_PER_EVENT ("risky")
#        skipped              if the earlier run has no finished job for it
#   3. events per job = as many as fit in TARGET_HOURS (never more than the total)
#      jobs           = total / events per job, rounded up
#
# Standalone: does not use split_common.sh. Run with DRY_RUN=true first to see the plan.
# When ALL jobs are done, run the photon stage on the grid folder:
#   ./ExecutePhoton_grid.sh <GRIDDATADIR>
set -e
cd "$(dirname "$0")"

# ======================= EDIT ME =======================
NEVENTS_TOTAL=10000        # events per grid point
NEVENTS_TOTAL_RISKY=1000   # events per grid point for risky (slow) grid points
RISKY_S_PER_EVENT=25       # slower than this many s per saved event = risky. Pick it from
                           # the s/event column of the timing table. In the dec26 test grid
                           # all tau <= 3.2e-7 were < 18 s/event, tau >= 5.6e-7 were > 30.
TARGET_HOURS=24            # planned wall time per job. Keep well under the 48h limit, the
                           # speed varies between jobs.
DRY_RUN=true               # true: only print the plan, submit nothing

DATASETID=222

# earlier run of the same grid to take the speed from, and its condor logs
REFGRIDDATADIR=/data/ana/BSM/LongLivedParticles/simulation/LongLivedParticles/grid/grid_dec26_50_events_50m_mingap_100m_margins_test_split/
LOGDIR=/scratch/axelpo/

GRIDDATADIR=/data/ana/BSM/LongLivedParticles/simulation/LongLivedParticles/grid/grid_dec26_adaptive_50m_mingap_100m_margins/

REPODIR=/data/user/axelpo/track-gap-ana/simulation/
VENV=${REPODIR}.venv/bin/activate
ICETRAYENV=/data/user/axelpo/i3/icetray-axel/build/env-shell.sh

GRIDTOPDIR=${REPODIR}configs/sim-settings/grid/grid_26_11_26/
DEFAULTSIMCONFIGFILE=${GRIDTOPDIR}default_grid_50m_mingap_100m_margins.yaml
GRIDDIR=${GRIDTOPDIR}grid/

MEMORY=8GB
NCPUS=1
DISK=2GB

# pre-build PROPOSAL tables on the submit node before submitting, so jobs don't race to
# write them (true/false). Turn off if the tables were already built elsewhere.
BUILD_TABLES=false

LOGSCRATCHDIR=/scratch/axelpo/
OUTPUTDIR=/data/user/axelpo/condor-logs/output/
ERRORDIR=/data/user/axelpo/condor-logs/error/
# =======================================================

SPLITDIR="${REPODIR}scripts/condor/split/"
MUON_PYTHONSCRIPT="${REPODIR}scripts/condor/llp_sim_job.py"
TABLES_PYTHONSCRIPT="${SPLITDIR}build_proposal_tables.py"
MUON_SUBTEMPLATE="${SPLITDIR}templates/MuonSimLLP_template.sub"
JOBFILETEMPLATE="${REPODIR}scripts/condor/templates/job_template.sh"
EXEBASE="${SPLITDIR}condor_exe_dirs/"

# ---------------- plan: one line "<config> <njobs> <nevents> <note>" per grid config ----------------
PLAN=$(python3 - "$GRIDDIR" "$REFGRIDDATADIR" "$LOGDIR" \
       "$NEVENTS_TOTAL" "$NEVENTS_TOTAL_RISKY" "$RISKY_S_PER_EVENT" "$TARGET_HOURS" <<'PY'
import glob, json, math, os, re, sys
from datetime import datetime
griddir, refdir, logdir = sys.argv[1:4]
total, total_risky, risky_spe, target_h = int(sys.argv[4]), int(sys.argv[5]), float(sys.argv[6]), float(sys.argv[7])

def walltime_h(log):
    """ hours from the last 'executing' (001) to terminated/evicted/held/aborted (005/004/012/009) """
    start = end = None
    for line in open(log, errors="replace"):
        m = re.match(r"(\d{3}) \(\S+\) (\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)", line)
        if not m: continue
        t = datetime.strptime(m.group(2), "%Y-%m-%d %H:%M:%S")
        if m.group(1) == "001": start, end = t, None
        elif m.group(1) in ("005", "004", "012", "009") and start and end is None: end = t
    return None if start is None or end is None else (end - start).total_seconds() / 3600

def flat_yaml(path):  # grid configs are flat "key: value" files, no pyyaml needed
    d = {}
    for line in open(path):
        line = line.split("#")[0]
        if ":" in line:
            k, v = line.split(":", 1)
            d[k.strip()] = v.strip()
    return d

# seconds per kept event for every (mass, eps) of the reference grid
ref = []
for d in glob.glob(os.path.join(refdir, "*.mass-*")):
    m = re.search(r"mass-([0-9.]+)\.eps-([0-9.eE+-]+?)\.nevents", os.path.basename(d))
    if not m: continue
    cluster = os.path.basename(d).split(".")[-1]
    hours, events = 0.0, 0
    for summ in glob.glob(d + "/LLPSimulation.*/summary.json"):
        proc = int(os.path.basename(os.path.dirname(summ)).split(".")[-1])
        log = os.path.join(logdir, "muon.log.{}.{}".format(cluster, proc))
        h = walltime_h(log) if os.path.exists(log) else None
        if h is None: continue
        # saved events: "nevents" in llp_counter.json, written by LLPEventCounter.Finish.
        # NOT LLPEventCounter_0000:ncall in summary.json, that counts every propagated muon.
        cnt = os.path.join(os.path.dirname(summ), "llp_counter.json")
        if not os.path.exists(cnt): continue
        hours  += h
        events += json.load(open(cnt)).get("nevents", 0)
    spe = hours * 3600 / events if events else None
    ref.append((float(m.group(1)), float(m.group(2)), spe, cluster))

def lookup(mass, eps):
    for rm, re_, spe, cl in ref:
        if math.isclose(rm, mass, rel_tol=1e-6) and math.isclose(re_, eps, rel_tol=1e-6):
            return spe, cl
    return None, None

for cfg in sorted(glob.glob(os.path.join(griddir, "*.yaml"))):
    y = flat_yaml(cfg)
    spe, cl = lookup(float(y["mass"]), float(y["eps"]))
    if spe is None:
        print(cfg, 0, 0, "SKIP:", "no finished job in reference run" if cl else "not in reference grid")
        continue
    risky = spe > risky_spe
    n = total_risky if risky else total
    nev = max(1, min(n, int(target_h * 3600 / spe)))
    njobs = math.ceil(n / nev)
    print(cfg, njobs, nev, "{}{:.0f} s/event in {}, ~{:.1f} h/job".format(
          "RISKY: " if risky else "", spe, cl, nev * spe / 3600))
PY
)

echo "grid point                                              njobs  nevents  note"
while read -r cfg njobs nevents note; do
    printf "%-55s %5s %8s  %s\n" "$(basename "$cfg" .yaml)" "$njobs" "$nevents" "$note"
done <<< "$PLAN"

if [ "$DRY_RUN" = true ]; then
    echo "DRY_RUN=true, nothing submitted."
    exit 0
fi

for _v in REPODIR VENV ICETRAYENV; do
    if [ -z "${!_v}" ]; then echo "ERROR: $_v not set in $0" >&2; exit 1; fi
done

# ---------------- build all tables first, so a failure stops before anything is submitted ----------------
if [ "$BUILD_TABLES" = true ]; then
    while read -r cfg njobs nevents note; do
        [ "$njobs" -gt 0 ] || continue
        echo "[tables] building/checking PROPOSAL tables for $(basename "$cfg") ..."
        (
            eval "$(/cvmfs/icecube.opensciencegrid.org/py3-v4.3.0/setup.sh)"
            "$ICETRAYENV" bash -c 'source "$0" && python "$1" --config-file "$2" --default-config-file "$3"' \
                "$VENV" "$TABLES_PYTHONSCRIPT" "$cfg" "$DEFAULTSIMCONFIGFILE"
        ) || {
            echo "[tables] FAILED for $cfg, nothing submitted." \
                 "A truncated table file in path_to_tables? Check the log above." >&2
            exit 1
        }
    done <<< "$PLAN"
fi

# ---------------- submit, one condor cluster per grid point ----------------
mkdir -p "$GRIDDATADIR"
while read -r cfg njobs nevents note; do
    [ "$njobs" -gt 0 ] || continue
    tag=$(basename "$cfg" .yaml)
    exedir="${EXEBASE}muon-$(date +%Y%m%d-%H%M%S)-$$-${tag}"
    mkdir -p "$exedir"
    sed -e 's#<pythonscript>#'"$MUON_PYTHONSCRIPT"'#g' \
        -e 's#<simconfigfile>#'"$cfg"'#g' \
        -e 's#<defaultsimconfigfile>#'"$DEFAULTSIMCONFIGFILE"'#g' \
        -e 's#<logscratchdir>#'"$LOGSCRATCHDIR"'#g' \
        -e 's#<outputdir>#'"$OUTPUTDIR"'#g' \
        -e 's#<errordir>#'"$ERRORDIR"'#g' \
        -e 's#<ncpus>#'"$NCPUS"'#g' \
        -e 's#<memory>#'"$MEMORY"'#g' \
        -e 's#<disk>#'"$DISK"'#g' \
        -e 's#<njobs>#'"$njobs"'#g' \
        -e 's#<currentdate>#'"$(date +%y%m%d)"'#g' \
        -e 's#<nevents>#'"$nevents"'#g' \
        -e 's#<datasetid>#'"$DATASETID"'#g' \
        -e 's#<datadir>#'"$GRIDDATADIR"'#g' \
        "$MUON_SUBTEMPLATE" > "$exedir/condor.submit"
    sed -e 's#<icetrayenv>#'"$ICETRAYENV"'#g' \
        -e 's#<venv>#'"$VENV"'#g' \
        "$JOBFILETEMPLATE" > "$exedir/job.sh"
    chmod +x "$exedir/job.sh"
    echo "[muon] $tag: submitting $njobs x $nevents events"
    (cd "$exedir" && condor_submit condor.submit)
done <<< "$PLAN"
