# Step 168: every key

**Goal:** no key left out. The keypad types, and keys past 127 (the
Calculator key, Home, Print) reach the programs.

## Keys past 127

The keyboard (step 33) says which key with Linux's codes: Esc is 1, A
is 30, the arrows 103 to 108. The kernel kept a `down` flag for each
code below 128 and dropped the others: a PC's usual keys all have
codes below 128. Many keyboards have more: the Calculator key is 140, a browser's Home 172,
Print (as some keyboards send Print Screen) 210, F13 to F24 183 to 194.
The kernel follows the codes below 512 now, as gfx.hob's `KEY_COUNT`
already did (the mouse's buttons are 272 and up): `kbd_event` drops
nothing a keyboard sends but the rarest, and a program in raw mode gets
every key in its ring (`+code` down, `-code` up, 16 bits each: room
for them all).

desk gives three of them a use:

| key | code | does |
|---|---|---|
| Calculator | 140 | opens the Calculator (or brings it to the front) |
| Home | 172 | opens the Page Viewer, at its home page |
| Print | 210 | Print Screen, as 99 does (step 158) |

## The keypad

A keypad's keys have codes of their own: 71 to 83 for 7 8 9 - 4 5 6 +
1 2 3 0 ., 96 for its Enter, 98 for /, 55 for *. With Num Lock on, a PC
types their digits; off, they're arrows, Home, Page Up... hobby_os
has no Num Lock: its keypad is always digits.

- At the shell (src/virtio.hob), `kbd_keypad` gives each its character
  before the layout (55, '*', was already in it).
- To programs, `gfx_key` (disk/gfx.hob) gives the digits, '.', '-', '/'
  and Enter as the main keyboard's: the keypad's 7 is `KEY_7`, its Enter
  `KEY_ENTER`. A program that knows Enter knows the keypad's, with
  nothing new to learn: the Calculator, the Editor, a dialog's OK. Its
  + and * have no twin (on the main keyboard they're Shift-= and
  Shift-8), so they stay themselves, and `gfx_char_of` types them.

## The test

tests/screen.py, at the shell: `echo`, then 4 2 - 1 . 5 / + * and
Enter, all on the keypad, says `42-1.5/+*`. In desk: the Calculator
key opens the Calculator; 7 * 6 and Enter on the keypad show 42; Home
opens the Page Viewer.

## What's next

Step 169: string constants in Hob.
