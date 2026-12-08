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

Stage 1, muon (copy a template, edit its `EDIT ME` block, run it):

```bash
./ExecuteMuon_uniform_decay_XXX.sh
./ExecuteMuon_short_med_long_XXX.sh        # or: ... short long
./ExecuteMuon_grid_XXX.sh
```

Stage 2, photon, once **all** muon jobs are done:

```bash
./ExecutePhoton.sh /data/ana/BSM/LongLivedParticles/simulation/LongLivedParticles/<model>.mass-..._<date>.<cluster>/ [more...]
./ExecutePhoton_grid.sh /data/ana/BSM/LongLivedParticles/simulation/LongLivedParticles/grid/<gridname>/
```

Both submit one GPU cluster per dataset folder (so one per grid point), with one GPU job
per muon job. Muon jobs without an output file (failed) are skipped and listed.

## Notes

* Every Execute script sets its own `REPODIR`, `VENV`, `ICETRAYENV`, `JOBFLAVOUR` and `MEMORY`.
  Log dirs and the remaining defaults are in `split_common.sh`.
* `propagatephotons`/`usegpus` in the physics config are ignored: the muon stage forces them
  off, the photon stage on. No separate `_NO_PHOTON` configs needed. The photon stage reads
  its settings (icemodel, holeice, keep_mc_*, ...) from the muon job's `sim_settings.yaml`.
* The photon stage uses its own RNG seed (its ClusterId/ProcId) and keeps the muon `runid`.
* `ExecutePhoton.sh` only looks one level down (`<dataset>/LLPSimulation.*/`), so passing the
  whole `LongLivedParticles/` folder by mistake submits nothing.
