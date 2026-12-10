# Hohenfinow2: requests to a MONICA server

A producer sends simulations to a MONICA server, the server runs them and
sends the results on to a consumer:

    run-producer.py --(port 6666)--> monica-zmq-server --(port 7777)--> run-consumer.py

| file | |
|---|---|
| `request-min.json` | the request: winter wheat after winter wheat, in format 2 |
| `climate-min.csv` | the weather, sent inline with the request (`climate.text`) |
| `python/run-producer.py` | sends one request per sowing year (`years=1991,1992`) |
| `python/run-consumer.py` | writes each result's output events as CSV files to `python/out/` |
| `python/run_pipeline.sh`, `.cmd` | starts all three and stops the server at the end |
| `python/start_monica_server.sh`, `.cmd` | only the server |

A request is a format 2 document - the same as a file for `monica-run` - with
what the server can't read itself inline. The parameter sets it includes
(`{"include": "crops/wheat.json"}`) the server reads from its
`monica-parameters/`. The reply has the request's `custom_id` as `customId`.

The scripts need Python 3.11+ with `pyzmq` and `zalfmas-common`:

    cd python
    pixi run pipeline            (with pixi: https://pixi.sh)

or in an environment of your own:

    pip install pyzmq zalfmas-common
    ./run_pipeline.sh 1991,1992,1993        (Windows: run_pipeline.cmd 1991,1992,1993)

To run the parts yourself, each in a console of its own:

    ./start_monica_server.sh
    python run-consumer.py count=3
    python run-producer.py years=1991,1992,1993
