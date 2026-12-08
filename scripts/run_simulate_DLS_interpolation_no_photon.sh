

# eval $(/cvmfs/icecube.opensciencegrid.org/py3-v4.3.0/setup.sh)

# enter icetray and virtual environment, then run script
/data/user/axelpo/i3/icetray-HNL-with-interpolate-DLS/build/env-shell.sh << EOF
source /data/user/axelpo/track-gap-ana/simulation/.venv/bin/activate
python run_llp_simulation.py --default-config ../configs/sim-settings/default_condor.yaml --custom-config ../configs/sim-settings/custom_test_DLS_interpolation.yaml

EOF