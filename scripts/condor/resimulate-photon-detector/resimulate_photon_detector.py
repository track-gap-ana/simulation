""" Rerun photon propagation (GPU) + detector simulation on a file from the OLD, unsplit chain,
i.e. a file that already went through photons + detector. See README.md for the caveats.

Reads the sim_settings.yaml that the old llp_sim_job.py dumped next to its output, removes the
old photon/detector output from the frames (keeping the original I3EventHeader and TimeShift
under *_orig), and runs llp_simulation.photon_detector_simulation on it with optional new
settings (e.g. efficiency, icemodel) from --custom-config.

For split datasets (muon-only stage-1 files) use ../split/ExecutePhoton.sh instead.
"""
import argparse
import inspect
import os
import subprocess
import sys

parser = argparse.ArgumentParser(description='Resimulate photons + detector on old full-chain LLP files')
parser.add_argument('--joblist', type=str, default=None,
                    help='File with one "<sim_settings.yaml> <outdir> <stream number>" per line. '
                         'Runs this script once per line, one after the other, each in its own process')
parser.add_argument('--config', type=str, default=None,
                    help='sim_settings.yaml dumped by the old (full chain) job')
parser.add_argument('--default-config', type=str, required=True,
                    help='Fills keys the old config lacks, e.g. configs/sim-settings/default_condor.yaml')
parser.add_argument('--custom-config', type=str, default=None,
                    help='Optional yaml with new settings, overrides the old config (e.g. efficiency: 0.9)')
parser.add_argument('--outdir', type=str, default=None,
                    help='Output directory (default: directory of --config)')
parser.add_argument('--prefix', type=str, default="Resim_",
                    help='Prefix for output file names')
parser.add_argument('--seed', type=int, required=True, help='RNG seed (use the condor ClusterId)')
parser.add_argument('--nproc', type=int, required=True,
                    help='RNG stream count: number of files in the whole submission')
parser.add_argument('--procnum', type=int, default=None,
                    help='RNG stream number of this file (from the job list in --joblist mode)')
args = parser.parse_args()

if args.joblist:
    # Several files per condor job. A new process per file, so nothing (GPU state, memory)
    # carries over from one file to the next, and one crash doesn't take the others with it.
    with open(args.joblist) as file:
        entries = [line.split() for line in file if line.strip()]
    failed = []
    for i, (config, outdir, stream) in enumerate(entries):
        cmd = [sys.executable, os.path.abspath(__file__),
               "--config", config, "--outdir", outdir,
               "--default-config", args.default_config, "--prefix", args.prefix,
               "--seed", str(args.seed), "--nproc", str(args.nproc), "--procnum", stream]
        if args.custom_config:
            cmd += ["--custom-config", args.custom_config]
        print("=== file {}/{}: {}".format(i + 1, len(entries), config), flush=True)
        if subprocess.call(cmd) != 0:
            print("=== FAILED:", config, flush=True)
            failed.append(config)
    print("=== {} of {} files done, {} failed".format(len(entries) - len(failed), len(entries), len(failed)))
    for config in failed:
        print("    failed:", config)
    sys.exit(1 if failed else 0)

if args.config is None or args.procnum is None:
    parser.error("--config and --procnum are required without --joblist")


import yaml

import icecube
from icecube import icetray
from icecube.simprod.util.simprodtray import RunI3Tray

import llp_simulation
import llp_simulation.utils
import llp_simulation.photon_detector_simulation

# old photon/detector output. Delete ignores keys that are not in the frame.
DELETE_KEYS = [
    "I3MCPESeriesMap", "I3MCPESeriesMapWithoutNoise", "I3MCPESeriesMapParticleIDMap",
    "I3MCPulseSeriesMap", "I3MCPulseSeriesMapParticleIDMap", "I3MCPulseSeriesMapPrimaryIDMap",
    "I3MCTreePEcounts", "I3Triggers", "I3TriggerHierarchy", "InIceRawData", "IceTopRawData",
    "BeaconLaunches", "MCTimeIncEventID", "MCPMTResponseMap",
]
# [old, new, ...]. The trigger sim writes a new I3EventHeader (see restore_event_id) and the
# time shifter a new TimeShift (fails if one exists). Total shift = TimeShift_orig + TimeShift.
RENAME_KEYS = ["I3EventHeader", "I3EventHeader_orig", "TimeShift", "TimeShift_orig"]


