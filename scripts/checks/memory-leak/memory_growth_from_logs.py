""" Check from the condor logs whether the memory of the muon jobs grows linearly with run time.

Prints the memory growth (MB/h) in each quarter of every job that ran at least --min-hours.
Four similar numbers = linear in time, uneven numbers = growth in bursts, ~0 = no leak.

Only reads muon.log.<cluster>.<proc> and llp_counter.json, so it needs no icetray. Condor samples
the memory every ~5 min at most, so short jobs can't be checked.

  python3 memory_growth_from_logs.py <griddir> [--logdir /scratch/axelpo/] [--min-hours 1]
"""
import argparse
import glob
import json
import os
import re
from datetime import datetime

EVENT  = re.compile(r"(\d{3}) \(\S+\) (\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)")
MEMORY = re.compile(r"\s*(\d+)\s+-\s+MemoryUsage of job \(MB\)")


def read_log(log):
    """ [(hours since start, MB)] of the last run of the job, and whether it terminated by itself """
    start = last = None
    samples, done = [], False
    with open(log, errors="replace") as f:
        for line in f:
            m = EVENT.match(line)
            if m:
                last = datetime.strptime(m.group(2), "%Y-%m-%d %H:%M:%S")
                if m.group(1) == "001": # job executing, (re)start
                    start, samples, done = last, [], False
                elif m.group(1) == "005": # job terminated
                    done = True
                continue
            m = MEMORY.match(line)
            # skip the sample from the first seconds, before the tables are loaded
            if m and start and (last - start).total_seconds() > 120:
                samples.append(((last - start).total_seconds() / 3600, int(m.group(1))))
    return samples, done


def growth_per_quarter(samples):
    total = samples[-1][0]
    def mem_at(x): # last sample at or before time x
        return ([samples[0][1]] + [mb for h, mb in samples if h <= x + 1e-9])[-1]
    return [(mem_at(total*(i+1)/4) - mem_at(total*i/4)) / (total/4) for i in range(4)]


parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
parser.add_argument("griddir", help="grid folder with one <model>.mass-...<cluster>/ folder per grid point")
parser.add_argument("--logdir", default="/scratch/axelpo/", help="folder with muon.log.<cluster>.<proc>")
parser.add_argument("--min-hours", type=float, default=1.0, help="only jobs that ran at least this long")
args = parser.parse_args()

print("memory growth (MB/h) in each quarter of the run, jobs >= {:g} h".format(args.min_hours))
print("{:>9} {:>4} {:>6} {:>7} {:>7} {:>7} {:>7} {:>7} {:>7}  {}".format(
      "cluster", "proc", "hours", "startGB", "Q1", "Q2", "Q3", "Q4", "endGB", "finished"))
for dataset in sorted(glob.glob(os.path.join(args.griddir, "*.mass-*"))):
    cluster = dataset.split(".")[-1]
    logs = glob.glob(os.path.join(args.logdir, "muon.log.{}.*".format(cluster)))
    for log in sorted(logs, key=lambda f: int(f.split(".")[-1])):
        proc = int(log.split(".")[-1])
        samples, done = read_log(log)
        if len(samples) < 5 or samples[-1][0] < args.min_hours:
            continue
        finished = "yes" if done else "no"
        # job dirs are zero-padded in newer sets and not in older ones
        for name in (str(proc).zfill(6), str(proc)):
            counter = os.path.join(dataset, "LLPSimulation.{}.{}".format(cluster, name), "llp_counter.json")
            if os.path.exists(counter):
                with open(counter) as f:
                    finished += ", {} events".format(json.load(f).get("nevents"))
                break
        print("{:>9} {:>4} {:6.1f} {:7.1f} {:7.0f} {:7.0f} {:7.0f} {:7.0f} {:7.1f}  {}".format(
              cluster, proc, samples[-1][0], samples[0][1]/1024, *growth_per_quarter(samples),
              samples[-1][1]/1024, finished))
