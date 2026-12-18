<!-- The description of zalfrpm/monica-cluster on Docker Hub, kept up to date by hand:
     paste this file into "Repository overview" there when it changes. -->

MONICA - "The Model for Nitrogen and Carbon in Agro-ecosystems"
-Leibniz Centre for Agricultural Landscape Research (ZALF)-

This image runs MONICA for cluster calculations: an input proxy, an output
proxy and an adjustable number of MONICA worker processes (ZeroMQ), managed by
supervisord.

## Tags

| Tags | MONICA |
|---|---|
| `4.x` (e.g. `4.0.0`) | **MONICA 4**, the reimplementation in [Odin](https://odin-lang.org): branch [`main`](https://github.com/zalf-rpm/monica/tree/main). Reads MONICA 4's format 2 and MONICA 3's input; the same results as MONICA 3 for the same input. |
| `3.x` (e.g. `3.7.5.last_before_monica_4`) | **MONICA 3**, the C++ version: branch [`monica_cpp_legacy`](https://github.com/zalf-rpm/monica/tree/monica_cpp_legacy) (bug fixes only). |

There is no `latest` tag: use a version.

## Use

```
docker run -p 6666:6666 -p 7777:7777 -e monica_instances=4 zalfrpm/monica-cluster:4.0.0
```

Send the simulations (MONICA's JSON env) to port `6666` (the producer port,
ZeroMQ PUSH), receive the results on port `7777` (the consumer port, ZeroMQ
PULL). The 4.x images are a drop-in for the 3.x ones: same layout
(`/run/monica`), environment variables and ports.

| Variable | Default | |
|---|---|---|
| `monica_instances` | `3` | the number of MONICA worker processes |
| `monica_producer_port` | `6666` | where the simulations come in |
| `monica_consumer_port` | `7777` | where the results go out |
| `monica_intern_in_port`, `monica_intern_out_port` | `6677`, `7788` | between the proxies and the workers |
| `monica_autostart_proxies`, `monica_autostart_worker` | `true` | |

## Documentation

- MONICA 4: https://zalf-rpm.github.io/monica-documentation/ (running MONICA
  as a server: User Guide, "MONICA as a ZeroMQ or Cap'n Proto server")
- MONICA 3: https://zalf-rpm.github.io/monica-documentation/3.7/
- Building the image: [`docs/how-to-build.md`](https://github.com/zalf-rpm/monica/blob/main/docs/how-to-build.md#docker)
