# Split LLP simulation (CPU muons -> GPU photons)

GPUs are scarce, so the chain is split in two condor stages:

| stage | what | resources | condor job |
|---|---|---|---|
| muon | MuonGun + PROPOSAL with LLP, LLP event selection | CPU only | `../llp_sim_job.py --muon-only` |
| photon | PPC photon propagation + detector/trigger sim | 1 GPU | `photon_detector_job.py` |

## Data layout

```
/data/ana/BSM/LongLivedParticles/simulation/LongLivedParticles/
├── DarkLeptonicScalar.mass-110.eps-3e-05.nevents-..._<date>.<cluster>/   # regular datasets
│   └── LLPSimulation.<cluster>.<proc>/                                    # one per muon job
└── grid/
    └── grid_nov26_500000_events_50m_mingap_100m_margins/
        └── DarkLeptonicScalar.mass-...<cluster>/                          # one per grid point
```

Each `LLPSimulation.<cluster>.<proc>/` gets from the muon stage `LLPSimulation.*.i3.gz`,
`sim_settings.yaml`, `summary.json`, `config_LLP.json`, `llp_counter.json`, and from the
photon stage `Detector_LLPSimulation.*.i3.gz`, `detector_summary.json`,
`detector_histogram.pkl`, `sim_settings_photon_detector.yaml`.
**Use the `Detector_*` files for analysis.**

## Usage

Stage 1, muon (copy a template, edit its `EDIT ME` block, run it; it first pre-builds the
PROPOSAL tables, see below):

```bash
./ExecuteMuon_uniform_decay_XXX.sh
./ExecuteMuon_short_med_long_XXX.sh        # or: ... short long
./ExecuteMuon_grid_XXX.sh
./ExecuteMuon_grid_adaptive_XXX.sh         # grid, njobs/nevents per point from an earlier run
```

`ExecuteMuon_grid_adaptive_TEMPLATE.sh` is standalone (no `split_common.sh`). It takes the
seconds per saved event of each grid point from an earlier run of the same grid (wall time
from `muon.log.<cluster>.<proc>`, saved events from `llp_counter.json`). Each point gets
`NEVENTS_TOTAL` events, or `NEVENTS_TOTAL_RISKY` if it was slower than `RISKY_S_PER_EVENT`;
points with no finished job in the earlier run are skipped. Events per job are as many as fit
in `TARGET_HOURS`. Run it with `DRY_RUN=true` (the default) first to see the plan.

Stage 2, photon, once **all** muon jobs are done:

```bash
./ExecutePhoton.sh /data/ana/BSM/LongLivedParticles/simulation/LongLivedParticles/<model>.mass-..._<date>.<cluster>/ [more...]
./ExecutePhoton_grid.sh /data/ana/BSM/LongLivedParticles/simulation/LongLivedParticles/grid/<gridname>/
```

Both submit one GPU cluster per dataset folder (so one per grid point), with one GPU job
per muon job. Muon jobs without `summary.json` (failed, killed or still running) are skipped
and listed.

## PROPOSAL tables are pre-built before submitting

PROPOSAL stores interpolation tables in the shared `path_to_tables` of the PROPOSAL config
(`configs/PROPOSAL/config_SM.json`). The LLP tables are keyed on a hash that includes the LLP
model, mass and epsilon, so **every new (model, mass, eps) needs new tables**. If a whole
cluster starts without them, one job starts writing the table file and the others find it
half-written and read it anyway (PROPOSAL only guards against an *empty* file). Those jobs
crash while building the LLP propagator with

```
IndexError: vector::_M_range_check: __n (which is 0) >= this->size() (which is 0)
```

and only the job that wrote the file survives.

To avoid this, the muon scripts first run `build_proposal_tables.py` once per config on the
submit node (same icetray env + venv as the jobs), and only then `condor_submit`. It creates
the same `config_LLP.json` the jobs will create and builds the propagators, so the tables
exist before any job starts. If the tables already exist it just reads them (seconds).
Short/med/long and grid build all tables first and submit afterwards, so a failure submits
nothing.

* Building new LLP tables can take a while, so a grid of new mass/eps points keeps the
  submit node busy. If that is not OK, set `BUILD_TABLES=false` in the muon script and run
  the builder on an interactive machine first, with the same env and venv:
  ```bash
  eval $(/cvmfs/icecube.opensciencegrid.org/py3-v4.3.0/setup.sh)
  /data/user/axelpo/i3/icetray-axel/build/env-shell.sh
  source /data/user/axelpo/track-gap-ana/simulation/.venv/bin/activate
  python build_proposal_tables.py --config-file <simconfig> --default-config-file <defaultconfig>
  ```
* If the builder fails with the error above, a truncated table file is already in
  `path_to_tables` (e.g. from a job that got killed while writing). Delete the newest
  `*.txt` table files written around that time and run again.
* The photon stage does not use PROPOSAL and needs nothing here.

## Notes

* Every Execute script sets its own `REPODIR`, `VENV`, `ICETRAYENV` and `MEMORY`.
  Log dirs and the remaining defaults are in `split_common.sh`.
* `propagatephotons`/`usegpus` in the physics config are ignored: the muon stage forces them
  off, the photon stage on. No separate `_NO_PHOTON` configs needed. The photon stage reads
  its settings (icemodel, holeice, keep_mc_*, ...) from the muon job's `sim_settings.yaml`.
* The photon stage uses its own RNG seed (its ClusterId/ProcId) and keeps the muon `runid`.
* `ExecutePhoton.sh` only looks one level down (`<dataset>/LLPSimulation.*/`), so passing the
  whole `LongLivedParticles/` folder by mistake submits nothing.
