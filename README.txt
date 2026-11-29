HyperXTalk interpreter speed-ups: checking a build on another platform
======================================================================

Everything here runs with the server engine (server-community), which is the
same interpreter as the IDE engine and writes plain text to a file.

  capture.sh  <label>   capture.cmd <label>     probes + benchmark + engine tests -> out/<label>
  compare.sh  <a> <b>   compare.cmd <a> <b>     are probes and tests identical? how much faster?

  probes/                    the five probe stacks
  hxtbench.hyperxtalkscript  the benchmark suite
  runprobe.lc                loads a stack and calls runProbe / runSuite in it
  benchcompare.lc            prints the before/after table
  expected/                  the frames probe's output from an unmodified Mac engine

Order of work:

  1. capture before          with an engine built from the tree as it is
  2. apply the changes, build
  3. capture after
  4. compare before after

Linux and macOS: set HXT_ROOT to the HyperXTalk checkout first (the newest
server-community under it is used unless HXT_ENGINE names one).
Windows: the .cmd files default to C:\Users\stam\Developer\HyperXTalk and
its Debug server engine, at one fifth scale because that build is slow.

Probe and test output must be identical before and after. A probe that could
not run says UNCAUGHT or KILLED in its output and is listed by compare.
