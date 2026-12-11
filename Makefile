# hobby_os build file.
#
#   make          build build/kernel.elf
#   make run      boot it in QEMU; the serial console is your terminal.
#                 Quit with the shell command "shutdown", or Ctrl-A then X.
#   make dump     show the machine code next to each instruction
#   make disasm PROG=calc
#                 show the machine code of a program from the disk, for
#                 example one that hobc compiled inside hobby_os
#   make newdisk  recreate disk.img from the files in disk/ and the programs
#                 (this ERASES whatever you wrote on the disk from hobby_os)
#   make clean    delete build outputs (disk.img is kept)

CROSS  := riscv64-unknown-elf-
AS     := $(CROSS)as
LD     := $(CROSS)ld
OBJDUMP:= $(CROSS)objdump
OBJCOPY:= $(CROSS)objcopy

# rv64imac: 64-bit base integer instructions + multiply (m), atomics (a),
# compressed 16-bit encodings (c). zicsr: the instructions that read and
# write control registers, which a kernel needs.
ASFLAGS := -march=rv64imac_zicsr -mabi=lp64

BUILD  := build
KERNEL := $(BUILD)/kernel.elf
SRCS   := kernel trap dtb page vm timer plic uart console disk fs \
          proc syscall shell string print sbi
OBJS   := $(SRCS:%=$(BUILD)/%.o)
INCS   := $(wildcard src/*.inc)

# The programs. They end up as files on the disk, named like their source:
# user/edit.hob -> edit.
#  - Written in Hob (user/*.hob): compiled by hobc, INSIDE hobby_os (see
#    tools/hobbuild.py). Their sources go on the disk too, to be changed and
#    compiled again from inside hobby_os, and so do the parts of the
#    compiler written in Hob (user/hob/*.hob), which hobc1 and tokens import.
#  - Written in assembly (user/*.s), each linked with user/lib.s: the
#    compiler, hobc, and evil (which does what Hob won't let a program do).
#    hobc1 is the same compiler, written in Hob (step 18).
HOB_PROGS  := hello upper wc cp spin ticker edit tokens hobc1
HOB_SRCS   := $(HOB_PROGS:%=user/%.hob)
HOB_BINS   := $(HOB_PROGS:%=$(BUILD)/user/%)
HOB_PARTS  := $(addprefix user/hob/,lexer.hob emit.hob runtime.hob symbols.hob \
              types.hob data.hob decl.hob expr.hob stmt.hob)
ASM_PROGS  := evil hobc
ASM_BINS   := $(ASM_PROGS:%=$(BUILD)/user/%)
USER_BINS  := $(HOB_BINS) $(ASM_BINS)

# The disk image. It lives outside build/ so that "make clean" doesn't erase
# your files. When a program or a file of disk/ changes, only that file is
# replaced on the disk: what you wrote from inside hobby_os is kept.
DISK       := disk.img
DISK_FILES := $(wildcard disk/*)

QEMU       := qemu-system-riscv64
# -machine virt  : a simple generic RISC-V board
# -bios default  : run QEMU's built-in OpenSBI firmware first
# -nographic     : no window; connect the serial port to this terminal
# -kernel        : load our ELF file into memory
# -m             : amount of RAM. Try "make run MEM=512M": the kernel finds
#                  out by itself, from the device tree.
# -drive/-device : attach disk.img as a virtio disk, in the first virtio slot
#                  (registers at 0x10001000, interrupt 1)
# -global ...    : use modern virtio (version 2) rather than the legacy one
MEM        ?= 128M
QEMU_FLAGS := -machine virt -bios default -nographic -m $(MEM) -kernel $(KERNEL) \
              -global virtio-mmio.force-legacy=false \
              -drive file=$(DISK),if=none,format=raw,id=disk0 \
              -device virtio-blk-device,drive=disk0,bus=virtio-mmio-bus.0

.PHONY: all run dump disasm test newdisk clean

all: $(KERNEL) $(USER_BINS)

$(BUILD):
	mkdir -p $(BUILD)

$(BUILD)/user:
	mkdir -p $(BUILD)/user

$(BUILD)/user/hob:
	mkdir -p $(BUILD)/user/hob

# Each .s file is assembled separately into an object file (.o); the linker
# then joins them. Labels marked .global in one file can be used in others.
$(BUILD)/%.o: src/%.s $(INCS) | $(BUILD)
	$(AS) $(ASFLAGS) -I src $< -o $@

# The linker joins the object files, placing everything as linker.ld says.
$(KERNEL): $(OBJS) src/linker.ld
	$(LD) -T src/linker.ld $(OBJS) -o $@

# A program: assemble, link at 0x40000000 (see user/user.ld), then keep only
# the raw bytes ("flat binary"): our kernel doesn't read ELF files.
$(BUILD)/user/%.o: user/%.s | $(BUILD)/user
	$(AS) $(ASFLAGS) -I user/hob $< -o $@

# The parts of the Hob compiler (user/hob/), shared by the programs that
# use them: tokens (step 10, just the lexer) and hobc, the compiler.
HOB_INC  := user/hob/tokens.inc user/hob/emit.inc user/hob/symbols.inc \
            user/hob/types.inc
HOB_OBJS := $(BUILD)/user/hob/lexer.o $(BUILD)/user/hob/emit.o \
            $(BUILD)/user/hob/expr.o $(BUILD)/user/hob/runtime.o \
            $(BUILD)/user/hob/symbols.o $(BUILD)/user/hob/decl.o \
            $(BUILD)/user/hob/stmt.o $(BUILD)/user/hob/types.o \
            $(BUILD)/user/hob/data.o

$(BUILD)/user/hob/%.o: user/hob/%.s $(HOB_INC) | $(BUILD)/user/hob
	$(AS) $(ASFLAGS) -I user/hob $< -o $@

$(BUILD)/user/hobc.o: $(HOB_INC)

# (--no-warn-rwx-segments: yes, a program is one block that's readable,
# writable and executable; the kernel maps its pages R W X. Separating code
# and data, as the kernel does for itself, is a possible improvement.)
$(BUILD)/user/%.elf: $(BUILD)/user/lib.o $(BUILD)/user/%.o user/user.ld
	$(LD) --no-warn-rwx-segments -T user/user.ld $(BUILD)/user/lib.o $(BUILD)/user/$*.o -o $@

# hobc is made of several parts: its own file, and the parts of the
# compiler.
$(BUILD)/user/hobc.elf: $(BUILD)/user/lib.o $(BUILD)/user/hobc.o $(HOB_OBJS) user/user.ld
	$(LD) --no-warn-rwx-segments -T user/user.ld $(filter %.o,$^) -o $@

$(ASM_BINS): $(BUILD)/user/%: $(BUILD)/user/%.elf
	$(OBJCOPY) -O binary $< $@

# A program in Hob: boot hobby_os in QEMU, compile it there with hobc, and
# copy the result out of its disk. (| $(KERNEL): the kernel must exist, but
# changing it doesn't mean compiling the programs again.)
$(HOB_BINS): $(BUILD)/user/%: user/%.hob $(BUILD)/user/hobc disk/std.hob | $(KERNEL)
	python3 tools/hobbuild.py $< $@ $(filter user/hob/%.hob,$^)

# The files a program imports, besides std.hob.
$(BUILD)/user/tokens: user/hob/lexer.hob
$(BUILD)/user/hobc1: $(HOB_PARTS)

.PRECIOUS: $(BUILD)/user/%.o $(BUILD)/user/%.elf $(BUILD)/user/hob/%.o

# $? = the prerequisites that changed (all of them if disk.img is missing).
$(DISK): $(USER_BINS) $(HOB_SRCS) $(HOB_PARTS) $(DISK_FILES)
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

# The compiler's tests: see tests/run.py. TESTS="ptrs fib" runs only these.
# They run twice: with hobc, then with hobc1, the compiler written in Hob.
# Both must pass every test, and write the very same programs, byte for
# byte (diff -r compares the two folders of programs).
test: $(KERNEL) $(BUILD)/user/hobc $(BUILD)/user/hobc1 $(BUILD)/user/tokens
	rm -rf $(BUILD)/tests
	python3 tests/run.py --save $(BUILD)/tests/hobc $(TESTS)
	python3 tests/run.py --hobc $(BUILD)/user/hobc1 --save $(BUILD)/tests/hobc1 $(TESTS)
	diff -r $(BUILD)/tests/hobc $(BUILD)/tests/hobc1
	@echo "hobc and hobc1 wrote the same programs."

newdisk: $(USER_BINS)
	python3 tools/mkfs.py --new $(DISK) $(DISK_FILES) $(USER_BINS)

clean:
	rm -rf $(BUILD)
