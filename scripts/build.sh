#!/usr/bin/env bash
# Builds the firmware into build/pico2-ice-usb-dfu.uf2.
#
# Needs cmake, a C compiler for the host (pico-sdk builds picotool with
# it) and the Arm GNU toolchain (arm-none-eabi-gcc) on the PATH.
#
#   scripts/build.sh [version]    version defaults to "local"
set -euo pipefail

cd "$(dirname "$0")/.."
version="${1:-local}"

git submodule update --init lib/pico-sdk lib/tinyusb

cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DFIRMWARE_VERSION="$version"
cmake --build build --parallel

echo "Built build/pico2-ice-usb-dfu.uf2 (version $version)"
