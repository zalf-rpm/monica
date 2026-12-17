rem set MONICA_PARAMETERS environment variable to the location of the monica-parameters folder
set MONICA_PARAMETERS=..\..\monica-parameters

..\..\..\bin\monica-zmq-server --pull bind:tcp://localhost:6666 --push bind:tcp://localhost:7777 

