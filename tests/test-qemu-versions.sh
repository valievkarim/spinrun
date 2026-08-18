#!/bin/bash
# shellcheck disable=SC2016

set -o nounset -o errexit -o pipefail
set -o xtrace

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SPINRUN_BUILD_MEM="${SPINRUN_BUILD_MEM:-2048}"
SPINRUN_MEM="${SPINRUN_MEM:-1024}"

# shellcheck source=tests/lib.sh
. "$ROOT_DIR/tests/lib.sh"

DEFAULT_CASES=(
    "qemu8|ubuntu:24.04|8"
    "qemu9|alpine:3.21|9"
    "qemu10|debian:13|10"
    "qemu11|debian:testing|11"
)

if [ -n "${CONTAINER_RUNTIME:-}" ]; then
    read -r -a RUNTIME <<<"$CONTAINER_RUNTIME"
else
    if command -v docker >/dev/null; then
        RUNTIME=(docker)
    elif command -v podman >/dev/null; then
        RUNTIME=(podman)
    else
        echo "docker or podman is required" >&2
        exit 1
    fi
fi

if [ $# -gt 0 ]; then
    CASES=("$@")
else
    CASES=("${DEFAULT_CASES[@]}")
fi

cd "$ROOT_DIR"
spinrun_run_logged "qemu-version-spinrun-tar" "$(quote_cmd make spinrun.tar.gz)" make spinrun.tar.gz

for qemu_case in "${CASES[@]}"; do
    IFS='|' read -r name image expected_major <<<"$qemu_case"
    case_safe="$(spinrun_log_safe_name "$name-$image")"
    run_args=(run --rm)

    if [ -n "${CONTAINER_PLATFORM:-}" ]; then
        run_args+=(--platform "$CONTAINER_PLATFORM")
    fi

    if [ -e /dev/kvm ]; then
        run_args+=(--device /dev/kvm)
    fi

    mkdir -p "$TEST_LOG_DIR/$case_safe"

    if spinrun_run_logged "qemu-version-$case_safe" "$(quote_cmd "$0" "$qemu_case")" \
        "${RUNTIME[@]}" "${run_args[@]}" \
        -e EXPECTED_QEMU_MAJOR="$expected_major" \
        -e SPINRUN_BUILD_MEM="$SPINRUN_BUILD_MEM" \
        -e SPINRUN_MEM="$SPINRUN_MEM" \
        -e TEST_LOG_DIR="/logs/$case_safe" \
        -v "$TEST_LOG_DIR:/logs" \
        -v "$ROOT_DIR/spinrun.tar.gz:/tmp/spinrun.tar.gz:ro" \
        "$image" \
        sh -lc '
            set -o nounset
            set -o errexit
            set -o xtrace

            mkdir -p /work
            cd /work
            tar -xzf /tmp/spinrun.tar.gz
            cd spinrun

            tests/install-deps.sh test-deps

            qemu_version="$(qemu-system-aarch64 --version | sed -n 1p)"
            qemu-system-x86_64 --version | sed -n 1p || true
            qemu_major="${qemu_version#*version }"
            qemu_major="${qemu_major%%.*}"
            if [ "$qemu_major" != "$EXPECTED_QEMU_MAJOR" ]; then
                echo "expected QEMU major $EXPECTED_QEMU_MAJOR, got: $qemu_version" >&2
                exit 1
            fi

            make clean-all
            make test-native
        '; then
        echo "$name ($image, QEMU $expected_major) done successfully" >&2
    else
        exit $?
    fi

done
