.PHONY: all x86 arm clean clean-all install uninstall benchmark test test-full

.DELETE_ON_ERROR:

all: x86 arm
	@echo "Build complete, images are in x86/ and arm/"
	@echo "Try running ./spinrun"
	@echo "Run ./spinrun --help for usage instructions"

dl/x86/initramfs-virt: download.sh
	mkdir -p dl/x86
	./download.sh x86_64 dl/x86

dl/arm/initramfs-virt: download.sh
	mkdir -p dl/arm
	./download.sh aarch64 dl/arm

x86: x86/initramfs

x86/base-initramfs: dl/x86/initramfs-virt build-base-initramfs.sh Makefile $(shell find overlay)
	mkdir -p x86 tmp
	cp dl/x86/arch.txt x86/arch.txt
	cp dl/x86/vmlinuz-virt x86/vmlinuz
	./build-base-initramfs.sh dl/x86 x86/base-initramfs

x86/initramfs: x86/base-initramfs dl/x86/initramfs-virt build-final-initramfs.sh build-base-initramfs.sh Makefile $(shell find overlay)
	mkdir -p x86 tmp
	cp dl/x86/arch.txt x86/arch.txt
	cp dl/x86/vmlinuz-virt x86/vmlinuz
	./build-final-initramfs.sh dl/x86 x86/base-initramfs x86/initramfs

arm: arm/initramfs

arm/base-initramfs: dl/arm/initramfs-virt build-base-initramfs.sh Makefile $(shell find overlay)
	mkdir -p arm tmp
	cp dl/arm/arch.txt arm/arch.txt
	cp dl/arm/vmlinuz-virt arm/vmlinuz
	./build-base-initramfs.sh dl/arm arm/base-initramfs

arm/initramfs: arm/base-initramfs dl/arm/initramfs-virt build-final-initramfs.sh build-base-initramfs.sh Makefile $(shell find overlay)
	mkdir -p arm tmp
	cp dl/arm/arch.txt arm/arch.txt
	cp dl/arm/vmlinuz-virt arm/vmlinuz
	./build-final-initramfs.sh dl/arm arm/base-initramfs arm/initramfs


PREFIX ?= /usr/local
BINDIR := $(PREFIX)/bin
LIBEXECDIR := $(PREFIX)/libexec/spinrun

install: x86 arm
	mkdir -p tmp
	install -d "$(DESTDIR)$(LIBEXECDIR)"
	install -d "$(DESTDIR)$(BINDIR)"
	install -m 755 spinrun "$(DESTDIR)$(LIBEXECDIR)/"
	install -m 755 spinrun-lp-decode "$(DESTDIR)$(LIBEXECDIR)/"
	ln -sf spinrun "$(DESTDIR)$(LIBEXECDIR)/spinrun-x86"
	ln -sf spinrun "$(DESTDIR)$(LIBEXECDIR)/spinrun-arm"
	install -d "$(DESTDIR)$(LIBEXECDIR)/x86" "$(DESTDIR)$(LIBEXECDIR)/arm"
	install -m 644 x86/arch.txt "$(DESTDIR)$(LIBEXECDIR)/x86/"
	install -m 644 x86/vmlinuz "$(DESTDIR)$(LIBEXECDIR)/x86/"
	install -m 644 x86/initramfs "$(DESTDIR)$(LIBEXECDIR)/x86/"
	install -m 644 arm/arch.txt "$(DESTDIR)$(LIBEXECDIR)/arm/"
	install -m 644 arm/vmlinuz "$(DESTDIR)$(LIBEXECDIR)/arm/"
	install -m 644 arm/initramfs "$(DESTDIR)$(LIBEXECDIR)/arm/"
	
	for cmd in spinrun spinrun-x86 spinrun-arm; do \
		printf '#!/bin/bash\nexec "%s/%s" "$$@"\n' "$(LIBEXECDIR)" "$$cmd" > tmp/$$cmd.tmp; \
		install -m 755 tmp/$$cmd.tmp "$(DESTDIR)$(BINDIR)/$$cmd"; \
		rm tmp/$$cmd.tmp; \
	done

uninstall:
	rm -f "$(DESTDIR)$(BINDIR)/spinrun" "$(DESTDIR)$(BINDIR)/spinrun-x86" "$(DESTDIR)$(BINDIR)/spinrun-arm"
	rm -f "$(DESTDIR)$(LIBEXECDIR)/spinrun" "$(DESTDIR)$(LIBEXECDIR)/spinrun-x86" "$(DESTDIR)$(LIBEXECDIR)/spinrun-arm"
	rm -f "$(DESTDIR)$(LIBEXECDIR)/x86/arch.txt" "$(DESTDIR)$(LIBEXECDIR)/x86/vmlinuz" "$(DESTDIR)$(LIBEXECDIR)/x86/initramfs"
	rm -f "$(DESTDIR)$(LIBEXECDIR)/arm/arch.txt" "$(DESTDIR)$(LIBEXECDIR)/arm/vmlinuz" "$(DESTDIR)$(LIBEXECDIR)/arm/initramfs"
	rm -f "$(DESTDIR)$(LIBEXECDIR)/spinrun-lp-decode"
	rmdir "$(DESTDIR)$(LIBEXECDIR)/x86" "$(DESTDIR)$(LIBEXECDIR)/arm" "$(DESTDIR)$(LIBEXECDIR)" || true

clean:
	rm -rf x86/* arm/* tmp/* spinrun.tar.gz
	@echo "Cleaned up build artifacts, to clean up downloads also, run 'make clean-all'"

clean-all: clean
	rm -rf dl/*
	@echo "Cleaned up downloads"

spinrun.tar.gz: .gitignore README.md Makefile spinrun spinrun-arm spinrun-x86 $(shell find overlay tests -type f -not -iname '*~') build-base-initramfs.sh build-final-initramfs.sh download.sh benchmark.sh spinrun-lp-decode
	rm -rf tmp/spinrun
	mkdir -p tmp/spinrun
	rsync --relative -a $^ tmp/spinrun/
	tar -C tmp --owner=0 --group=0 --numeric-owner -czf $@ spinrun

benchmark: x86 arm
	./benchmark.sh normal

test: x86 arm spinrun.tar.gz
	tests/tests-meta.sh run_tests_normal --color --tag $(ARGS)

test-native: x86 arm spinrun.tar.gz
	tests/tests-meta.sh run_tests_native --color --tag $(ARGS)

test-full: x86 arm spinrun.tar.gz
	tests/tests-meta.sh run_tests_full --color --tag $(ARGS)
