# spinrun

**spinrun** boots a clean, disposable Alpine Linux VM using QEMU in < 1s

Get interactive shell or run a command, pass stdin/stdout/stderr & exit code back.

Single command, no daemon, no config, no disk images, runs in RAM.

MacOS and Linux hosts supported.

Technically, spinrun is a small wrapper around QEMU that boots Alpine Linux with a custom init script, communicating with the guest using virtio serial ports.

## Quick Start

Clone the repository:
```sh
git clone https://github.com/valievkarim/spinrun
cd spinrun
```

Install dependencies manually, or run `./tests/install-deps.sh build-deps` on a supported host.

macOS:
```sh
brew install qemu squashfs zstd
```

Ubuntu 24.04+:
```sh
sudo apt install qemu-system make squashfs-tools zstd cpio curl ca-certificates
```

Ubuntu 22.04 (qemu >= 8.1 needed):
```sh
sudo apt install software-properties-common
sudo add-apt-repository ppa:canonical-server/server-backports
sudo apt install qemu-system make squashfs-tools zstd cpio curl ca-certificates
```

Debian 12:
```sh
echo 'deb http://deb.debian.org/debian bookworm-backports main' | sudo tee /etc/apt/sources.list.d/bookworm-backports.list
sudo apt update
sudo apt install make squashfs-tools zstd cpio curl ca-certificates
sudo apt install -t bookworm-backports qemu-system
```

Build and run:
```sh
make
./spinrun
```

Optional: install to `/usr/local/libexec/spinrun` and `/usr/local/bin/spinrun*`:
```sh
sudo make install   # sudo make uninstall - to remove
```


## Usage

```sh
./spinrun [--target x86|arm] [--print] [-v host-dir:guest-dir[:ro]]... [-p host:guest[/udp]]... [--qemu-args <args> --] <command> [args...]
./spinrun [--target x86|arm] [--print] [-v host-dir:guest-dir[:ro]]... [-p host:guest[/udp]]... [--qemu-args <args> --] "<shell-command>"
```

Options:
- `--target <x86|arm>` — Select target architecture (default is native host architecture)
- `-v, --volume host-dir:guest-dir[:ro]` — Mount host directory at guest mountpoint (can be used multiple times)
- `-p, --publish [bind:]host:guest[/udp]` — Forward host port to guest port (can be used multiple times); the bare form (`-p 8080:80`) binds all host interfaces
- `--qemu-args <args> --` — Start a list of arguments passed directly to QEMU (must end with `--`)
- `--print` — Print qemu command to play with

All spinrun options should go before the `<command>`.

Shortcuts:
- `./spinrun-x86` = same as `./spinrun --target x86`
- `./spinrun-arm` = same as `./spinrun --target arm`

## Examples

```sh
./spinrun                                  # Interactive shell (native target)
./spinrun --target arm uname -a            # Run command on ARM guest
./spinrun --qemu-args -m 8G -smp 8 --      # Pass extra QEMU args (8Gb memory + 8 cores)
./spinrun --qemu-args -m 8G -- free -m     # Start command with extra QEMU args
./spinrun "echo hello && whoami"           # Run shell command (there is BusyBox ash)
./spinrun-x86 ping 8.8.8.8                 # Shortcut for x86 target
XTRACE=1 spinrun ls -la /                # Enable full debug tracing
```

### Share host directory

```sh
./spinrun --volume ./src:/app ls -la /app        # Mount local directory in guest
./spinrun --volume .:.:ro "ls -la ."             # Mount current directory as read-only
./spinrun -v ./logs:/var/log -v .:/app:ro        # Mount multiple directories
```

Be careful if mounting home directory → home directory: config files, .bash_history, etc. could be overwritten by guest. Use :ro to avoid this.

`-v/--volume` is an approximate shortcut for following:
```sh
./spinrun --qemu-args -virtfs local,path=./,mount_tag=share,security_model=none -- \
    "mount -t 9p share /mnt && sh"
```

### Install Alpine packages inside guest

```sh
apk add htop
apk add bash coreutils    # Useful shell tools
apk add build-base        # gcc, make, etc.
```

### Run containers inside guest

Podman is included in the default built initramfs.

