# Resimulate photons + detector on old (unsplit) datasets

Since the version icetray-axel had a bug that caused no hole ice or dom tilt to be simulated...

Reruns PPC + detector/trigger simulation, optionally with new settings (DOM efficiency, ice
model, ...), on files from the old full chain that **already went through photons + detector**.
The muon-level MC (`I3MCTree`, `MMCTrackList(LLP)`, `LLPInfo`, weights) is reused as is.

For split datasets, don't use this: rerun `../split/ExecutePhoton.sh` on the muon-only files.

## Usage

Edit the `EDIT ME` block of `ExecuteResim.sh` (`CUSTOMCONFIG` for the new settings, `PREFIX`
for the output names, `OUTBASE` if you can't write next to the old files), then:

```bash
./ExecuteResim.sh /data/.../<model>.mass-..._<date>.<cluster>/ [more...]
```

One GPU cluster per dataset, one job per `LLPSimulation.<cluster>.<proc>/`. Each job writes
`<PREFIX><old file name>`, `<PREFIX>summary.json`, `<PREFIX>histogram.pkl` and
`<PREFIX>sim_settings.yaml`. Rerunning the script only resubmits jobs without `<PREFIX>summary.json`.

## What happens to the frame

- The old photon/detector output (MCPEs, MCPulses, triggers, `InIceRawData`, ...) is deleted, then written again.
- `I3EventHeader` → `I3EventHeader_orig`. The trigger sim writes a new header, with event ID = position in the input file. That equals the old ID when the old IDs run 0, 1, 2, ... (one job per file), but match old and new events with `_orig` to be safe.
- `TimeShift` → `TimeShift_orig`. The time shifter shifts `I3MCTree` and photons by the same amount, so they stay consistent. The tree was already shifted once, so the total shift is `TimeShift_orig + TimeShift`. Objects of types the shifter doesn't know (probably `LLPInfo`) are not shifted.
- If the old `sim_settings.yaml` has no `keep_mc_tree` / `keep_mc_hits` / `keep_mc_pulses`, they are set by the rule the old code used (`not procnum % mcprescale`, so all `true` for `mcprescale: 1`). The rerun then keeps the same MC objects as the old file. Override them in `CUSTOMCONFIG`, e.g. `keep_mc_hits: false` to save space. Any other missing key comes from `configs/sim-settings/default_condor.yaml`.

## Caveat: only previously triggered events

The old files only contain events that triggered (`filtertrigger`). Because photon propagation and
noise are random, an event that missed the trigger the first time could pass in a rerun, even with
less light. Those events are missing, so trigger-level rates are underestimated, but only near the
SMT8 threshold. After precuts, which are far above threshold, this is negligible. To check: rerun
with the old settings (empty `CUSTOMCONFIG`) and count how many events (after precuts) now fail
to trigger.
