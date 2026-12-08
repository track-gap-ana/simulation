import icecube
from icecube import icetray
from icecube.simprod.util.simprodtray import RunI3Tray

import yaml
import os

import llp_simulation
import llp_simulation.utils
import llp_simulation.photon_detector_simulation
import argparse

# Create the argument parser
parser = argparse.ArgumentParser(description='LLP Simulation')
parser.add_argument('--config', dest="config",
                    type=str, required=True,
                    help='Path to the config file', # e.g. sim_settings.yaml
                    )

args = parser.parse_args()

# load custom config
with open(args.config) as file:
    params = yaml.safe_load(file)

# override use of gpu, photon propagation, etc.
params['propagatephotons'] = True
params['usegpus']          = True
params['usegslrng']        = True

# add prefix to outputfile
params['inputfile']        = params['outputfile']
params['outputfile']       = os.path.join(
    os.path.dirname(params['inputfile']),
    "Detector_"+os.path.basename(params['inputfile']),
)

# add prefix to summary file
params['summaryfile'] = os.path.join(
    os.path.dirname(params['summaryfile']),
    "detector_"+os.path.basename(params['summaryfile']),
)

print("input", params['inputfile'])
print("output", params['outputfile'])

# Execute Tray
summary = RunI3Tray(params, llp_simulation.photon_detector_simulation.configure_tray, "LLPSimulation",
                    summaryfile=params['summaryfile'],
                    summaryin=icecube.dataclasses.I3MapStringDouble(),
                    outputfile=params['outputfile'],
                    seed=params['seed'],
                    nstreams=params['nproc'], # removed in commit https://github.com/icecube/icetray/commit/146750ffe132d617d945c4cff6801b28cea2f8d6 
                    streamnum=params['procnum'],
                    usegslrng=params['usegslrng'],
                    )
