# Step 182: Tab completion

Step 181 gave sh its own line editor. Now that sh sees every key, Tab
can do something useful: it finishes the word being typed.

```
sh> hel⇥             →   sh> hello 
sh> cat hello.t⇥     →   sh> cat hello.txt 
sh> cd wor⇥          →   sh> cd work/
sh> cat ta⇥          →   sh> cat tab
sh> cat tab⇥
tabdir/  tab1.txt  tab2.txt  
sh> cat tab
```

## Which names

The word is what's before the cursor, back to a space or one of `| < >
&`. Which names count depends on where the word is:

- **A command's first word** (at the start of the line, or after a `|`)
  is a program. The names are sh's own commands (`cd`, `exit`, `kill`,
  `history`), and the files where `spawn` looks for programs: the
  current folder, then the root (`src/spawn.hob`, `root_path`).
  Folders don't count. Neither do names with a dot: `hello.txt` isn't a
  program, `hello` is. hobby_os has no mark that says a file is a
  program, so the dot is the best guess there is.
- **Any other word** is a file or a folder. If the word has a `/`, the
  folder is what comes before the last one: `src/ke` looks in `src` for
  names that start with `ke`, and `/da` looks in the root.

## What's typed

```
struct Found {                  // the names that start the same
    count: i64,
    common: [48]u8,             // what they all start with
    common_len: i64,
    folder: bool,               // (when there's one: a folder?)
    listing: bool,              // the second time: show them
}
```

`look` goes through the names, and `consider` takes each one that starts
with the word:

- the first one is copied into `common`;
- each one after it makes `common` shorter, down to where the two
  differ.

So at the end, `common` is the longest start the names share. Then:

- **One name**: the rest of it is typed, then a space after a file, so
  the next word can follow, or a `/` after a folder, so the next Tab
  looks inside it.
- **Several, with more in common than what's typed**: that much is
  typed. `ta` becomes `tab`.
- **Several, and nothing more in common**: Tab lists them under the
  line, then shows the prompt and the line again, with the cursor where
  it was. `look` runs a second time with `listing` set: now `consider`
  prints each name instead of counting it. The names come in the
  folder's order, as `ls` lists them.
- **None**: nothing happens.

Typing the rest goes through `insert`, which makes room in the line the
same way a typed character does (from the end: step 181's trap). At the
end of the line it prints only what's new, so the line on the screen
and on the serial port reads as if it had been typed.

A program that's in both the current folder and the root is the same
name found twice. `consider` doesn't count it twice when it's the first
one found, so `hel` still completes with a space after it.

## Tab in a Terminal window

Tab is `\t` in the keyboard's table (`src/virtio.hob` and `disk/gfx.hob`
agree). The Terminal sends keys as they are while sh's prompt is up, so
Tab reaches sh as character 9, as it does at the console. Nothing in the
Terminal changed.

## Tests

- `tests/shell.py`, at the console:
  - `hel` and Tab runs hello: not `hello.txt`, which has a dot;
  - `cat hello.t` and Tab: `hello.txt`;
  - `cat tabd`, Tab, Tab: the folder, its `/`, then the one file inside;
  - `cat ta`, Tab, Tab: `tab`, then the three names, the prompt, and
    `cat tab` again;
  - `2` and Tab after that: the line goes on, `cat tab2.txt`.
- `tests/screen.py`, in a Terminal: `ech`, Tab, `tab`, Enter shows `echo
  tab`, then `tab`.

## Exercises

- **In order**: the names listed come in the folder's order. Keep them
  (up to 64, say) and print them sorted.
- **Columns**: print the list in columns, as wide as the longest name,
  as many as fit in 80 characters.
- **Programs, really**: a program is raw machine code (step 7), with
  nothing at its start that says so. Give program files a mark: four
  bytes that hobc writes first, and that `proc_spawn` checks and skips.
  Then Tab can read the first four bytes of each name, and drop the dot
  rule. What does it cost, in a folder of 200 files?
