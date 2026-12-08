""" Build the PROPOSAL interpolation tables for one sim config BEFORE submitting a cluster.

Why: PROPOSAL writes missing tables to the shared path_to_tables when a propagator is built.
If many condor jobs start at once with a new (model, mass, eps), one job writes the table file
while the others find it half-written and read it anyway, which crashes with
    IndexError: vector::_M_range_check: __n (which is 0) >= this->size() (which is 0)

What: creates the same config_LLP.json that the condor jobs will create (same code path:
llp_simulation.utils.process_config_dict) and constructs both propagators. That makes PROPOSAL
write any missing tables, so the jobs only read finished tables. The table file names are a
hash of the physics settings, not of where config_LLP.json lives, so the temporary config here
maps to the same table files as the jobs.
"""
import argparse
import tempfile

import yaml
from icecube import icetray

import llp_simulation.utils
from llp_simulation.I3PropagatorServicePROPOSAL_LLP import I3PropagatorServicePROPOSAL_LLP

parser = argparse.ArgumentParser(description="Pre-build PROPOSAL tables for an LLP config")
parser.add_argument("--config-file", required=True, help="custom sim config (same as for the muon jobs)")
parser.add_argument("--default-config-file", required=True, help="default sim config (same as for the muon jobs)")
args = parser.parse_args()

# same merge as llp_sim_job.py: default, overridden by custom
with open(args.default_config_file) as f:
    params = yaml.safe_load(f)
with open(args.config_file) as f:
    params.update(yaml.safe_load(f))

with tempfile.TemporaryDirectory() as tmp:
    # process_config_dict writes config_LLP.json into parentdir + dirname
    params["parentdir"] = tmp + "/"
    params["dirname"]   = ""
    params = llp_simulation.utils.process_config_dict(params)

    print("LLP model {} mass {} eps {} bias {}".format(
        params["LLP-model"], params["mass"], params["eps"], params["bias"]))

    # show "tables will be saved to file ..." / "read from file ..." messages
    icetray.set_log_level_for_unit("PROPOSAL", icetray.I3LogLevel.LOG_DEBUG)

    I3PropagatorServicePROPOSAL_LLP(params["config_SM"], params["config_LLP"], params["only_one_LLP"])

print("PROPOSAL tables ready.")
