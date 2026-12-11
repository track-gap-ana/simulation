""" Measure memory against the number of propagated muons, to find what leaks in the muon stage.

Muon jobs grow by ~130 MB/min until condor kills them, while saving almost no events, so the
leak is per propagated muon. This runs MuonGun + muon propagation for a fixed number of muons
(no event selection stops it) and prints RSS every --every muons.

Switch one thing off at a time to see which part leaks:
  --propagator wrapper : our python I3PropagatorServicePROPOSAL_LLP + LLPInfo + LLPEventCounter (as in the jobs)
  --propagator plain   : the C++ I3PropagatorServicePROPOSAL with config_LLP directly, no python in the loop
  --only-loss-inside true/false : override "only_loss_inside_detector" in config_SM (cluster config has false)
  --no-llp : switch off LLP production with llp_enable = false. Not with bias: -1, the bias is part of
             the PROPOSAL table file names, so that would first build a whole new set of tables

Run on an interactive node in the same env as the jobs, e.g.
  python memleak_test.py --config-file <grid point>.yaml --default-config-file <default>.yaml --propagator wrapper
"""
import argparse
import json
import os
import tempfile
import time

import yaml
from icecube import icetray, dataclasses, phys_services, sim_services, PROPOSAL, cmc, MuonGun, simclasses
from icecube.icetray import I3Tray, I3Units
from icecube.simprod.segments import GenerateCosmicRayMuons

import llp_simulation.utils
from llp_simulation.PropagateMuonsLLP import PropagateMuonsLLP

parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
parser.add_argument("--config-file", required=True)
parser.add_argument("--default-config-file", required=True)
parser.add_argument("--propagator", choices=["wrapper", "plain"], default="wrapper")
parser.add_argument("--only-loss-inside", choices=["asis", "true", "false"], default="asis")
parser.add_argument("--no-llp", action="store_true")
parser.add_argument("--nmuons", type=int, default=50000)
parser.add_argument("--every", type=int, default=2000)
parser.add_argument("--seed", type=int, default=1)
args = parser.parse_args()


def rss_mb():
    with open("/proc/self/status") as f:
        for line in f:
            if line.startswith("VmRSS:"):
                return int(line.split()[1]) / 1024.0
    return float("nan")


with open(args.default_config_file) as f:
    params = yaml.safe_load(f)
with open(args.config_file) as f:
    params.update(yaml.safe_load(f))

tmp = tempfile.mkdtemp(prefix="memleak_")
if args.only_loss_inside != "asis":
    with open(os.path.expandvars(params["config_SM"])) as f:
        sm = json.load(f)
    sm["global"]["only_loss_inside_detector"] = (args.only_loss_inside == "true")
    params["config_SM"] = os.path.join(tmp, "config_SM.json")
    with open(params["config_SM"], "w") as f:
        json.dump(sm, f)
params["parentdir"] = tmp + "/"
params["dirname"] = ""
params = llp_simulation.utils.process_config_dict(params)
if args.no_llp:
    with open(params["config_LLP"]) as f: # the copy that process_config_dict wrote in tmp
        llp = json.load(f)
    llp["global"]["llp_enable"] = False
    with open(params["config_LLP"], "w") as f:
        json.dump(llp, f)

print("propagator {}, only_loss_inside {}, no_llp {}, model {} mass {} eps {} bias {}, E {}-{} GeV".format(
    args.propagator, args.only_loss_inside, args.no_llp, params["LLP-model"], params["mass"], params["eps"],
    params["bias"], params["emin"], params["emax"]), flush=True)

icetray.set_log_level(icetray.I3LogLevel.LOG_NOTICE)
icetray.set_log_level_for_unit("PROPOSAL", icetray.I3LogLevel.LOG_ERROR)

stats = {"ntree": 0, "nprop": 0}


