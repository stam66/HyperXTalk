@echo off
rem Run the probes, the benchmark and some of the engine's own tests with the
rem server engine, and keep the output under out\<label>.
rem
rem   capture before        (with the engine as it is)
rem   capture after         (once the changed engine has been built)
rem
rem Set these first to change the defaults:
rem   HXT_ROOT     the HyperXTalk checkout      (C:\Users\stam\Developer\HyperXTalk)
rem   HXT_ENGINE   the server engine to run     (Debug\server-community.exe in it)
rem   HXT_SCALE    benchmark iteration scale    (0.2)
rem   HXT_REPEATS  benchmark runs               (3)
setlocal
if "%~1"=="" (
  echo usage: capture ^<label^>
  exit /b 1
)
set "LABEL=%~1"
set "HERE=%~dp0"
if not defined HXT_ROOT set "HXT_ROOT=C:\Users\stam\Developer\HyperXTalk"
if not defined HXT_ENGINE set "HXT_ENGINE=%HXT_ROOT%\build-win-x86_64\hyperxtalk\Debug\server-community.exe"
if not defined HXT_SCALE set "HXT_SCALE=0.2"
if not defined HXT_REPEATS set "HXT_REPEATS=3"
if not exist "%HXT_ENGINE%" (
  echo engine not found: %HXT_ENGINE%
  exit /b 1
)
set "OUT=%HERE%out\%LABEL%"
if not exist "%OUT%" mkdir "%OUT%"
echo engine: %HXT_ENGINE%
for %%E in ("%HXT_ENGINE%") do echo built:  %%~tE

echo == probes
set "HXT_HANDLER=runProbe"
for %%P in (numberformat comparisons words frames recursiondepth) do (
  set "HXT_PROBE=%HERE%probes\%%P.hyperxtalkscript"
  "%HXT_ENGINE%" "%HERE%runprobe.lc" > "%OUT%\probe-%%P.txt" 2>&1
  echo    %%P
)

echo == benchmark: %HXT_REPEATS% runs at scale %HXT_SCALE%
set "HXT_PROBE=%HERE%hxtbench.hyperxtalkscript"
set "HXT_HANDLER=runSuite"
set "SCALE=%HXT_SCALE%"
if exist "%OUT%\bench.txt" del "%OUT%\bench.txt"
for /L %%R in (1,1,%HXT_REPEATS%) do (
  "%HXT_ENGINE%" "%HERE%runprobe.lc" >> "%OUT%\bench.txt" 2>&1
  echo    run %%R
)

echo == engine tests
pushd "%HXT_ROOT%\tests"
for %%F in (array chunks control execution logic math strings) do (
  "%HXT_ENGINE%" _testrunner.lc run lcs/core/%%F > "%OUT%\tests-%%F.log" 2>&1
  findstr /b /c:"PASS" /c:"FAIL" /c:"XFAIL" /c:"XPASS" /c:"SKIP" /c:"ERROR" "%OUT%\tests-%%F.log" > "%OUT%\tests-%%F.txt"
  findstr /c:"tests passed" /c:"TESTS FAILED" "%OUT%\tests-%%F.log" >> "%OUT%\tests-%%F.txt"
  echo    %%F
)
popd
echo done: %OUT%
