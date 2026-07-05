#!/bin/bash

set -o nounset -o errexit -o pipefail
[ "${XTRACE:-0}" = "1" ] && set -o xtrace

trap 'trap - INT; kill -s INT "$$"' INT

if [ "$#" -ne 2 ]; then
    echo "Usage: $0 <download-dir> <initramfs-out>" >&2
    exit 1
fi

DL_DIR="$1"
INITRAMFS_DST="$2"

ORIG_DIR="$(pwd)"
ARCH="$(cat "${DL_DIR}/arch.txt")"
TMP_PARENT="${SPINRUN_BUILD_TMPDIR:-${TMPDIR:-/tmp}}"
mkdir -p "${TMP_PARENT}"
TMP_DIR="$(mktemp -d "${TMP_PARENT%/}/spinrun-initramfs-${ARCH}.XXXXXXXXXX")"
INITRD_ROOT="${TMP_DIR}/initrd"

trap 'rm -rf "${TMP_DIR}"; trap - INT; kill -s INT "$$"' INT
trap 'rm -rf "${TMP_DIR}"' EXIT

mkdir -p "${INITRD_ROOT}"

gzip -dc "${DL_DIR}/initramfs-virt" | (cd "${INITRD_ROOT}" && cpio -idm)
tar -xpzf "${DL_DIR}/alpine-minirootfs.tar.gz" -C "${INITRD_ROOT}"

# This unpacks all kernel modules (gives +56 MB of initramfs size after decompression)
unsquashfs -f -d "${INITRD_ROOT}/lib" "${DL_DIR}/modloop-virt" '*'

# It can be optimized by including only the modules you need.
# Comment unsquashfs line above and uncomment the following lines:

# modloop_include=(
#    # modules metadata, needed for module loading
#   'modules/*/modules.*'
#    # needed for spinrun:
#   'modules/*/kernel/drivers/firmware/qemu_fw_cfg.ko'
#   'modules/*/kernel/fs/9p/'
#   'modules/*/kernel/net/9p'
#   'modules/*/kernel/fs/netfs'
#
#   # needed for iptables & podman:
#   'modules/*/kernel/net/netfilter'
#   'modules/*/kernel/lib'
#
#   # add which modules are needed (those can be removed):
#  'modules/*/kernel/fs/ext4/ext4.ko'
#  'modules/*/kernel/fs/exfat/'
#   # To view list of files in modloop to choose which to include, run:
#   # unsquashfs -l dl/arm/modloop-virt
# )
#
# unsquashfs -i -f -d "${INITRD_ROOT}/lib/" "${DL_DIR}/modloop-virt" "${modloop_include[@]}"

rmdir "${INITRD_ROOT}/.modloop" "${INITRD_ROOT}/newroot"

cp -a "${ORIG_DIR}/overlay/." "${INITRD_ROOT}/"

if [ -n "${INITRAMFS_PACKAGES:-}" ]; then
    # shellcheck disable=SC2086 # INITRAMFS_PACKAGES is intentionally a package list.
    apk --root "${INITRD_ROOT}" --no-cache add ${INITRAMFS_PACKAGES}
fi

(cd "${INITRD_ROOT}" && find . | cpio -H newc -o --owner 0:0) | zstd -1 -T0 >"${INITRAMFS_DST}"

echo "Built initramfs image: ${INITRAMFS_DST}"
