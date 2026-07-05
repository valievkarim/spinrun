#!/bin/bash

debug() { :; }

error() { (echo "[ERROR] $*" >&2) || true; }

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
