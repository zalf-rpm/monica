#!/bin/sh
./run/monica/monica-zmq-proxy --sockets pull-push --frontend 7788 --backend 7777 &
./run/monica/monica-zmq-proxy --sockets pull-push --frontend 6666 --backend 6677 &
./run/monica/monica-zmq-server --pull tcp://localhost:6677 --push tcp://localhost:7788
