#!/bin/bash

set -o nounset -o errexit -o pipefail
[ "${XTRACE:-0}" = "1" ] && set -o xtrace

trap 'trap - INT; kill -s INT "$$"' INT

if [ "$#" -ne 3 ]; then
    echo "Usage: $0 <download-dir> <base-initramfs> <initramfs-out>" >&2
    exit 1
fi

DL_DIR="$1"
BASE_INITRAMFS="$2"
INITRAMFS_DST="$3"

ORIG_DIR="$(pwd)"
TMP_PARENT="${SPINRUN_BUILD_TMPDIR:-${TMPDIR:-/tmp}}"
mkdir -p "${TMP_PARENT}"
TMP_DIR="$(mktemp -d "${TMP_PARENT%/}/spinrun-final-initramfs.XXXXXXXXXX")"
TARGET_DIR="${TMP_DIR}/target"
OUT_DIR="${TMP_DIR}/out"

trap 'rm -rf "${TMP_DIR}"; trap - INT; kill -s INT "$$"' INT
trap 'rm -rf "${TMP_DIR}"' EXIT

case "$DL_DIR" in
    /*)
        case "$DL_DIR" in
            "$ORIG_DIR"/*) DL_DIR_REL="${DL_DIR#"$ORIG_DIR"/}" ;;
            *)
                echo "download dir must be inside the current repository: $DL_DIR" >&2
                exit 1
                ;;
        esac
        ;;
    ./*) DL_DIR_REL="${DL_DIR#./}" ;;
    *) DL_DIR_REL="$DL_DIR" ;;
esac

mkdir -p "$TARGET_DIR" "$OUT_DIR" "$(dirname "$INITRAMFS_DST")"
cp "${DL_DIR}/arch.txt" "${TARGET_DIR}/arch.txt"
cp "${DL_DIR}/vmlinuz-virt" "${TARGET_DIR}/vmlinuz"
cp "$BASE_INITRAMFS" "${TARGET_DIR}/initramfs"

guest_dl_dir="/src/$DL_DIR_REL"
# The package list is defined in the Makefile (INITRAMFS_PACKAGES ?= ...) and
# passed down; explicitly empty is allowed (minimal image). Running this script
# standalone requires setting it, so a bare run cannot silently drop packages.
# (Explicit check: a ${VAR?msg} abort loses its exit status through the EXIT
# trap on bash 3.2.)
if [ -z "${INITRAMFS_PACKAGES+set}" ]; then
    echo "set INITRAMFS_PACKAGES (see Makefile); use \"\" for a minimal image" >&2
    exit 1
fi
guest_packages="$INITRAMFS_PACKAGES"
guest_tmpdir="${SPINRUN_GUEST_BUILD_TMPDIR:-/tmp/spinrun-build}"

guest_cmd="$(printf 'apk add bash cpio zstd squashfs-tools && mkdir -p %q && cd /src && SPINRUN_BUILD_TMPDIR=%q INITRAMFS_PACKAGES=%q bash ./build-base-initramfs.sh %q /out/initramfs' "$guest_tmpdir" "$guest_tmpdir" "$guest_packages" "$guest_dl_dir")"

SPINRUN_TARGET_DIR="$TARGET_DIR" ./spinrun \
    -v "$ORIG_DIR:/src:ro" \
    -v "$OUT_DIR:/out" \
    --qemu-args -m "${SPINRUN_BUILD_MEM:-2048}" -- \
    "$guest_cmd"

cp "${OUT_DIR}/initramfs" "$INITRAMFS_DST"
echo "Built final initramfs image: ${INITRAMFS_DST}"
