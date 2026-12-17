# hobby_os build file.
#
#   make          build the kernel (build/kernel), the boot loader
#                 (build/boot) and the programs, all of them inside hobby_os
#   make run      boot it in QEMU: the boot loader, which loads the file
#                 "kernel" from the disk. The serial console is your
#                 terminal. Quit with the shell command "shutdown", or
#                 Ctrl-A then X. (make run BOOT=build/kernel: QEMU loads that
#                 kernel itself, without the loader.)
#   make screen   the same, with a screen and a keyboard, in a window: the
#                 shell shows there too, and on the terminal
#   make dump     show the kernel's machine code (needs GNU's objdump)
#   make kernel-out
#                 copy the kernel you assembled in hobby_os's shell (with
#                 "asm @kernel.args") out of the disk, to build/disk-kernel.
#                 (To run it, "reboot" is enough: the loader loads it.)
#   make disasm PROG=calc
#                 show the machine code of a program from the disk, for
#                 example one that hobc compiled inside hobby_os
#   make newdisk  recreate disk.img from the files in disk/ and the programs
#                 (this ERASES whatever you wrote on the disk from hobby_os)
#   make test     run the compiler's, the assembler's, the boot loader's,
#                 the file system's and the screen's tests (tests/README.md)
#   make fuzz     compile random programs with hobc and with seed/hobc, and
#                 compare what they print (FUZZ="--count 500 --seed 7")
#   make seed     make the compiler and the kernel just built the new seeds,
#                 seed/hobc and seed/kernel (see below)
#   make clean    delete build outputs (disk.img is kept)

# GNU's tools for RISC-V aren't needed to build hobby_os any more: only to
# look at machine code (make dump, make disasm), and for the assembler's
# tests, which compare asm with them.
OBJDUMP:= riscv64-unknown-elf-objdump

BUILD  := build

# EVERYTHING IS BUILT INSIDE HOBBY_OS, which runs in QEMU (see
# tools/hobbuild.py and tools/asmbuild.py). So it takes a hobby_os to build
# hobby_os: seed/kernel, a kernel kept in the repository, as seed/hobc is a
# compiler (the first one was assembled by GNU's tools, until step 25). Every
# build runs on it: HOBBY_KERNEL tells tools/machine.py which kernel to boot.
SEED_KERNEL := seed/kernel
ON_SEED     := HOBBY_KERNEL=$(SEED_KERNEL) HOBBY_SMP=
# (HOBBY_SMP= : one hart for the seed, which knows no other; see below.)

