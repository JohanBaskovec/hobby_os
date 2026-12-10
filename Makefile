# hobby_os build file.
#
#   make        build build/kernel.elf
#   make run    boot it in QEMU; the serial console is your terminal.
#               Quit with the shell command "shutdown", or Ctrl-A then X.
#   make dump   show the machine code next to each instruction
#   make clean  delete build outputs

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
SRCS   := kernel trap dtb page timer plic uart console shell string print sbi
OBJS   := $(SRCS:%=$(BUILD)/%.o)
INCS   := $(wildcard src/*.inc)

QEMU       := qemu-system-riscv64
# -machine virt  : a simple generic RISC-V board
# -bios default  : run QEMU's built-in OpenSBI firmware first
# -nographic     : no window; connect the serial port to this terminal
# -kernel        : load our ELF file into memory
# -m             : amount of RAM. Try "make run MEM=512M": the kernel finds
#                  out by itself, from the device tree.
MEM        ?= 128M
QEMU_FLAGS := -machine virt -bios default -nographic -m $(MEM) -kernel $(KERNEL)

.PHONY: all run dump clean

all: $(KERNEL)

$(BUILD):
	mkdir -p $(BUILD)

# Each .s file is assembled separately into an object file (.o); the linker
# then joins them. Labels marked .global in one file can be used in others.
$(BUILD)/%.o: src/%.s $(INCS) | $(BUILD)
	$(AS) $(ASFLAGS) -I src $< -o $@

# --no-warn-rwx-segments: the linker warns that our memory is readable,
# writable and executable all at once. That's true and fine for now; we'll
# separate permissions when we set up paging.
$(KERNEL): $(OBJS) src/linker.ld
	$(LD) --no-warn-rwx-segments -T src/linker.ld $(OBJS) -o $@

run: $(KERNEL)
	$(QEMU) $(QEMU_FLAGS)

dump: $(KERNEL)
	$(OBJDUMP) -d $(KERNEL)

clean:
	rm -rf $(BUILD)
