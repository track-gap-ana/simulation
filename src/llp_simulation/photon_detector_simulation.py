""" Simulate photon propagation and detector response for files with muons already propagated """

import os
import os.path
from datetime import datetime
import icecube

from icecube import icetray, dataclasses, simclasses, dataio
import icecube.icetray
import icecube.dataclasses
import icecube.dataio
import icecube.phys_services

from icecube.simprod.util import SetGPUEnvironmentVariables

from icecube.icetray import I3Tray, I3Units
from icecube.simprod.util import BasicCounter
from icecube.simprod.segments import GenerateCosmicRayMuons, GenerateNaturalRateMuons, PPC, PropagateMuons

from icecube.dataclasses import *
from icecube import clsim
from icecube import polyplopia
from icecube import PROPOSAL
from .PropagateMuonsLLP import PropagateMuonsLLP
from icecube.icetray import I3Frame
from icecube.simprod import segments
from icecube import phys_services
from icecube import sim_services
from icecube import vuvuzela
from icecube import DOMLauncher
from icecube import trigger_sim

from icecube.production_histograms import ProductionHistogramModule
from icecube.production_histograms.histogram_modules.simulation.pmt_response import PMTResponseModule
from icecube.production_histograms.histogram_modules.simulation.dom_mainboard_response import InIceResponseModule
from icecube.production_histograms.histogram_modules.simulation.trigger import TriggerModule
from icecube.production_histograms.histograms.simulation.noise_occupancy import NoiseOccupancy
from icecube.production_histograms.histogram_modules.simulation.mctree_primary import I3MCTreePrimaryModule
from icecube.production_histograms.histogram_modules.simulation.mctree import I3MCTreeModule
from icecube.production_histograms.histogram_modules.simulation.mcpe_module import I3MCPEModule


def configure_tray(tray, params, stats, logger):
    """
    Configures the I3Tray instance: adds modules, segments, services, etc.

    Args:
        tray (I3Tray): the IceProd tray instance
        params (dict): command-line arguments (and default values)
                            referenced as dict entries; see add_args()
        stats (dict): dictionary that collects run-time stats
        logger (logging.Logger): the logger for this script
    """

    if params['gpu'] is not None and params['usegpus']:
        SetGPUEnvironmentVariables(params['gpu'])

    tray.AddModule("I3Reader", FilenameList=[params['gcdfile'], params['inputfile']])

    # Only used when resimulating files that already went through photons + detector
    # (scripts/condor/resimulate-photon-detector/): keep old keys under a new name, drop the
    # old photon/detector output so the modules below can write it again.
    if params.get('rename_keys'):
        tray.AddModule("Rename", "rename_old_keys", Keys=params['rename_keys'])
    if params.get('delete_keys'):
        tray.AddModule("Delete", "delete_old_keys", Keys=params['delete_keys'])

    if params["propagatephotons"]:
        if params["use-clsim"]:
            ### PHOTONS WITH CLSIM ###
            tray.AddSegment(clsim.I3CLSimMakeHits, "makeCLSimHits",
                            GCDFile=params['gcdfile'],
                            RandomService=tray.context["I3RandomService"],
                            UseGPUs=params['usegpus'],
                            UseOnlyDeviceNumber=params['useonlydevicenumber'],
                            UseCPUs=not params['usegpus'],
                            IceModelLocation=os.path.join(params['icemodellocation'], params['icemodel']),
                            DOMEfficiency=params['efficiency'],
                            UseGeant4=False,
                            DOMOversizeFactor=params['oversize'],
                            MCTreeName="I3MCTree",
                            MCPESeriesName=params['photonseriesname'],
                            PhotonSeriesName=params['rawphotonseriesname'],
                            HoleIceParameterization=params['holeiceparametrization'])
        else:
            ### PHOTONS WITH PPC
            tray.AddSegment(segments.PPC.PPCTraySegment, "ppc_photons",
                            GPU=params['gpu'],
                            UseGPUs=params['usegpus'],
                            DOMEfficiency=params['efficiency'],
                            DOMOversizeFactor=params['oversize'],
                            IceModelLocation=params['icemodellocation'],
                            HoleIceParameterization=params['holeiceparametrization'],
                            IceModel=params['icemodel'],
                            volumecyl=params['volumecyl'],
                            gpulib=params['gpulib'],
                            InputMCTree=params['mctreename'],
                            keep_empty_events=params['keepemptyevents'],
                            MCPESeriesName=params['photonseriesname'],
                            tempdir=params['tempdir'])
    else:
        logger.info("Skipping photon propagation.")
        return

    tray.AddModule("MPHitFilter", "hitfilter",
                   HitOMThreshold=1,
                   RemoveBackgroundOnly=False,
                   I3MCPESeriesMapName=params['photonseriesname'])


    ### DETECTOR ###

    mcprescale = params['nproc']+1 if params['mcprescale']==0 else params['mcprescale']
    tray.AddSegment(segments.DetectorSegment, "detector",
                    gcdfile=params['gcdfile'],
                    mctype=params['mctype'],
                    uselineartree=params['uselineartree'],
                    detector_label=params['detectorname'],
                    runtrigger=params['trigger'],
                    filtertrigger=params['filtertrigger'],
                    stats=stats,
                    inice=not params['notinice'],
                    icetop=params['icetop'] or params['notinice'],
                    genie=params['genie'],
                    prescale=params['mcprescale'],
                    lowmem=params['lowmem'],
                    BeaconLaunches=params['beaconlaunches'],
                    TimeShiftSkipKeys=params['timeshiftskipkeys'],
                    SampleEfficiency=params['sampleefficiency'],
                    GeneratedEfficiency=params['generatedefficiency'],
                    RunID=params['runid'],
                    # KeepMCHits=not params['procnum'] % mcprescale,#params['mcprescale'],
                    # KeepPropagatedMCTree=not params['procnum'] % mcprescale,#params['mcprescale'],
                    # KeepMCPulses=not params['procnum'] % mcprescale, #params['mcprescale']
                    KeepMCHits=params['keep_mc_hits'],#params['mcprescale'],
                    KeepPropagatedMCTree=params['keep_mc_tree'],#params['mcprescale'],
                    KeepMCPulses=params['keep_mc_pulses'], #params['mcprescale'])
    )


    if params['enablehistogram'] and params['histogramfilename']:
        tray.AddModule(ProductionHistogramModule,
                       Histograms=[I3MCTreePrimaryModule,
                                   I3MCTreeModule,
                                   I3MCPEModule,
                                   PMTResponseModule,
                                   InIceResponseModule,
                                   TriggerModule,
                                   NoiseOccupancy],
                       OutputFilename=params['histogramfilename'])
