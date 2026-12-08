""" Stage 2 of the split LLP chain: photon propagation (GPU) + detector simulation.

Reads the sim_settings.yaml that stage 1 (llp_sim_job.py --muon-only) dumped next to its
output, runs llp_simulation.photon_detector_simulation on that output and writes
Detector_<stage-1 output name> into the same directory.

Differences w.r.t. scripts/run_simulate_photon_detector.py:
  * Fresh RNG seed per job (stage-2 ClusterId/ProcId). Reusing the stage-1 seed/stream makes
    PPC + noise draw the exact same random numbers that MuonGun/PROPOSAL already used.
  * Does not overwrite the stage-1 histogram file, dumps its own config for bookkeeping.
"""
import argparse
import os

import yaml

import icecube
from icecube import icetray
from icecube.simprod.util.simprodtray import RunI3Tray

import llp_simulation
import llp_simulation.utils
import llp_simulation.photon_detector_simulation

PREFIX = "Detector_"

parser = argparse.ArgumentParser(description='LLP photon + detector condor job')
parser.add_argument('--config', dest="config", type=str, required=True,
                    help='sim_settings.yaml dumped by the stage-1 (muon) job')
parser.add_argument('--seed', dest="seed", type=int, required=True,
                    help='RNG seed for this stage (use the stage-2 ClusterId)')
parser.add_argument('--nproc', dest="nproc", type=int, required=True,
                    help='Number of jobs in this stage-2 cluster (RNG stream count)')
parser.add_argument('--procnum', dest="procnum", type=int, required=True,
                    help='Job number in this stage-2 cluster (RNG stream number)')
args = parser.parse_args()

with open(args.config) as file:
    params = yaml.safe_load(file)

def prefixed(path, prefix):
    return os.path.join(os.path.dirname(path), prefix + os.path.basename(path))

# keep stage-1 bookkeeping for reference
params['muon_seed']    = params['seed']
params['muon_nproc']   = params['nproc']
params['muon_procnum'] = params['procnum']

# new random stream for this stage. runid is kept from stage 1 (identifies the file).
params['seed']    = args.seed
params['nproc']   = args.nproc
params['procnum'] = args.procnum

# photons on GPU
params['propagatephotons'] = True
params['usegpus']          = True

# in/out files
params['inputfile']         = params['outputfile']
params['outputfile']        = prefixed(params['inputfile'], PREFIX)
params['summaryfile']       = prefixed(params['summaryfile'], PREFIX.lower())
params['histogramfilename'] = prefixed(params['histogramfilename'], PREFIX.lower())

if not os.path.isfile(params['inputfile']):
    raise FileNotFoundError("Stage-1 output not found: " + params['inputfile'])

print("input ", params['inputfile'])
print("output", params['outputfile'])

outdir = os.path.dirname(params['outputfile']) + "/"
llp_simulation.utils.dump_config_dict(params, outputdir=outdir,
                                      outputname="sim_settings_photon_detector.yaml")

icetray.set_log_level(icetray.I3LogLevel.LOG_NOTICE)

summary = RunI3Tray(params, llp_simulation.photon_detector_simulation.configure_tray, "LLPSimulation",
                    summaryfile=params['summaryfile'],
                    summaryin=icecube.dataclasses.I3MapStringDouble(),
                    outputfile=params['outputfile'],
                    seed=params['seed'],
                    nstreams=params['nproc'],
                    streamnum=params['procnum'],
                    usegslrng=params['usegslrng'],
                    )
