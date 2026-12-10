@echo off
rem The whole pipeline: a MONICA server, the consumer, the producer. The
rem server is stopped when the consumer has all results (in out\).
rem
rem     run_pipeline.cmd [years]      e.g. run_pipeline.cmd 1991,1992,1993
rem
rem Needs python with pyzmq and zalfmas-common (pixi run, pip install ., ...).
cd /d "%~dp0"
set YEARS=%~1
if "%YEARS%"=="" set YEARS=1991,1992,1993
set COUNT=0
for %%y in (%YEARS%) do set /a COUNT+=1

start "monica server" ..\..\..\bin\monica-zmq-server.exe -bi -i tcp://localhost:6666 -bo -o tcp://localhost:7777
start "monica producer" python run-producer.py years=%YEARS%
python run-consumer.py count=%COUNT%
taskkill /F /FI "WINDOWTITLE eq monica server*" >nul 2>&1
taskkill /F /IM monica-zmq-server.exe >nul 2>&1
