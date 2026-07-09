#!/bin/sh

set -o nounset -o errexit
set -o xtrace
trap 'trap - INT; kill -s INT "$$"' INT

TARBALL="$1"
SPINRUN_INSTALL_TEST_MEM="${SPINRUN_INSTALL_TEST_MEM:-2048}"

cd /root
tar -xf "$TARBALL"
cd spinrun
tests/install-deps.sh build-deps
make
make install
make clean-all
spinrun-x86 --qemu-args -m "$SPINRUN_INSTALL_TEST_MEM" -- uname
spinrun-arm --qemu-args -m "$SPINRUN_INSTALL_TEST_MEM" -- uname
make uninstall

echo "TEST SET: install - SUCCESS"
