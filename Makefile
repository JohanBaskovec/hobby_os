# hobby_os build file.
#
#   make          build build/kernel.elf
#   make run      boot it in QEMU; the serial console is your terminal.
#                 Quit with the shell command "shutdown", or Ctrl-A then X.
#   make dump     show the machine code next to each instruction
#   make newdisk  recreate disk.img from the files in disk/ (this ERASES
#                 whatever you wrote on the disk from inside hobby_os)
#   make clean    delete build outputs (disk.img is kept)

CROSS  := riscv64-unknown-elf-
AS     := $(CROSS)as
LD     := $(CROSS)ld
OBJDUMP:= $(CROSS)objdump

# rv64imac: 64-bit base integer instructions + multiply (m), atomics (a),
# compressed 16-bit encodings (c). zicsr: the instructions that read and
# write control registers, which a kernel needs.
ASFLAGS := -march=rv64imac_zicsr -mabi=lp64

BUILD  := build
KERNEL := $(BUILD)/kernel.elf
SRCS   := kernel trap dtb page vm timer plic uart console disk fs \
          shell string print sbi
OBJS   := $(SRCS:%=$(BUILD)/%.o)
INCS   := $(wildcard src/*.inc)

# The disk image. It lives outside build/ so that "make clean" doesn't erase
# your files, and it's only created if it doesn't exist yet.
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

.PHONY: all run dump newdisk clean

all: $(KERNEL)

$(BUILD):
	mkdir -p $(BUILD)

# Each .s file is assembled separately into an object file (.o); the linker
# then joins them. Labels marked .global in one file can be used in others.
$(BUILD)/%.o: src/%.s $(INCS) | $(BUILD)
	$(AS) $(ASFLAGS) -I src $< -o $@

# The linker joins the object files, placing everything as linker.ld says.
$(KERNEL): $(OBJS) src/linker.ld
	$(LD) -T src/linker.ld $(OBJS) -o $@

$(DISK):
	python3 tools/mkfs.py $(DISK) $(DISK_FILES)

run: $(KERNEL) $(DISK)
	$(QEMU) $(QEMU_FLAGS)

dump: $(KERNEL)
	$(OBJDUMP) -d $(KERNEL)

newdisk:
	rm -f $(DISK)
	python3 tools/mkfs.py $(DISK) $(DISK_FILES)

clean:
	rm -rf $(BUILD)
