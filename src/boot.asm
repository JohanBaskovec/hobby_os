; =============================================================================
; boot.asm - Step 1: the smallest possible "operating system"
; =============================================================================
;
; When a PC (or a virtual machine) powers on, the BIOS runs first. It looks at
; the boot disk, reads the very first sector (512 bytes) into memory at
; address 0x7C00, checks that the last two bytes are 0x55 0xAA, and if so it
; jumps to 0x7C00. That's it: those 512 bytes are now in charge of the machine.
;
; At this point the CPU is in "16-bit real mode", a compatibility mode that
; behaves like the original 1981 IBM PC: 16-bit registers, 1 MiB of memory,
; and no protection whatsoever. The BIOS still provides helper routines that
; we can call with the `int` instruction (software interrupts).
;
; Build:  nasm -f bin src/boot.asm -o build/boot.bin
; =============================================================================

[bits 16]           ; We start in 16-bit real mode, tell NASM to emit 16-bit code.
[org 0x7C00]        ; The BIOS loads us at 0x7C00, so labels must be offset by that.

start:
    ; --- 1. Set up the segment registers and the stack ----------------------
    ; In real mode, an address is segment * 16 + offset. We don't know what
    ; values the BIOS left in the segment registers, so we set them to 0:
    ; then "address = offset", which matches our [org 0x7C00].
    cli                 ; Disable interrupts while we touch the stack.
    xor ax, ax          ; ax = 0 (xor with itself is the classic way to zero).
    mov ds, ax          ; Data segment = 0
    mov es, ax          ; Extra segment = 0
    mov ss, ax          ; Stack segment = 0
    mov sp, 0x7C00      ; The stack grows DOWN from 0x7C00, below our code.
    sti                 ; Re-enable interrupts.

    ; --- 2. Print a message using the BIOS ----------------------------------
    mov si, message     ; si points to the first character of our string.
    call print_string

    ; --- 3. Nothing else to do: halt forever --------------------------------
.hang:
    hlt                 ; Sleep until the next interrupt...
    jmp .hang           ; ...then go back to sleep.

; -----------------------------------------------------------------------------
; print_string: print a zero-terminated string pointed to by SI.
; Uses BIOS interrupt 0x10, function 0x0E ("teletype output"): it prints the
; character in AL and moves the cursor forward.
; -----------------------------------------------------------------------------
print_string:
    mov ah, 0x0E        ; BIOS function: teletype output.
.next_char:
    lodsb               ; al = [ds:si], then si = si + 1.
    test al, al         ; Is it the terminating zero?
    jz .done            ; Yes: we're finished.
    int 0x10            ; No: ask the BIOS to print it.
    jmp .next_char
.done:
    ret

; -----------------------------------------------------------------------------
; Data. 13 = carriage return (go to column 0), 10 = line feed (go down a line).
; -----------------------------------------------------------------------------
message: db "Hello from hobby_os!", 13, 10
         db "I am 512 bytes of assembly, running on bare metal.", 13, 10, 0

; -----------------------------------------------------------------------------
; Boot signature. A boot sector must be exactly 512 bytes and end with
; 0x55 0xAA. `times` pads the gap with zeros. `$` is the current address and
; `$$` the start of the section, so ($ - $$) is how many bytes we've used.
; -----------------------------------------------------------------------------
times 510 - ($ - $$) db 0
dw 0xAA55           ; x86 is little-endian: this is stored as 0x55, 0xAA.
