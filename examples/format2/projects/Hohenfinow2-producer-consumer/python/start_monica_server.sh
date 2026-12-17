#!/bin/sh
# A MONICA server on its own: requests on port 6666, results to port 7777.
cd "$(dirname "$0")" || exit 1
exec ../../../bin/monica-zmq-server --pull bind:tcp://localhost:6666 --push bind:tcp://localhost:7777
