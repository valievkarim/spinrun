#!/bin/bash

set -o nounset -o errexit -o pipefail
[ "${XTRACE:-0}" = "1" ] && set -o xtrace

trap 'trap - INT; kill -s INT "$$"' INT

if [ "$#" -ne 2 ]; then
    echo "Usage: $0 <arch> <dest_dir>"
    echo "  arch: aarch64 or x86_64"
    exit 1
fi

ARCH="$1"
DL_DIR="$2"

[ "${ARCH}" = "aarch64" ] || [ "${ARCH}" = "x86_64" ] || {
    echo "ARCH must be aarch64 or x86_64"
    exit 1
}

if [ -z "$DL_DIR" ] || [ "$DL_DIR" = "/" ]; then
    echo "dest_dir must not be empty or /" >&2
    exit 1
fi

VER="3.21.3"
URL="https://dl-cdn.alpinelinux.org/alpine/v${VER%.*}/releases/${ARCH}"
NETBOOT_TARBALL="alpine-netboot-${VER}-${ARCH}.tar.gz"
MINIROOTFS_TARBALL="alpine-minirootfs-${VER}-${ARCH}.tar.gz"

verify_sha256sums() {
    if command -v sha256sum >/dev/null; then
        sha256sum -c SHA256SUMS
    elif command -v shasum >/dev/null; then
        shasum -a 256 -c SHA256SUMS
    else
        echo "Need sha256sum or shasum to verify downloads" >&2
        exit 1
    fi
}

mkdir -p "${DL_DIR}"
cd "${DL_DIR}"

rm -f arch.txt vmlinuz-virt modloop-virt initramfs-virt alpine-minirootfs.tar.gz SHA256SUMS
rm -f alpine-netboot-*.tar.gz alpine-netboot-*.tar.gz.sha256
rm -f alpine-minirootfs-*.tar.gz alpine-minirootfs-*.tar.gz.sha256

echo "${ARCH}" >arch.txt

curl --fail --location --show-error -o "${NETBOOT_TARBALL}" "${URL}/${NETBOOT_TARBALL}"
curl --fail --location --show-error -o "${MINIROOTFS_TARBALL}" "${URL}/${MINIROOTFS_TARBALL}"
curl --fail --location --show-error -o "${NETBOOT_TARBALL}.sha256" "${URL}/${NETBOOT_TARBALL}.sha256"
curl --fail --location --show-error -o "${MINIROOTFS_TARBALL}.sha256" "${URL}/${MINIROOTFS_TARBALL}.sha256"
cat "${NETBOOT_TARBALL}.sha256" "${MINIROOTFS_TARBALL}.sha256" >SHA256SUMS

verify_sha256sums
mv "${MINIROOTFS_TARBALL}" alpine-minirootfs.tar.gz

# -m: extract with CURRENT mtimes, not the archive's. The Makefile rule is
# "dl/<arch>/initramfs-virt: download.sh"; with archive timestamps (older than
# download.sh) the target looks eternally stale and every make re-downloads.
tar -xmzf "${NETBOOT_TARBALL}" boot/vmlinuz-virt boot/modloop-virt boot/initramfs-virt
mv boot/vmlinuz-virt vmlinuz-virt
mv boot/modloop-virt modloop-virt
mv boot/initramfs-virt initramfs-virt
rmdir boot