# The kernel, a flat binary, assembled by asm inside hobby_os. Its files,
# in order, are listed in src/kernel.args: asm's arguments (asm
# @kernel.args). They go on the disk too. Some are written in Hob
# (src/*.hob): hobc -k turns each into a .s file, in build/ (dtb.hob ->
# build/dtb.s), which goes on the disk with its source
# (docs/30-kernel-in-hob.md).
KERNEL := $(BUILD)/kernel
SRCS   := $(basename $(filter %.s,$(shell sed 's/\#.*//' src/kernel.args)))
INCS   := $(wildcard src/*.inc)
KERNEL_HOBS := $(wildcard src/*.hob)
KERNEL_PARTS:= $(KERNEL_HOBS:src/%.hob=$(BUILD)/%.s)
KERNEL_INCS := $(KERNEL_HOBS:src/%.hob=$(BUILD)/%.inc)
KERNEL_SRCS := $(filter-out $(KERNEL_HOBS:%.hob=%.s),$(SRCS:%=src/%.s)) $(KERNEL_PARTS) $(KERNEL_INCS) \
               $(KERNEL_HOBS) $(INCS) src/linker.ld src/kernel.args

# The boot loader (src/boot.s), assembled by asm inside hobby_os too: QEMU
# loads it, and it loads the file "kernel" from the disk, which is
# build/kernel at first, and then whatever kernel hobby_os assembles
# (docs/28-boot-loader.md). Its files go on the disk too.
LOADER     := $(BUILD)/boot
LOADER_SRCS:= src/boot.s src/boot.ld src/boot.args

# The programs. They end up as files on the disk, named like their source:
# user/edit.hob -> edit.
#  - Written in Hob (user/*.hob): compiled by hobc, INSIDE hobby_os (see
#    tools/hobbuild.py). Their sources go on the disk too, to be changed and
#    compiled again from inside hobby_os, and so do the parts of the
#    compiler (user/hob/*.hob), which hobc and tokens import.
#  - hobc, the compiler, is written in Hob too: it's built by a compiler,
#    in stages (below).
#  - Written in assembly (user/*.s), with user/lib.s: evil, which does what
#    Hob won't let a program do. Assembled by asm, INSIDE hobby_os (see
#    tools/asmbuild.py), laid out as user/user.ld says. Their sources go on
#    the disk too, and so does user/edit.s, the editor of step 9, before it
#    was written in Hob.
HOB_PROGS  := hello upper wc cp cmp spin ticker edit tokens asm sketch rally \
              cat grep head sort uniq tee host udp get serve nc chat time \
              ls mkdir rm echo pwd sh ps \
              remote login burn bench desk date greeter calculator editor \
              processes terminal clear files mv talk view mk dhcp pictures wave beep \
              play nice top dbg prof notify clock machines hostname fileserve \
              fetch send zone agenda on ln find df du drift tunes \
              diff patch whoami adduser su chown chmod
HOB_SRCS   := $(HOB_PROGS:%=user/%.hob) user/hobc.hob
HOB_BINS   := $(HOB_PROGS:%=$(BUILD)/user/%)
HOB_PARTS  := $(addprefix user/hob/,lexer.hob emit.hob runtime.hob symbols.hob \
              types.hob data.hob decl.hob expr.hob stmt.hob dbginfo.hob)
HOBC       := $(BUILD)/user/hobc
ASM_PROGS  := evil fregs
ASM_BINS   := $(ASM_PROGS:%=$(BUILD)/user/%)
ASM_SRCS   := user/lib.s $(ASM_PROGS:%=user/%.s) user/edit.s user/user.ld
USER_BINS  := $(HOB_BINS) $(HOBC) $(ASM_BINS)

# The disk image. It lives outside build/ so that "make clean" doesn't erase
# your files. When a program or a file of disk/ changes, only that file is
# replaced on the disk: what you wrote from inside hobby_os is kept.
DISK       := disk.img
DISK_FILES := $(wildcard disk/*)
# A picture for the disk (step 128): drawn by a script, not kept in git.
PICTURES   := $(BUILD)/hills.bmp
# A sound (step 143): made by a script too.
SOUNDS     := $(BUILD)/chime.wav
# Everything on a new disk (make newdisk; tests/rebuild.py makes one too).
# disk/Mkfile says how hobby_os makes it all again, inside (step 123).
NEWDISK_FILES := $(DISK_FILES) $(PICTURES) $(SOUNDS) $(USER_BINS) $(HOB_SRCS) $(HOB_PARTS) $(ASM_SRCS) \
              $(KERNEL_SRCS) $(KERNEL) $(LOADER_SRCS)

QEMU       := qemu-system-riscv64
# -machine virt  : a simple generic RISC-V board
# -bios default  : run QEMU's built-in OpenSBI firmware first
# -nographic     : no window; connect the serial port to this terminal
# -kernel        : load a program into memory, at 0x80200000, where OpenSBI
#                  jumps: the boot loader. Or a kernel: make run
#                  BOOT=build/kernel, say.
# -m             : amount of RAM. Try "make run MEM=512M": the kernel finds
#                  out by itself, from the device tree.
# -smp           : the number of harts, processor cores (step 47). From 1
#                  to 8: try "make run SMP=8", then "race" in the shell.
# -drive/-device : attach disk.img as a virtio disk, in the first virtio slot
#                  (registers at 0x10001000, interrupt 1)
# -global ...    : use modern virtio (version 2) rather than the legacy one
# -netdev/-device: a network card (step 39), in the fourth virtio slot,
#                  on QEMU's "user mode" network: we're 10.0.2.15, behind a
#                  router at 10.0.2.2 that leads to this computer. NETDEV
#                  can forward a port of this computer to hobby_os (step 41):
#   make run NETDEV=user,id=net0,hostfwd=udp:127.0.0.1:5555-:7
#                  Or two (step 46: "remote", then "nc localhost 2323"):
#   make run NETDEV=user,id=net0,hostfwd=tcp:127.0.0.1:8080-:80,hostfwd=tcp:127.0.0.1:2323-:23
MEM        ?= 128M
SMP        ?= 4
NETDEV     ?= user,id=net0
BOOT       ?= $(LOADER)
MACHINE    := -machine virt -bios default -m $(MEM) -smp $(SMP) -kernel $(BOOT) \
              -global virtio-mmio.force-legacy=false \
              -drive file=$(DISK),if=none,format=raw,id=disk0 \
              -device virtio-blk-device,drive=disk0,bus=virtio-mmio-bus.0 \
              -netdev $(NETDEV) \
              -device virtio-net-device,netdev=net0,bus=virtio-mmio-bus.3
# QEMU_EXTRA: more options, for "make run" and "make screen". For example,
# to record the network's frames (step 39):
#   make run QEMU_EXTRA="-object filter-dump,id=d,netdev=net0,file=net.pcap"
QEMU_EXTRA ?=
QEMU_FLAGS := $(MACHINE) -nographic $(QEMU_EXTRA)
# make screen: the same machine with a screen (a virtio GPU, step 31), a
# keyboard (step 32), a mouse (a tablet, step 91) and a sound card (step
# 141), in free virtio slots, shown in a window.
# -serial mon:stdio: the serial port (and QEMU's Ctrl-A commands) stay in
# the terminal.
# AUDIO: where the sound goes, QEMU's -audiodev. On Linux, AUDIO=pa (or
# alsa, pipewire); on a Mac, AUDIO=coreaudio. By default, into a file:
# build/sound.wav, which any player plays.
AUDIO      ?= wav,path=$(BUILD)/sound.wav
SCREEN_FLAGS := $(MACHINE) -serial mon:stdio \
              -device virtio-gpu-device,bus=virtio-mmio-bus.1 \
              -device virtio-keyboard-device,bus=virtio-mmio-bus.2 \
              -device virtio-tablet-device,bus=virtio-mmio-bus.4 \
              -audiodev $(AUDIO),id=snd0 \
              -device virtio-sound-device,audiodev=snd0,bus=virtio-mmio-bus.5 $(QEMU_EXTRA)

.PHONY: all run screen dump disasm kernel-out test fuzz seed newdisk clean

# A rule that fails leaves no half-made file behind.
.DELETE_ON_ERROR:

all: $(KERNEL) $(LOADER) $(USER_BINS)

$(BUILD)/user:
	mkdir -p $(BUILD)/user

# A part of the kernel in Hob: hobc -k, inside hobby_os, writes it as a .s
# file (tools/hobbuild.py -k), and its structures' sizes and offsets as a .inc
# file, for the assembly (step 69): both at once.
$(BUILD)/%.s $(BUILD)/%.inc: src/%.hob $(HOBC) disk/std.hob | $(SEED_KERNEL)
	$(ON_SEED) python3 tools/hobbuild.py -k $< $(BUILD)/$*.s

# The kernel, in two stages, as hobc is built:
#   stage 1: on the seed kernel, asm assembles the kernel  -> build/kernel
#   stage 2: on build/kernel, asm assembles it again       -> build/stage2/kernel
# which must be the very same file: the new kernel works well enough to
# rebuild itself, into itself.
$(KERNEL): $(KERNEL_SRCS) $(BUILD)/user/asm user/user.ld $(SEED_KERNEL)
	$(ON_SEED) python3 tools/asmbuild.py $@ @src/kernel.args
	@mkdir -p $(BUILD)/stage2
	HOBBY_KERNEL=$@ python3 tools/asmbuild.py $(BUILD)/stage2/kernel @src/kernel.args
	cmp $@ $(BUILD)/stage2/kernel
	@echo "    the kernel assembled itself into the same bytes."

# The boot loader. (It's assembled once: it isn't the program that runs
# while asm assembles it, as the kernel is.)
$(LOADER): $(LOADER_SRCS) $(BUILD)/user/asm user/user.ld | $(SEED_KERNEL)
	$(ON_SEED) python3 tools/asmbuild.py $@ @src/boot.args

# A program in Hob: boot hobby_os in QEMU, compile it there with hobc, and
# copy the result out of its disk. (| $(SEED_KERNEL): the kernel must exist,
# but changing it doesn't mean compiling the programs again.)
$(HOB_BINS): $(BUILD)/user/%: user/%.hob $(HOBC) disk/std.hob | $(SEED_KERNEL)
	$(ON_SEED) python3 tools/hobbuild.py $< $@ $(filter user/hob/%.hob disk/gfx.hob disk/dns.hob disk/http.hob disk/bmp.hob disk/order.hob disk/calendar.hob disk/math.hob disk/calc.hob disk/text.hob disk/window.hob disk/widgets.hob disk/debugger.hob disk/filedialog.hob disk/netfiles.hob disk/compare.hob disk/users.hob,$^)

# The files a program imports, besides std.hob.
$(BUILD)/user/tokens: user/hob/lexer.hob
$(BUILD)/user/sketch $(BUILD)/user/rally $(BUILD)/user/drift $(BUILD)/user/tunes $(BUILD)/user/desk: disk/gfx.hob
$(BUILD)/user/sketch $(BUILD)/user/rally $(BUILD)/user/drift $(BUILD)/user/tunes: disk/window.hob
$(BUILD)/user/sketch: disk/bmp.hob disk/netfiles.hob disk/dns.hob
$(BUILD)/user/desk: disk/window.hob disk/widgets.hob disk/bmp.hob disk/calendar.hob disk/math.hob
$(BUILD)/user/editor: disk/gfx.hob disk/window.hob disk/widgets.hob disk/text.hob disk/debugger.hob disk/math.hob \
                      disk/compare.hob
$(BUILD)/user/dbg: disk/debugger.hob disk/math.hob
$(BUILD)/user/editor $(BUILD)/user/pictures: disk/filedialog.hob
$(BUILD)/user/notify: disk/gfx.hob disk/window.hob
$(BUILD)/user/clock: disk/gfx.hob disk/window.hob disk/widgets.hob disk/calendar.hob
$(BUILD)/user/agenda: disk/gfx.hob disk/window.hob disk/widgets.hob disk/calendar.hob
$(BUILD)/user/fileserve $(BUILD)/user/fetch $(BUILD)/user/send $(BUILD)/user/on $(BUILD)/user/machines: disk/netfiles.hob disk/dns.hob
$(BUILD)/user/prof: disk/debugger.hob disk/math.hob disk/order.hob
$(BUILD)/user/processes: disk/gfx.hob disk/window.hob disk/widgets.hob
$(BUILD)/user/greeter: disk/gfx.hob disk/window.hob
$(BUILD)/user/terminal: disk/gfx.hob disk/window.hob
$(BUILD)/user/files: disk/gfx.hob disk/window.hob disk/widgets.hob disk/calendar.hob disk/netfiles.hob disk/dns.hob
$(BUILD)/user/talk: disk/gfx.hob disk/window.hob disk/widgets.hob disk/dns.hob
$(BUILD)/user/view: disk/gfx.hob disk/window.hob disk/widgets.hob disk/dns.hob disk/http.hob disk/bmp.hob
$(BUILD)/user/pictures: disk/gfx.hob disk/window.hob disk/widgets.hob disk/bmp.hob
$(BUILD)/user/calculator: disk/gfx.hob disk/window.hob disk/widgets.hob disk/calc.hob disk/math.hob
$(BUILD)/user/date $(BUILD)/user/ls $(BUILD)/user/zone: disk/calendar.hob
$(BUILD)/user/wave: disk/math.hob
$(BUILD)/user/host $(BUILD)/user/get $(BUILD)/user/nc $(BUILD)/user/udp: disk/dns.hob
$(BUILD)/user/get: disk/http.hob
$(BUILD)/user/sort $(BUILD)/user/find $(BUILD)/user/du: disk/order.hob
$(BUILD)/user/diff $(BUILD)/user/patch: disk/compare.hob
$(BUILD)/user/whoami $(BUILD)/user/adduser $(BUILD)/user/su $(BUILD)/user/ls $(BUILD)/user/chown \
    $(BUILD)/user/login: disk/users.hob

# A program in assembly: boot hobby_os, assemble it there with asm, which
# writes the program, at 0x40000000, as user/user.ld describes it (GNU's
# linker used that file until step 24; tests/asm.py still does, to check
# that asm writes the same bytes).
$(ASM_BINS): $(BUILD)/user/%: user/lib.s user/%.s user/user.ld $(BUILD)/user/asm | $(SEED_KERNEL)
	$(ON_SEED) python3 tools/asmbuild.py $@ user/lib.s user/$*.s

# The compiler. It's written in Hob, so it takes a compiler to build it:
# seed/hobc, a hobc kept in the repository (the first one was built by the
# assembly compiler of steps 10-18). In three stages, as every self-hosting
# compiler is built:
#   stage 1: the seed compiles user/hobc.hob    -> build/stage1/hobc
#   stage 2: stage 1 compiles user/hobc.hob     -> build/user/hobc, the one
#            that goes on the disk
#   stage 3: stage 2 compiles user/hobc.hob     -> build/stage3/hobc, which
#            must be the very same file: the compiler compiles itself into
#            itself. cmp checks it.
# Why not stop at stage 1? It was compiled by the seed: an older compiler,
# whose code generator may be different. Stage 2 is the new compiler,
# compiled by the new compiler.
HOBC_SRCS  := user/hobc.hob $(HOB_PARTS) disk/std.hob

$(BUILD)/stage1/hobc: $(HOBC_SRCS) seed/hobc | $(SEED_KERNEL)
	@mkdir -p $(@D)
	$(ON_SEED) python3 tools/hobbuild.py --hobc seed/hobc user/hobc.hob $@ $(HOB_PARTS)

$(HOBC): $(BUILD)/stage1/hobc | $(BUILD)/user
	$(ON_SEED) python3 tools/hobbuild.py --hobc $< user/hobc.hob $@ $(HOB_PARTS)
	@mkdir -p $(BUILD)/stage3
	$(ON_SEED) python3 tools/hobbuild.py --hobc $@ user/hobc.hob $(BUILD)/stage3/hobc $(HOB_PARTS)
	cmp $@ $(BUILD)/stage3/hobc
	@echo "    hobc compiled itself into the same bytes."

# make seed: the compiler and the kernel just built become the seeds.
# Needed before the compiler's own source can use something new in the
# language: the seed has to understand it first (docs/19-self-hosting.md);
# and before the programs that build hobby_os (hobc, asm) can use something
# new in the kernel, a new system call for example (docs/26-seed-kernel.md).
seed: $(HOBC) $(KERNEL)
	cp $(HOBC) seed/hobc
	cp $(KERNEL) seed/kernel

# $? = the prerequisites that changed (all of them if disk.img is missing).
# build/kernel goes on the disk as "kernel", for the boot loader.
$(DISK): $(USER_BINS) $(HOB_SRCS) $(HOB_PARTS) $(ASM_SRCS) $(KERNEL_SRCS) $(DISK_FILES) \
         $(KERNEL) $(LOADER_SRCS) $(PICTURES) $(SOUNDS)
	python3 tools/mkfs.py $(DISK) $?

$(PICTURES): tools/picture.py
	@mkdir -p $(dir $@)
	python3 tools/picture.py $@

$(SOUNDS): tools/chime.py
	@mkdir -p $(dir $@)
	python3 tools/chime.py $@

# --if-missing: if the disk has no "kernel" (you deleted it from hobby_os,
# say), build/kernel goes back on it; the loader would have nothing to load.
run: $(BOOT) $(KERNEL) $(DISK)
	@python3 tools/mkfs.py $(DISK) --if-missing $(KERNEL) >/dev/null
	$(QEMU) $(QEMU_FLAGS)

screen: $(BOOT) $(KERNEL) $(DISK)
	@python3 tools/mkfs.py $(DISK) --if-missing $(KERNEL) >/dev/null
	$(QEMU) $(SCREEN_FLAGS)

# A flat binary has no labels or sections: just bytes. -b binary -m
# riscv:rv64 tells objdump to read it as raw RISC-V code, from its address
# (0x80200000 for the kernel, 0x40000000 for a program). (After the code,
# it shows the read-only data as if it were instructions too.)
dump: $(KERNEL)
	$(OBJDUMP) -D -b binary -m riscv:rv64 --adjust-vma=0x80200000 $(KERNEL)

disasm:
	@test -n "$(PROG)" || (echo "Usage: make disasm PROG=<a program on the disk>"; exit 1)
	@mkdir -p $(BUILD)
	python3 tools/mkfs.py --get $(DISK) $(PROG) $(BUILD)/disasm.bin
	$(OBJDUMP) -D -b binary -m riscv:rv64 --adjust-vma=0x40000000 $(BUILD)/disasm.bin

# The kernel you assembled in hobby_os's shell, with "asm @kernel.args".
kernel-out:
	@mkdir -p $(BUILD)
	python3 tools/mkfs.py --get $(DISK) kernel $(BUILD)/disk-kernel

# The compiler's tests: see tests/run.py. TESTS="ptrs fib" runs only these.
# Then the assembler's: see tests/asm.py. Then the boot loader's
# (tests/boot.py), the file system's folders (tests/fs.py), the block
# cache (tests/cache.py), the disk that sleeps (tests/sleeps.py), power
# cuts (tests/crash.py), the screen (tests/screen.py), open files
# (tests/files.py), the shell's command line (tests/shell.py), mk
# (tests/mk.py), hobby_os making itself with mk (tests/rebuild.py), the network
# (tests/net.py), the harts (tests/harts.py) and the sound card
# (tests/sound.py). All of them on 4 harts (step 48): programs spread over
# them, the kernel lock between them. TEST_SMP=1 for one.
TEST_SMP   ?= 4
ON_TEST    := HOBBY_SMP=$(TEST_SMP)
test: $(KERNEL) $(LOADER) $(USER_BINS) $(PICTURES) $(SOUNDS)
	$(ON_TEST) python3 tests/run.py $(TESTS)
	$(ON_TEST) python3 tests/asm.py $(TESTS)
	$(ON_TEST) python3 tests/boot.py
	$(ON_TEST) python3 tests/fs.py
	$(ON_TEST) python3 tests/cache.py
	$(ON_TEST) python3 tests/sleeps.py
	$(ON_TEST) python3 tests/crash.py
	$(ON_TEST) python3 tests/screen.py
	$(ON_TEST) python3 tests/files.py
	$(ON_TEST) python3 tests/shell.py
	$(ON_TEST) python3 tests/mk.py
	$(ON_TEST) python3 tests/rebuild.py $(NEWDISK_FILES)
	$(ON_TEST) python3 tests/net.py
	$(ON_TEST) python3 tests/harts.py
	$(ON_TEST) python3 tests/sound.py
	$(ON_TEST) python3 tests/two.py

# Random programs, compiled by hobc and by seed/hobc: see tests/fuzz.py.
fuzz: $(KERNEL) $(HOBC)
	python3 tests/fuzz.py $(FUZZ)

newdisk: $(USER_BINS) $(KERNEL) $(PICTURES) $(SOUNDS)
	python3 tools/mkfs.py --new $(DISK) $(NEWDISK_FILES)

clean:
	rm -rf $(BUILD)
