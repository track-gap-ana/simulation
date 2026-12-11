#!/bin/bash
# Same four memory tests as run_memleak_tests.sh, but for a config whose jobs finish fine.
# Compare the KB/muon of the two summaries:
#   good point about the same as the bad one -> every muon leaks, the good jobs just finish
#                                               before it matters
#   good point much lower                    -> the leak depends on the lifetime / bias
#
#   ./run_memleak_tests_good_point.sh           grid point with the same mass and settings as the
#                                               bad one, only eps and bias differ (tau = 1e-10 s)
#   ./run_memleak_tests_good_point.sh uniform   DLSUniformDecay. Other mass, spectrum and min gap
#                                               too, so less directly comparable.
#
# NMUONS, EVERY and OUTDIR work as in run_memleak_tests.sh.

# ======================= EDIT ME =======================
REPODIR=/data/user/axelpo/track-gap-ana/simulation/
CONFIGDIR=${REPODIR}configs/sim-settings/
# =======================================================

case "${1:-grid}" in
    grid)
        # cluster 38123158 in the dec26 grid: all 10 jobs finished, ~120 muons per saved event
        export SIMCONFIGFILE=${CONFIGDIR}grid/grid_26_11_26/grid/mass_0.107_eps_7.34e-05_bias_9.26e+05.yaml
        export DEFAULTSIMCONFIGFILE=${CONFIGDIR}grid/grid_26_11_26/default_grid_50m_mingap_100m_margins.yaml
        ;;
    uniform)
        # same configs as ExecuteMuon_uniform_decay_TEMPLATE.sh
        export SIMCONFIGFILE=${CONFIGDIR}condor_uniform_decay_250m_gap_cut.yaml
        export DEFAULTSIMCONFIGFILE=${CONFIGDIR}default_condor.yaml
        ;;
    *)
        echo "usage: $0 [grid|uniform]" >&2; exit 1 ;;
esac
export OUTDIR=${OUTDIR:-$PWD/memleak_good_${1:-grid}_$(date +%y%m%d_%H%M%S)/}

exec "${REPODIR}scripts/checks/memory-leak/run_memleak_tests.sh"