class Monitor(icetray.I3Module):
    """ placed right after MuonGun, BEFORE propagation + event selection, so it sees every muon """
    def __init__(self, ctx):
        icetray.I3Module.__init__(self, ctx)

    def Configure(self):
        self.n = 0
        self.t0 = time.time()
        self.rss0 = None

    def DAQ(self, frame):
        self.n += 1
        if self.n == 1:
            self.rss0 = rss_mb()  # after the propagators are built and the first event is set up
            print("start RSS {:.0f} MB".format(self.rss0), flush=True)
            print("{:>9} {:>9} {:>9} {:>9} {:>10}".format("muons", "RSS_MB", "dRSS_MB", "KB/muon", "tree_size"), flush=True)
        elif self.n % args.every == 0:
            rss = rss_mb()
            tree = stats["ntree"] / stats["nprop"] if stats["nprop"] else float("nan")
            print("{:>9} {:>9.0f} {:>9.0f} {:>9.2f} {:>10.0f}   {:.0f} s".format(
                self.n, rss, rss - self.rss0, (rss - self.rss0) * 1024 / self.n, tree,
                time.time() - self.t0), flush=True)
        self.PushFrame(frame)


def count_tree(frame):
    """ after propagation. wrapper mode: only sees the events that pass the selection """
    if "I3MCTree" in frame:
        stats["ntree"] += len(frame["I3MCTree"])
        stats["nprop"] += 1


tray = I3Tray()
tray.context["I3RandomService"] = phys_services.I3GSLRandomService(args.seed)
tray.AddModule("I3InfiniteSource", "source", Prefix=params["gcdfile"], Stream=icetray.I3Frame.DAQ)
tray.AddSegment(GenerateCosmicRayMuons, "muongun",
                mctree_name="I3MCTree_preMuonProp", num_events=1e12,
                flux_model=params["model"], gamma_index=params["gamma"], energy_offset=params["offset"],
                energy_min=params["emin"], energy_max=params["emax"],
                cylinder_length=params["length"], cylinder_radius=params["radius"],
                cylinder_x=params["x"], cylinder_y=params["y"], cylinder_z=params["z"],
                inner_cylinder_length=params["length_dc"], inner_cylinder_radius=params["radius_dc"],
                inner_cylinder_x=params["x_dc"], inner_cylinder_y=params["y_dc"], inner_cylinder_z=params["z_dc"],
                use_inner_cylinder=params["deepcore"])
tray.AddModule(Monitor, "monitor")

if args.propagator == "wrapper":
    tray.AddSegment(PropagateMuonsLLP, "propagator",
                    RandomService=tray.context["I3RandomService"],
                    InputMCTreeName="I3MCTree_preMuonProp", OutputMCTreeName="I3MCTree",
                    PROPOSAL_config_SM=params["config_SM"], PROPOSAL_config_LLP=params["config_LLP"],
                    OnlySaveLLPEvents=params["OnlySaveLLPEvents"], only_one_LLP=params["only_one_LLP"],
                    nevents=10**12,  # never stop on events, only on --nmuons
                    gcdfile=params["gcdfile"], both_prod_decay_inside=params["both_prod_decay_inside"],
                    min_LLP_length=params["min_LLP_length"], entry_margin=params["entry_margin"],
                    exit_margin=params["exit_margin"], dirpath=tmp + "/")
else:
    cascade = cmc.I3CascadeMCService(phys_services.I3GSLRandomService(1))
    cascade.SetEnergyThresholdSimulation(1 * I3Units.PeV)
    cascade.SetThresholdSplit(1 * I3Units.TeV)
    cascade.SetMaxMuons(10)
    muon = PROPOSAL.I3PropagatorServicePROPOSAL(config_file=params["config_LLP"])
    pmap = sim_services.I3ParticleTypePropagatorServiceMap()
    for pt in "MuMinus", "MuPlus", "TauMinus", "TauPlus":
        pmap[getattr(dataclasses.I3Particle.ParticleType, pt)] = muon
    for key in sim_services.ShowerParameters.supported_types:
        pmap[key] = cascade
    tray.AddModule("I3PropagatorModule", "propagator",
                   PropagatorServices=pmap, RandomService=tray.context["I3RandomService"],
                   InputMCTreeName="I3MCTree_preMuonProp", OutputMCTreeName="I3MCTree",
                   RNGStateName="I3MCTree_preMuonProp_RNGState")


tray.Add(count_tree, Streams=[icetray.I3Frame.DAQ])

tray.Execute(args.nmuons + 3)  # + G, C, D frames
print("done, last RSS {:.0f} MB".format(rss_mb()))
