#!/bin/bash
# shellcheck disable=SC2016

set -o nounset -o errexit -o pipefail
set -o xtrace

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tests/lib.sh
. "$ROOT_DIR/tests/lib.sh"

SPINRUN_BUILD_MEM="${SPINRUN_BUILD_MEM:-2048}"
SPINRUN_MEM="${SPINRUN_MEM:-1024}"

DEFAULT_IMAGES=(
    "ubuntu:22.04"
    "ubuntu:24.04"
    "ubuntu:26.04"
    "debian:12"
    "debian:13"
    "debian:testing"
    "alpine:3.21"
    "alpine:3.22"
)

container_runtime() {
    if [[ -n "${CONTAINER_RUNTIME:-}" ]]; then
        read -r -a RUNTIME <<<"$CONTAINER_RUNTIME"
    elif command -v docker >/dev/null; then
        RUNTIME=(docker)
    elif command -v podman >/dev/null; then
        RUNTIME=(podman)
    else
        echo "docker or podman is required" >&2
        return 1
    fi
}

run_distro_case() {
    local image="$1"
    local image_safe
    local run_args

    image_safe="$(spinrun_log_safe_name "$image")"
    mkdir -p "$TEST_LOG_DIR/distro-$image_safe"
    run_args=(run --rm)

    if [[ -n "${CONTAINER_PLATFORM:-}" ]]; then
        run_args+=(--platform "$CONTAINER_PLATFORM")
    fi

    if [[ -e /dev/kvm ]]; then
        run_args+=(--device /dev/kvm)
    fi

    spinrun_run_logged "distro-$image_safe" "$(quote_cmd "$0" "$image")" \
        "${RUNTIME[@]}" "${run_args[@]}" \
        -e SPINRUN_BUILD_MEM="$SPINRUN_BUILD_MEM" \
        -e SPINRUN_MEM="$SPINRUN_MEM" \
        -e TEST_LOG_DIR="/logs/distro-$image_safe" \
        -v "$ROOT_DIR:/work" \
        -v "$TEST_LOG_DIR:/logs" \
        "$image" \
        sh -lc '
            set -o nounset
            set -o errexit
            set -o xtrace

            cd /work
            cat /etc/os-release
            uname -a
            tests/install-deps.sh test-deps
            qemu-system-aarch64 --version | sed -n 1p
            qemu-system-x86_64 --version | sed -n 1p
            make clean-all
            make test-native
            tests/test-install.sh "$PWD/spinrun.tar.gz"
        '
}

main() {
    local image
    local failures=0

    cd "$ROOT_DIR"
    container_runtime

    if [[ $# -gt 0 ]]; then
        IMAGES=("$@")
    else
        IMAGES=("${DEFAULT_IMAGES[@]}")
    fi

    for image in "${IMAGES[@]}"; do
        if run_distro_case "$image"; then
            echo "$image done successfully" >&2
        else
            failures=$((failures + 1))
            if [[ "${SPINRUN_KEEP_GOING:-0}" != 1 ]]; then
                return 1
            fi
        fi
    done

    if ((failures != 0)); then
        echo "$failures distro case(s) failed" >&2
        return 1
    fi
}

main "$@"
