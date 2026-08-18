#!/bin/sh
# must be compatible with bash, busybox ash (in Alpine), dash (in Ubuntu docker)
# shellcheck disable=SC1091

set -o nounset -o errexit
set -o xtrace
trap 'trap - INT; kill -s INT "$$"' INT

target="$1"
if [ "$target" != "build-deps" ] && [ "$target" != "test-deps" ]; then
    echo "usage: $0 test-deps|build-deps"
    exit 1
fi

if [ "$(uname)" = "Darwin" ]; then
    brew install qemu squashfs zstd
    if [ "$target" = "test-deps" ]; then
        brew install coreutils parallel pv
    fi

else
    . /etc/os-release
    if [ "$ID" = "alpine" ]; then
        apk add bash make rsync tar squashfs-tools zstd qemu-system-aarch64 qemu-system-x86_64 curl
        if [ "$target" = "test-deps" ]; then
            apk add coreutils parallel pv
        fi
    elif [ "$ID" = "ubuntu" ] && [ "${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}" = "jammy" ]; then
        apt-get update
        apt-get install --no-install-recommends -y software-properties-common gnupg
        add-apt-repository -y ppa:canonical-server/server-backports
        apt-get install --no-install-recommends -y qemu-system make rsync tar squashfs-tools zstd cpio curl ca-certificates procps
        if [ "$target" = "test-deps" ]; then
            apt-get install -y --no-install-recommends time parallel pv
        fi
    elif [ "$ID" = "ubuntu" ]; then
        apt-get update
        apt-get install -y --no-install-recommends qemu-system make rsync tar squashfs-tools zstd cpio curl ca-certificates procps
        if [ "$target" = "test-deps" ]; then
            apt-get install -y --no-install-recommends time parallel pv
        fi
    elif [ "$ID" = "debian" ] && [ "${VERSION_ID:-}" != "" ] && [ "${VERSION_ID%%.*}" = "12" ]; then
        echo 'deb http://deb.debian.org/debian bookworm-backports main' | tee /etc/apt/sources.list.d/bookworm-backports.list
        apt-get update
        apt-get install --no-install-recommends -y make rsync tar squashfs-tools zstd cpio curl ca-certificates procps
        apt-get install --no-install-recommends -y -t bookworm-backports qemu-system
        if [ "$target" = "test-deps" ]; then
            apt-get install -y --no-install-recommends time parallel pv
        fi
    elif [ "$ID" = "debian" ]; then
        apt-get update
        apt-get install --no-install-recommends -y qemu-system make rsync tar squashfs-tools zstd cpio curl ca-certificates procps
        if [ "$target" = "test-deps" ]; then
            apt-get install -y --no-install-recommends time parallel pv
        fi
    else
        echo "unknown os"
        exit 1
    fi
fi
