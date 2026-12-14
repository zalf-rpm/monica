@echo off
rem A MONICA server on its own: requests on port 6666, results to port 7777.
cd /d "%~dp0"
..\..\..\bin\monica-zmq-server.exe -bi -i tcp://localhost:6666 -bo -o tcp://localhost:7777
