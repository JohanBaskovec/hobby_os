# hobby_os build file.
#
#   make        build build/os.img (a raw disk image)
#   make run    boot it in QEMU (opens a window)
#   make run-term  boot it in QEMU inside your terminal (no window)
#   make clean  delete build outputs

BUILD := build
IMG   := $(BUILD)/os.img

QEMU  := qemu-system-i386
QEMU_FLAGS := -drive format=raw,file=$(IMG)

.PHONY: all run run-term clean

all: $(IMG)

$(BUILD):
	mkdir -p $(BUILD)

$(BUILD)/boot.bin: src/boot.asm | $(BUILD)
	nasm -f bin $< -o $@

# The disk image is just the boot sector, padded to 1 MiB so that emulators
# see a reasonably sized hard disk.
$(IMG): $(BUILD)/boot.bin
	cp $< $@
	truncate -s 1M $@

run: $(IMG)
	$(QEMU) $(QEMU_FLAGS)

run-term: $(IMG)
	$(QEMU) $(QEMU_FLAGS) -display curses

clean:
	rm -rf $(BUILD)
