import icecube
from icecube import dataio, icetray, dataclasses


inputfile="test.i3.gz"

tray = icetray.I3Tray()

tray.AddModule("I3Reader", filename=inputfile)

def add_number(frame):
    frame["test_number"] = dataclasses.I3Double(1.0)
    return True

tray.Add(add_number, Streams=[icetray.I3Frame.DAQ])

tray.Add("I3Writer", filename=inputfile)

tray.Execute()