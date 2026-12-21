@echo off
rem Build Z-Police: regenerate tables, assemble to zpolice.nex
rem Optional:  build run       -> also launch in CSpect, with sound
rem            build run mute  -> launch it with the sound off (CSpect -sound)
rem            build test      -> also run the regression tests
rem                               (tests\run_tests.py) after assembling; without
rem                               test they're skipped.  e.g. build run test
rem            build release   -> then a release build in release\: no debug
rem                               keys, load-out or upgrades (the tests run on
rem                               the debug build first; release_check on it).
rem                               With run (and mute) it launches that one
rem            (without release, the build is also bundled into debug\: the
rem             game, its map and symbols, ZPDATA and the manual, as release\
rem             is: tools\make_release.py debug.  Both also get pi\: the Pi
rem             accelerator's C source and piaccel.sh, docs\PI_HOWTO.md)
rem            The game's name follows the build: zpolice, zpolice_hw
rem            (hardware), zpolice_pi (pi), zpolice_pihw (both), with its .nex,
rem            .map, .sym and .txt (zpolice.asm's SAVENEX and CSPECTMAP)
rem            build hardware  -> for a real Next: -DREAL_HARDWARE, so DMA+ is
rem                               used and core 3.03.00 needed.  CSpect has no
rem                               DMA+, so run is ignored.  Also:
rem                               build release hardware
rem            build pi        -> -DPI_ACCEL: a Pi on the accelerator header
rem                               does the city's maths (pi\piaccel,
rem                               docs\PIACCEL.md); the .nex needs a 2MB
rem                               Next.  Also: build hardware pi
setlocal
cd /d "%~dp0"
set SJASM=C:\CSpect\sjasmplus.exe
set CSPECT=C:\CSpect\CSpect.exe

set TESTS=0
set RELEASE=0
set RUN=
set MUTE=
set HW=
set PI=
for %%a in (%*) do (
    if /i "%%a"=="test" set TESTS=1
    if /i "%%a"=="release" set RELEASE=1
    if /i "%%a"=="hardware" set HW=-DREAL_HARDWARE
    if /i "%%a"=="pi" set PI=-DPI_ACCEL
    if /i "%%a"=="run" set RUN=run
    if /i "%%a"=="mute" set MUTE=-sound
)

set DEFS=%HW% %PI%
set NAME=zpolice
if not "%HW%"=="" if not "%PI%"=="" set NAME=zpolice_pihw
if not "%HW%"=="" if "%PI%"=="" set NAME=zpolice_hw
if "%HW%"=="" if not "%PI%"=="" set NAME=zpolice_pi
if not "%HW%"=="" if not "%RUN%"=="" (
    echo A hardware build uses DMA+, which CSpect doesn't have: not launching it
    set RUN=
)

python gengraphics.py || exit /b 1
python gentables.py || exit /b 1
python tools\pi_shar.py || exit /b 1
python tools\pi_build.py || exit /b 1
"%SJASM%" --zxnext --nologo %DEFS% --sym=%NAME%.sym  --msg=all --color=auto --lst=%NAME%.txt zpolice.asm || exit /b 1

rem The program that fetches the Pi's log to the SD card (docs\PI_HOWTO.md)
if not "%PI%"=="" "%SJASM%" --zxnext --nologo --sym=getlog.sym getlog.asm || exit /b 1

if "%TESTS%"=="1" python tests\run_tests.py || exit /b 1

if "%RELEASE%"=="1" goto release
python tools\make_release.py debug %NAME% || exit /b 1
if "%RUN%"=="run" "%CSPECT%" -w3 -zxnext -s28 -debug %MUTE% -rewind -nextrom -nodelay -map=%NAME%.map "%~dp0%NAME%.nex"
exit /b 0

:release
if not exist release_tmp mkdir release_tmp
"%SJASM%" --zxnext --nologo -DRELEASE %DEFS% --sym=release_tmp\zpolice.sym --msg=all --color=auto --lst=release_tmp\zpolice.txt zpolice.asm || exit /b 1
python tools\make_release.py || exit /b 1
python tests\release_check.py
if errorlevel 1 (
    rmdir /s /q release
    echo The release failed its check: release\ removed
    exit /b 1
)
cd /d "%~dp0release"
if "%RUN%"=="run" "%CSPECT%" -w3 -zxnext -s28 %MUTE% -nextrom -nodelay "%~dp0release\zpolice.nex"
exit /b 0