```sh
podman run --rm -it ubuntu bash
```

### Shrink ext4 partition on disk image

```sh
# Shrink ext4 partition to minimum size (e.g. when preparing bootable USB image)
./spinrun --qemu-args -drive file=disk.qcow2,format=qcow2,if=virtio -- \
    "apk add e2fsprogs-extra && e2fsck -y -f /dev/vda1 && resize2fs -M /dev/vda1"
```

### Access external ext4 HDD on macOS

First find your disk device on macOS host:
```sh
diskutil list
diskutil unmountDisk /dev/...
```

Then run spinrun with disk access:
```sh
sudo ./spinrun --qemu-args -drive file=/dev/disk4,format=raw,if=virtio,readonly=on --
```

Inside the guest, install utils and mount:
```sh
apk add util-linux         # Busybox mount is bad at guessing filesystem type
fdisk -l                   # Either use util-linux or mount -t ext4
mount /dev/vda... /mnt/
```

## Performance

Measured by `./benchmark.sh normal`, after warmup. Times are average seconds per `spinrun true` run:

| Machine                         | Target        | Time          |
|---------------------------------|---------------|---------------|
| MacBook Pro 2020 (M1)           | arm, HVF      | 0.49s         |
| Scaleway Mac Mini M2-L          | arm, HVF      | 0.42s         |
| Intel Xeon E3-1231 v3           | x86, KVM      | 0.7s (older version, smaller initramfs) |

The current default initramfs includes Podman, so startup can be slower. Run `make benchmark` to measure on your machine.

Hardware acceleration is enabled automatically on macOS (HVF) and Linux (KVM) when possible.
It works when guest architecture is the same as host architecture.
For KVM to work on Linux, you need to run `spinrun` as root or add your user to `kvm` group:

```sh
sudo usermod -aG kvm $USER    # Then log out and back in, or start a new terminal session
```

`time ./spinrun-x86 uname`, without hardware acceleration, gives me 3.6s on M1 Macbook.

## Manual QEMU Run

You can also run the built image directly with QEMU:

```sh
qemu-system-aarch64 -serial mon:stdio -display none -M virt -cpu cortex-a55 \
  -kernel arm/vmlinuz -initrd arm/initramfs -m 2048

qemu-system-x86_64 -serial mon:stdio -display none -kernel x86/vmlinuz \
  -initrd x86/initramfs -append console=ttyS0 -m 2048
```
Add `-accel hvf` on macOS or `-accel kvm` on Linux for hardware acceleration.
When launching with `./spinrun` it is enabled automatically.
For KVM to work on Linux, you need to run as root or add your user to `kvm` group

## How It Works

- [download.sh](download.sh) - Downloads the kernel, initramfs, modloop (kernel modules archive), and minirootfs from [alpine release](https://dl-cdn.alpinelinux.org/alpine/)
- [build-base-initramfs.sh](build-base-initramfs.sh) - Merges initramfs, modloop, minirootfs, and the `overlay/` directory into a base initramfs image
- [build-final-initramfs.sh](build-final-initramfs.sh) - Boots the base initramfs with `spinrun`, installs `INITRAMFS_PACKAGES` (`podman podman-docker` by default), and rebuilds the final initramfs
- [spinrun](spinrun) - Launches QEMU with the built initramfs, handles stdin/stdout/stderr, sends the command to be run, and receives the exit code back

Inside the guest (overlay/ directory):
- [/init](overlay/init): kernel runs this first. Calls `spinrun-stage1`
- [/usr/local/bin/spinrun-stage1](overlay/usr/local/bin/spinrun-stage1): mounts `/proc`, loads kernel modules, sets up networking, and execs `spinrun-stage2`
- [/usr/local/bin/spinrun-stage2](overlay/usr/local/bin/spinrun-stage2): runs the command sent from the host and returns the exit code

When running non-interactively, stdin, stdout, and stderr are passed via **virtio-ports** for reliable, stream-safe I/O. See comments in [spinrun](spinrun)

- [tests/tests-vm.sh](tests/tests-vm.sh) - Test suite
- [tests/tests-meta.sh](tests/tests-meta.sh) - various test setups
- [Makefile](Makefile) - build commands
