# hobby_os build file.
#
#   make          build build/kernel.elf
#   make run      boot it in QEMU; the serial console is your terminal.
#                 Quit with the shell command "shutdown", or Ctrl-A then X.
#   make dump     show the machine code next to each instruction
#   make kernel-out
#                 copy the kernel that hobby_os assembled itself (with
#                 "asm @kernel.args") out of the disk, to build/kernel
#   make disasm PROG=calc
#                 show the machine code of a program from the disk, for
#                 example one that hobc compiled inside hobby_os
#   make newdisk  recreate disk.img from the files in disk/ and the programs
#                 (this ERASES whatever you wrote on the disk from hobby_os)
#   make test     run the compiler's and the assembler's tests (see
#                 tests/README.md)
#   make fuzz     compile random programs with hobc and with seed/hobc, and
#                 compare what they print (FUZZ="--count 500 --seed 7")
#   make seed     make the compiler just built the new seed/hobc (see below)
#   make clean    delete build outputs (disk.img is kept)

CROSS  := riscv64-unknown-elf-
AS     := $(CROSS)as
LD     := $(CROSS)ld
OBJDUMP:= $(CROSS)objdump
OBJCOPY:= $(CROSS)objcopy

# rv64imac: 64-bit base integer instructions + multiply (m), atomics (a),
# compressed 16-bit encodings (c). zicsr: the instructions that read and
# write control registers, which a kernel needs. (For the kernel only: the
# programs in assembly are assembled by hobby_os's own assembler, below.)
ASFLAGS := -march=rv64imac_zicsr -mabi=lp64

