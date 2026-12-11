#!/bin/bash
# TEMPLATE, stage 1 (CPU): muon generation + propagation for a (mass, eps) grid, with the
# number of jobs and events per job chosen PER GRID POINT from how fast an earlier run of the
# same grid was. Use this instead of ExecuteMuon_grid_TEMPLATE.sh when some lifetimes are so
# slow that a fixed NEVENTS per job runs into the time (or memory) limit.
#
# How: for every grid config in GRIDDIR it looks up the dataset with the same (mass, eps) in
# REFGRIDDATADIR (an earlier run with the same default config), and measures
#     s/event = wall time of the finished jobs (from LOGDIR/muon.log.<cluster>.<proc>)
#               / events they saved ("nevents" in llp_counter.json)
# Then
#     NEVENTS per job = TARGET_HOURS * 3600 / (s/event)     (clipped to MIN/MAX_NEVENTS)
#     NJOBS           = ceil(TOTAL_EVENTS / NEVENTS)        (clipped to MAX_NJOBS)
# Grid points without a measurement (no finished job in the reference run) get UNMEASURED.
#
# Standalone: does not use split_common.sh. Run with DRY_RUN=true first to see the plan.
# When ALL jobs are done, run the photon stage on the grid folder:
#   ./ExecutePhoton_grid.sh <GRIDDATADIR>
set -e
cd "$(dirname "$0")"

# ======================= EDIT ME =======================
TOTAL_EVENTS=1000      # events wanted per grid point (summed over its jobs)
TARGET_HOURS=24        # planned wall time per job. Keep well under the 48h limit, the rate
                       # varies between jobs. Muon jobs also grow in memory with run time,
                       # so a job must stay under MEMORY for this long too.
MIN_NEVENTS=1          # events per job, lower and upper clip
MAX_NEVENTS=1000
MAX_NJOBS=200          # per grid point. If more are needed, fewer than TOTAL_EVENTS are made.
UNMEASURED=skip        # grid points with no measurement: "skip", or "default" to use
DEFAULT_NJOBS=10       #   DEFAULT_NJOBS x DEFAULT_NEVENTS
DEFAULT_NEVENTS=100
DRY_RUN=true           # true: only print the plan, submit nothing

DATASETID=222

# earlier run of the same grid to take the speed from, and its condor logs
REFGRIDDATADIR=/data/ana/BSM/LongLivedParticles/simulation/LongLivedParticles/grid/grid_nov26_500000_events_50m_mingap_100m_margins/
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
       "$TOTAL_EVENTS" "$TARGET_HOURS" "$MIN_NEVENTS" "$MAX_NEVENTS" "$MAX_NJOBS" \
       "$UNMEASURED" "$DEFAULT_NJOBS" "$DEFAULT_NEVENTS" <<'PY'
import glob, json, math, os, re, sys
from datetime import datetime
griddir, refdir, logdir = sys.argv[1:4]
total, target_h, min_ev, max_ev, max_jobs = int(sys.argv[4]), float(sys.argv[5]), int(sys.argv[6]), int(sys.argv[7]), int(sys.argv[8])
unmeasured, def_jobs, def_ev = sys.argv[9], int(sys.argv[10]), int(sys.argv[11])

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
        note = "no finished job in reference" if cl else "not in reference grid"
        if unmeasured == "default":
            print(cfg, def_jobs, def_ev, "default,", note)
        else:
            print(cfg, 0, 0, "SKIP,", note)
        continue
    nev = int(target_h * 3600 / spe)
    nev = max(min_ev, min(max_ev, nev))
    njobs = math.ceil(total / nev)
    note = "{:.0f} s/event from {}, ~{:.1f} h/job".format(spe, cl, nev * spe / 3600)
    if njobs > max_jobs:
        note += ", capped at MAX_NJOBS: {} events instead of {}".format(max_jobs * nev, total)
        njobs = max_jobs
    print(cfg, njobs, nev, note)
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
