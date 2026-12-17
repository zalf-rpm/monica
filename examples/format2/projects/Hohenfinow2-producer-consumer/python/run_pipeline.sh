#!/bin/sh
# The whole pipeline: a MONICA server, the consumer, the producer. The server
# is stopped when the consumer has all results (in out/).
#
#     ./run_pipeline.sh [years]      e.g. ./run_pipeline.sh 1991,1992,1993
#
# Needs python with pyzmq and zalfmas-common (pixi run, pip install ., ...).
cd "$(dirname "$0")" || exit 1
YEARS=${1:-1991,1992,1993}
COUNT=$(echo "$YEARS" | tr ',' '\n' | grep -c .)

../../../bin/monica-zmq-server --pull bind:tcp://localhost:6666 --push bind:tcp://localhost:7777 &
SERVER=$!
trap 'kill $SERVER 2>/dev/null' EXIT INT TERM

python run-consumer.py count="$COUNT" &
CONSUMER=$!
python run-producer.py years="$YEARS"
wait $CONSUMER