BUILD  := build
KERNEL := $(BUILD)/kernel.elf
# The kernel's files, in order, are listed in src/kernel.args: the
# arguments of hobby_os's assembler, to assemble the kernel inside hobby_os
# (asm @kernel.args).
SRCS   := $(basename $(filter %.s,$(shell sed 's/\#.*//' src/kernel.args)))
OBJS   := $(SRCS:%=$(BUILD)/%.o)
INCS   := $(wildcard src/*.inc)
# The kernel's sources go on the disk too.
KERNEL_SRCS := $(SRCS:%=src/%.s) $(INCS) src/linker.ld src/kernel.args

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
HOB_PROGS  := hello upper wc cp cmp spin ticker edit tokens asm
HOB_SRCS   := $(HOB_PROGS:%=user/%.hob) user/hobc.hob
HOB_BINS   := $(HOB_PROGS:%=$(BUILD)/user/%)
HOB_PARTS  := $(addprefix user/hob/,lexer.hob emit.hob runtime.hob symbols.hob \
              types.hob data.hob decl.hob expr.hob stmt.hob)
HOBC       := $(BUILD)/user/hobc
ASM_PROGS  := evil
ASM_BINS   := $(ASM_PROGS:%=$(BUILD)/user/%)
ASM_SRCS   := user/lib.s $(ASM_PROGS:%=user/%.s) user/edit.s user/user.ld
USER_BINS  := $(HOB_BINS) $(HOBC) $(ASM_BINS)

# The disk image. It lives outside build/ so that "make clean" doesn't erase
# your files. When a program or a file of disk/ changes, only that file is
# replaced on the disk: what you wrote from inside hobby_os is kept.
DISK       := disk.img
DISK_FILES := $(wildcard disk/*)

QEMU       := qemu-system-riscv64
# -machine virt  : a simple generic RISC-V board
# -bios default  : run QEMU's built-in OpenSBI firmware first
# -nographic     : no window; connect the serial port to this terminal
# -kernel        : load our ELF file into memory. Or another kernel: "make
#                  run BOOT=build/kernel" boots the one hobby_os assembled
#                  itself (copied out of the disk with "make kernel-out").
# -m             : amount of RAM. Try "make run MEM=512M": the kernel finds
#                  out by itself, from the device tree.
# -drive/-device : attach disk.img as a virtio disk, in the first virtio slot
#                  (registers at 0x10001000, interrupt 1)
# -global ...    : use modern virtio (version 2) rather than the legacy one
MEM        ?= 128M
BOOT       ?= $(KERNEL)
QEMU_FLAGS := -machine virt -bios default -nographic -m $(MEM) -kernel $(BOOT) \
              -global virtio-mmio.force-legacy=false \
              -drive file=$(DISK),if=none,format=raw,id=disk0 \
              -device virtio-blk-device,drive=disk0,bus=virtio-mmio-bus.0

.PHONY: all run dump disasm kernel-out test fuzz seed newdisk clean

# A rule that fails leaves no half-made file behind.
.DELETE_ON_ERROR:

all: $(KERNEL) $(USER_BINS)

$(BUILD):
	mkdir -p $(BUILD)

$(BUILD)/user:
	mkdir -p $(BUILD)/user

# Each .s file is assembled separately into an object file (.o); the linker
# then joins them. Labels marked .global in one file can be used in others.
$(BUILD)/%.o: src/%.s $(INCS) | $(BUILD)
	$(AS) $(ASFLAGS) -I src $< -o $@

# The linker joins the object files, placing everything as linker.ld says.
$(KERNEL): $(OBJS) src/linker.ld
	$(LD) -T src/linker.ld $(OBJS) -o $@

# A program in Hob: boot hobby_os in QEMU, compile it there with hobc, and
# copy the result out of its disk. (| $(KERNEL): the kernel must exist, but
# changing it doesn't mean compiling the programs again.)
$(HOB_BINS): $(BUILD)/user/%: user/%.hob $(HOBC) disk/std.hob | $(KERNEL)
	python3 tools/hobbuild.py $< $@ $(filter user/hob/%.hob,$^)

# The files a program imports, besides std.hob.
$(BUILD)/user/tokens: user/hob/lexer.hob

# A program in assembly: boot hobby_os, assemble it there with asm, which
# writes the program, at 0x40000000, as user/user.ld describes it (GNU's
# linker used that file until step 24; tests/asm.py still does, to check
# that asm writes the same bytes).
$(ASM_BINS): $(BUILD)/user/%: user/lib.s user/%.s user/user.ld $(BUILD)/user/asm | $(KERNEL)
	python3 tools/asmbuild.py $@ user/lib.s user/$*.s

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

$(BUILD)/stage1/hobc: $(HOBC_SRCS) seed/hobc | $(KERNEL)
	@mkdir -p $(@D)
	python3 tools/hobbuild.py --hobc seed/hobc user/hobc.hob $@ $(HOB_PARTS)

$(HOBC): $(BUILD)/stage1/hobc | $(BUILD)/user
	python3 tools/hobbuild.py --hobc $< user/hobc.hob $@ $(HOB_PARTS)
	@mkdir -p $(BUILD)/stage3
	python3 tools/hobbuild.py --hobc $@ user/hobc.hob $(BUILD)/stage3/hobc $(HOB_PARTS)
	cmp $@ $(BUILD)/stage3/hobc
	@echo "    hobc compiled itself into the same bytes."

# make seed: the compiler just built becomes the seed. Needed before the
# compiler's own source can use something new in the language: the seed has
# to understand it first (docs/19-self-hosting.md).
seed: $(HOBC)
	cp $(HOBC) seed/hobc

# $? = the prerequisites that changed (all of them if disk.img is missing).
$(DISK): $(USER_BINS) $(HOB_SRCS) $(HOB_PARTS) $(ASM_SRCS) $(KERNEL_SRCS) $(DISK_FILES)
	python3 tools/mkfs.py $(DISK) $?

run: $(KERNEL) $(DISK)
	$(QEMU) $(QEMU_FLAGS)

dump: $(KERNEL)
	$(OBJDUMP) -d $(KERNEL)

# A program file has no labels or sections: just bytes, loaded at 0x40000000.
# -b binary -m riscv:rv64 tells objdump to read it as raw RISC-V code.
disasm:
	@test -n "$(PROG)" || (echo "Usage: make disasm PROG=<a program on the disk>"; exit 1)
	@mkdir -p $(BUILD)
	python3 tools/mkfs.py --get $(DISK) $(PROG) $(BUILD)/disasm.bin
	$(OBJDUMP) -D -b binary -m riscv:rv64 --adjust-vma=0x40000000 $(BUILD)/disasm.bin

# The kernel hobby_os assembled: "asm @kernel.args" in its shell, then this
# (QEMU loads a flat binary at 0x80200000, like the ELF file).
kernel-out:
	@mkdir -p $(BUILD)
	python3 tools/mkfs.py --get $(DISK) kernel $(BUILD)/kernel

# The compiler's tests: see tests/run.py. TESTS="ptrs fib" runs only these.
# Then the assembler's: see tests/asm.py.
test: $(KERNEL) $(HOBC) $(BUILD)/user/tokens $(BUILD)/user/asm
	python3 tests/run.py $(TESTS)
	python3 tests/asm.py $(TESTS)

# Random programs, compiled by hobc and by seed/hobc: see tests/fuzz.py.
fuzz: $(KERNEL) $(HOBC)
	python3 tests/fuzz.py $(FUZZ)

newdisk: $(USER_BINS)
	python3 tools/mkfs.py --new $(DISK) $(DISK_FILES) $(USER_BINS) $(HOB_SRCS) $(HOB_PARTS) $(ASM_SRCS) \
	    $(KERNEL_SRCS)

clean:
	rm -rf $(BUILD)
