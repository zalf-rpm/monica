// MONICA's version, which every program prints (--version). A release build
// sets it: MONICA_VERSION=4.0.1 pixi run build-standalone (tools/odinw.py
// passes -define:MONICA_VERSION=...; .github/workflows/release.yml does it).
package version

VERSION :: #config(MONICA_VERSION, "4.0.0-dev")
