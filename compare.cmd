@echo off
rem Compare two captures: probe and test output must be the same byte for
rem byte; the benchmark is shown as best time per benchmark and speed-up.
rem
rem   compare before after
setlocal
if "%~2"=="" (
  echo usage: compare ^<before label^> ^<after label^>
  exit /b 1
)
set "HERE=%~dp0"
set "A=%HERE%out\%~1"
set "B=%HERE%out\%~2"
if not defined HXT_ROOT set "HXT_ROOT=C:\Users\stam\Developer\HyperXTalk"
if not defined HXT_ENGINE set "HXT_ENGINE=%HXT_ROOT%\build-win-x86_64\hyperxtalk\Debug\server-community.exe"

echo == probes and tests
for %%F in ("%A%\probe-*.txt" "%A%\tests-*.txt") do (
  if not exist "%B%\%%~nxF" (
    echo %%~nxF: missing in %~2
  ) else (
    fc /b "%%F" "%B%\%%~nxF" > nul && (echo %%~nxF: identical) || (echo %%~nxF: DIFFERENT)
  )
)
echo == probes that failed to run, if any, are listed here:
findstr /m /c:"UNCAUGHT" "%A%\probe-*.txt" "%B%\probe-*.txt"
echo == test totals after
findstr /c:"tests passed" /c:"TESTS FAILED" "%B%\tests-*.txt"

echo == benchmark, nanoseconds per operation
set "HXT_BEFORE=%A%\bench.txt"
set "HXT_AFTER=%B%\bench.txt"
"%HXT_ENGINE%" "%HERE%benchcompare.lc"
