#!/bin/bash
# shellcheck disable=SC2016,SC2086

set -o nounset -o errexit -o pipefail
set -o xtrace

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/lib.sh
. "$TESTS_DIR/lib.sh"

SPINRUN_META_SMALL_MEM="${SPINRUN_META_SMALL_MEM:-4096}"
SPINRUN_META_BIG_MEM="${SPINRUN_META_BIG_MEM:-6024}"
# Outer VM for the install tests, which run `make` INSIDE it: sized as the
# inner build VM (SPINRUN_BUILD_MEM, 2048) + the outer guest's RAM-backed
# workspace for downloads/images + OS overhead.
SPINRUN_META_INSTALL_MEM="${SPINRUN_META_INSTALL_MEM:-6144}"
SPINRUN_META_NESTED_MEM="${SPINRUN_META_NESTED_MEM:-2048}"

main() {
    if [ $# -lt 1 ]; then
        error "Usage: $0 <func> [args]"
        exit 1
    fi
    FUNC="$1"
    shift
    if spinrun_run_logged "meta-$FUNC" "$(quote_cmd "$0" "$FUNC" "$@")" "$FUNC" "$@"; then
        echo "$FUNC done successfully" >&2
    else
        exit $?
    fi
}

run_tests_full() {
    testfuncs=$(compgen -A function test_)
    # testfuncs=test_podman_arm
    parallel --gnu --linebuffer -j 1 --halt-on-error 2 --verbose "$@" "set -o nounset -o errexit -o pipefail; $0 {} 2>&1| stdbuf -i0 -o0 -e0 sed 's/\r$//'" ::: $testfuncs
    echo "run_tests_full done - success"
}

run_tests_normal() {
    ./tests/tests-local.sh run_local_all "$@"
    ./tests/tests-vm.sh arm run_vm_big "$@"
    ./tests/tests-vm.sh x86 run_vm_big "$@"
    echo "run_tests_normal done - success"
}

run_tests_native() {
    native_target="$(uname -m | sed -e "s/arm64/arm/; s/aarch64/arm/; s/x86_64/x86/")"
    ./tests/tests-local.sh run_local_all "$@"
    ./tests/tests-vm.sh "$native_target" run_vm_big "$@"
    echo "run_tests_native done - success"
}

test_arm_mini() {
    ./tests/tests-vm.sh arm test_mini
}

test_x86_mini() {
    ./tests/tests-vm.sh x86 test_mini
}

# test_arm_speed() {
# 	./tests/tests-vm.sh arm test_speed
# }

# test_x86_speed() {
# 	./tests/tests-vm.sh x86 test_speed
# }

test_podman_arm() {
    XTRACE=1 ./spinrun-arm "
		podman run mirror.gcr.io/library/ubuntu:24.04 cat /etc/issue
		" | grep "^Ubuntu 24.04"
}

test_podman_x86() {
    XTRACE=1 ./spinrun-x86 "
		podman run mirror.gcr.io/library/ubuntu:24.04 cat /etc/issue
		" | grep "^Ubuntu 24.04"
}

test_arm_inside_arm_vm() {
    XTRACE=1 ./spinrun-arm --qemu-args -m "$SPINRUN_META_SMALL_MEM" -- -v .:/mnt:ro "
		cd /mnt &&
		tests/install-deps.sh test-deps &&
		SPINRUN_MEM=$SPINRUN_META_NESTED_MEM tests/tests-vm.sh arm test_mini
		"
}

test_big_native_inside_native() {
    XTRACE=1 ./spinrun --qemu-args -m "$SPINRUN_META_BIG_MEM" -- -v .:/mnt:ro '
		cd /mnt &&
		tests/install-deps.sh test-deps &&
		SPINRUN_MEM='"$SPINRUN_META_NESTED_MEM"' SPINRUN_SKIP_SPEED_TEST=1 tests/tests-vm.sh "$(uname -m|sed -e "s/aarch64/arm/; s/x86_64/x86/")" run_vm_big '"$(quote_cmd "$@")"

}

test_x86_inside_arm_vm() {
    XTRACE=1 ./spinrun-arm --qemu-args -m "$SPINRUN_META_SMALL_MEM" -- -v .:/mnt:ro "
		cd /mnt &&
		tests/install-deps.sh test-deps &&
		SPINRUN_MEM=$SPINRUN_META_NESTED_MEM tests/tests-vm.sh x86 test_mini
		"
}

test_arm_inside_x86_vm() {
    XTRACE=1 ./spinrun-x86 --qemu-args -m "$SPINRUN_META_SMALL_MEM" -- -v .:/mnt:ro "
		cd /mnt &&
		tests/install-deps.sh test-deps &&
		SPINRUN_MEM=$SPINRUN_META_NESTED_MEM tests/tests-meta.sh test_arm_mini
		"
}

test_x86_inside_x86_vm() {
    XTRACE=1 ./spinrun-x86 --qemu-args -m "$SPINRUN_META_SMALL_MEM" -- -v .:/mnt:ro "
		cd /mnt &&
		tests/install-deps.sh test-deps &&
		SPINRUN_MEM=$SPINRUN_META_NESTED_MEM tests/tests-meta.sh test_x86_mini
		"
}

test_install_inside_arm_vm() {
    XTRACE=1 ./spinrun-arm --qemu-args -m "$SPINRUN_META_INSTALL_MEM" -- -v .:/mnt:ro "SPINRUN_INSTALL_TEST_MEM=$SPINRUN_META_NESTED_MEM /mnt/tests/test-install.sh /mnt/spinrun.tar.gz"
}

test_install_inside_x86_vm() {
    XTRACE=1 ./spinrun-x86 --qemu-args -m "$SPINRUN_META_INSTALL_MEM" -- -v .:/mnt:ro "SPINRUN_INSTALL_TEST_MEM=$SPINRUN_META_NESTED_MEM /mnt/tests/test-install.sh /mnt/spinrun.tar.gz"
}

test_install_inside_native_vm_ubuntu_noble_podman() {
    XTRACE=1 ./spinrun --qemu-args -m "$SPINRUN_META_INSTALL_MEM" -- --volume .:/mnt:ro "
		podman run -e SPINRUN_INSTALL_TEST_MEM=$SPINRUN_META_NESTED_MEM -v /mnt:/mnt mirror.gcr.io/library/ubuntu:24.04 /mnt/tests/test-install.sh /mnt/spinrun.tar.gz
		"
}

test_install_inside_native_vm_ubuntu_resolute_podman() {
    XTRACE=1 ./spinrun --qemu-args -m "$SPINRUN_META_INSTALL_MEM" -- --volume .:/mnt:ro "
		podman run -e SPINRUN_INSTALL_TEST_MEM=$SPINRUN_META_NESTED_MEM -v /mnt:/mnt mirror.gcr.io/library/ubuntu:26.04 /mnt/tests/test-install.sh /mnt/spinrun.tar.gz
		"
}

test_install_inside_native_vm_ubuntu_jammy_podman() {
    XTRACE=1 ./spinrun --qemu-args -m "$SPINRUN_META_INSTALL_MEM" -- --volume .:/mnt:ro "
		podman run -e SPINRUN_INSTALL_TEST_MEM=$SPINRUN_META_NESTED_MEM -v /mnt:/mnt mirror.gcr.io/library/ubuntu:22.04 /mnt/tests/test-install.sh /mnt/spinrun.tar.gz
		"
}

test_install_inside_native_vm_debian_bookworm_podman() {
    XTRACE=1 ./spinrun --qemu-args -m "$SPINRUN_META_INSTALL_MEM" -- --volume .:/mnt:ro "
		podman run -e SPINRUN_INSTALL_TEST_MEM=$SPINRUN_META_NESTED_MEM -v /mnt:/mnt mirror.gcr.io/library/debian:12 /mnt/tests/test-install.sh /mnt/spinrun.tar.gz
		"
}

test_install_inside_native_vm_debian_trixie_podman() {
    XTRACE=1 ./spinrun --qemu-args -m "$SPINRUN_META_INSTALL_MEM" -- --volume .:/mnt:ro "
		podman run -e SPINRUN_INSTALL_TEST_MEM=$SPINRUN_META_NESTED_MEM -v /mnt:/mnt mirror.gcr.io/library/debian:13 /mnt/tests/test-install.sh /mnt/spinrun.tar.gz
		"
}

test_install_inside_native_vm_alpine_3_21_podman() {
    XTRACE=1 ./spinrun --qemu-args -m "$SPINRUN_META_INSTALL_MEM" -- --volume .:/mnt:ro "
		podman run -e SPINRUN_INSTALL_TEST_MEM=$SPINRUN_META_NESTED_MEM -v /mnt:/mnt mirror.gcr.io/library/alpine:3.21 /mnt/tests/test-install.sh /mnt/spinrun.tar.gz
		"
}

test_install_inside_native_vm_alpine_edge_podman() {
    XTRACE=1 ./spinrun --qemu-args -m "$SPINRUN_META_INSTALL_MEM" -- --volume .:/mnt:ro "
		podman run -e SPINRUN_INSTALL_TEST_MEM=$SPINRUN_META_NESTED_MEM -v /mnt:/mnt mirror.gcr.io/library/alpine:edge /mnt/tests/test-install.sh /mnt/spinrun.tar.gz
		"
}

main "$@"
