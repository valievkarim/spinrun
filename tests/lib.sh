#!/bin/bash

debug() { :; }

error() { (echo "[ERROR] $*" >&2) || true; }

spinrun_log_init() {
    local log_root

    if [[ -z "${TEST_LOG_DIR:-}" ]]; then
        if [[ -n "${TEST_LOG_ROOT:-}" ]]; then
            log_root="$TEST_LOG_ROOT"
        elif [[ -n "${ROOT_DIR:-}" ]]; then
            log_root="$ROOT_DIR/tmp/test-logs"
        else
            log_root="tmp/test-logs"
        fi
        TEST_LOG_DIR="$log_root/$(date +%Y%m%d-%H%M%S)-$$"
    fi

    mkdir -p "$TEST_LOG_DIR"
    export TEST_LOG_DIR
}

spinrun_log_safe_name() {
    local name="$1"

    name="${name//\//-}"
    name="${name//:/-}"
    name="${name// /-}"
    name="${name//[^A-Za-z0-9_.-]/-}"
    printf '%s' "$name"
}

spinrun_log_path() {
    local label
    local safe
    local log
    local idx

    label="$1"
    safe="$(spinrun_log_safe_name "$label")"
    log="$TEST_LOG_DIR/$safe.log"
    idx=2
    while [[ -e "$log" ]]; do
        log="$TEST_LOG_DIR/$safe-$idx.log"
        idx=$((idx + 1))
    done
    printf '%s' "$log"
}

spinrun_log_metadata() {
    local log="$1"
    local label="$2"
    local rerun="$3"
    shift 3

    {
        echo "date: $(date 2>/dev/null || true)"
        echo "pwd: $PWD"
        echo "label: $label"
        echo "command: $(quote_cmd "$@")"
        echo "rerun: $rerun"
        echo "uname: $(uname -a 2>/dev/null || true)"
        echo "git_head: $(git rev-parse HEAD 2>/dev/null || true)"
        echo "git_status:"
        git status --short 2>/dev/null || true
        if command -v qemu-system-aarch64 >/dev/null; then
            echo "qemu-system-aarch64: $(qemu-system-aarch64 --version 2>/dev/null | sed -n '1p' || true)"
        fi
        if command -v qemu-system-x86_64 >/dev/null; then
            echo "qemu-system-x86_64: $(qemu-system-x86_64 --version 2>/dev/null | sed -n '1p' || true)"
        fi
        if command -v docker >/dev/null; then
            echo "docker: $(docker --version 2>/dev/null || true)"
        fi
        if command -v podman >/dev/null; then
            echo "podman: $(podman --version 2>/dev/null || true)"
        fi
        echo "environment:"
        env | grep -E '^(SPINRUN|TEST)_' | sort || true
        echo "--- output ---"
    } >"$log"
}

spinrun_log_failure() {
    local label="$1"
    local ret="$2"
    local log="$3"
    local rerun="$4"

    {
        echo "FAILED: $label"
        echo "EXIT: $ret"
        echo "LOG: $log"
        echo "RERUN: $rerun"
        echo "--- log tail ---"
        tail -200 "$log" 2>/dev/null || true
    } >&2
}

spinrun_run_logged() {
    local label="$1"
    local rerun="$2"
    local log
    local ret

    shift 2
    spinrun_log_init
    log="$(spinrun_log_path "$label")"
    spinrun_log_metadata "$log" "$label" "$rerun" "$@"

    set +o errexit
    "$@" 2>&1 | tee -a "$log"
    ret=${PIPESTATUS[0]}
    set -o errexit

    if ((ret != 0)); then
        spinrun_log_failure "$label" "$ret" "$log" "$rerun"
    fi

    return "$ret"
}

spinrun_log_init

quote_cmd() {
    # should support gnu sed, macOS sed, busybox sed
    (
        set -x
        : "$@"
    ) 2>&1 | sed -n '/^++* : /,$p' | sed '1s/^++* : //'
}

test() {
    if command test "$@"; then
        return 0
    else
        tt="$(quote_cmd "$@")"
        printf '\033[31mtest failed:\033[0m test %s\n' "$tt" >&2
        return 1
    fi
}