def restore_event_id(frame):
    """ The trigger sim numbers events by their position in the input file, but the old file only
    has the events that triggered in the old simulation, so those IDs mean nothing. The old ID
    counts muon-level events, the same ID a fresh simulation would give. Put it back. """
    header = frame["I3EventHeader"]
    header.event_id = frame["I3EventHeader_orig"].event_id
    del frame["I3EventHeader"]
    frame["I3EventHeader"] = header


def configure_tray(tray, params, stats, logger):
    llp_simulation.photon_detector_simulation.configure_tray(tray, params, stats, logger)
    tray.AddModule(restore_event_id, "restore_event_id", Streams=[icetray.I3Frame.DAQ])


with open(args.default_config) as file:
    params = yaml.safe_load(file)
with open(args.config) as file:
    old = yaml.safe_load(file)
missing = sorted(k for k in params if k not in old)
params.update(old)
# Configs from before keep_mc_* existed (commit 374e634) used this rule for all three. Use it
# again so the rerun keeps the same MC objects as the old file (unless --custom-config says otherwise).
mcprescale = old['nproc'] + 1 if old['mcprescale'] == 0 else old['mcprescale']
for key in ['keep_mc_hits', 'keep_mc_pulses', 'keep_mc_tree']:
    if key not in old:
        params[key] = not old['procnum'] % mcprescale
        missing.remove(key)
        print(key, "not in old config, old rule (procnum % mcprescale) gives", params[key])
if args.custom_config:
    with open(args.custom_config) as file:
        custom = yaml.safe_load(file) or {}
    params.update(custom)
    params['resim_custom_config'] = custom
print("keys missing in old config, taken from default:", missing)

# input: the old file next to the config (works for copied datasets), else the original path
configdir = os.path.dirname(os.path.abspath(args.config))
inputfile = os.path.join(configdir, os.path.basename(old['outputfile']))
if not os.path.isfile(inputfile):
    inputfile = old['outputfile']
if not os.path.isfile(inputfile):
    raise FileNotFoundError("Old output not found: " + inputfile)

outdir = os.path.abspath(args.outdir) if args.outdir else configdir
os.makedirs(outdir, exist_ok=True)
def out(name):
    return os.path.join(outdir, args.prefix + name)

# keep old bookkeeping for reference
params['orig_seed']       = old['seed']
params['orig_nproc']      = old['nproc']
params['orig_procnum']    = old['procnum']
params['orig_outputfile'] = old['outputfile']

# fresh random stream: reusing the old seed/stream would redraw the numbers MuonGun/PROPOSAL used.
# runid is kept (identifies the file).
params['seed']    = args.seed
params['nproc']   = args.nproc
params['procnum'] = args.procnum

params['propagatephotons'] = True
params['usegpus']          = True
params['delete_keys']      = DELETE_KEYS
params['rename_keys']      = RENAME_KEYS

params['inputfile']         = inputfile
params['outputfile']        = out(os.path.basename(inputfile))
params['summaryfile']       = out("summary.json")
params['histogramfilename'] = out("histogram.pkl")

print("input ", params['inputfile'])
print("output", params['outputfile'])

llp_simulation.utils.dump_config_dict(params, outputdir=outdir + "/",
                                      outputname=args.prefix + "sim_settings.yaml")

icetray.set_log_level(icetray.I3LogLevel.LOG_NOTICE)

# newer simprod RunI3Tray has no nstreams/usegslrng (always MT random service), older needs them
tray_kwargs = dict(seed=params['seed'], streamnum=params['procnum'])
tray_args = inspect.signature(RunI3Tray).parameters
if 'nstreams' in tray_args:
    tray_kwargs['nstreams'] = params['nproc']
if 'usegslrng' in tray_args:
    tray_kwargs['usegslrng'] = params['usegslrng']

summary = RunI3Tray(params, configure_tray, "LLPSimulation",
                    summaryfile=params['summaryfile'],
                    summaryin=icecube.dataclasses.I3MapStringDouble(),
                    outputfile=params['outputfile'],
                    **tray_kwargs,
                    )
