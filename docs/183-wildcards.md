# Step 183: wildcards

`rm notes1.txt notes2.txt notes3.txt` is a lot of typing. Now `rm
notes*.txt` does the same: sh turns a word with `*` or `?` into the
names it matches before it runs the command.

```
sh> ls work
a.txt   b.txt   c.hob
sh> echo work/*.txt
work/a.txt work/b.txt
sh> echo work/?.hob
work/c.hob
sh> echo 'work/*'
work/*
sh> echo work/*.zzz
work/*.zzz
```

- `*` matches any characters, or none.
- `?` matches exactly one.
- In quotes (`'*'` or `"*"`), they're just characters.
- A pattern that matches nothing stays as it is, so `rm *.zzz` says
  `*.zzz: no such file or folder` rather than running `rm` with nothing.
- The names come sorted, whatever order the folder has them in.

The programs don't know any of this. `rm` gets `rm a.txt b.txt`, as if
it had been typed. That's why the shell does it, not each program: every
program gets patterns for free.

## Matching

```
fn matches(pattern: []const u8, name: []const u8) -> bool {
    p: i64 = 0;
    n: i64 = 0;
    star: i64 = -1;                     // the last * seen,
    from: i64 = 0;                      // and where its match ends
    while n < name.len {
        if p < pattern.len && (pattern[p] == '?' || pattern[p] == name[n]) {
            p += 1;
            n += 1;
        } else if p < pattern.len && pattern[p] == '*' {
            star = p;
            from = n;
            p += 1;
        } else if star >= 0 {
            from += 1;                  // The * takes one more.
            p = star + 1;
            n = from;
        } else {
            return false;
        }
    }
    while p < pattern.len && pattern[p] == '*' {
        p += 1;
    }
    return p == pattern.len;
}
```

Each `*` starts by matching nothing. When the rest of the pattern
doesn't fit, the last `*` takes one more character and the rest is tried
again. It's enough to go back to the last `*`: everything before it has
matched already, and an earlier `*` taking more can't help a later
part match.

`*.txt` against `a.txt`:

- the `*` matches nothing, so `.` is compared with `a`: wrong;
- the `*` takes the `a`, so `.` is compared with `.`: right;
- then `txt` against `txt`, and the end.

## Where the names come from

Only the last part of a path can be a pattern. In `src/*.hob`, `expand`
lists the folder `src` (with `list`, as `ls` does) and keeps the names
that match `*.hob`. Each one is written with the folder as it was typed,
`src/a.hob`. A `*` in a folder's part (`*/notes.txt`) leaves the word as
it is.

The names are sorted as they're found: each one moves in after those
that come before it (`sorts_before`, character by character). It's an
insertion sort, fine for the size of a folder.

## Quotes

The word loop in `parse` already knew quotes. It now also notes whether
a `*` or a `?` came outside them:

```
wild = wild || quote == 0 && (d == '*' || d == '?');
```

Only a word with `wild` set is expanded. The quotes themselves are gone
by then: `'work/*'` reaches the command as `work/*`.

## 1023 characters

`echo work/*` in a folder of 30 files easily gives more than 127
characters of arguments. Until now, that's all the kernel copied for a
new program:

- `proc_spawn` (`src/proc.s`) puts the arguments at the top of the
  program's memory, in `ARGS_SIZE` bytes: 128 until now;
- `spawn_program` (`src/spawn.hob`) refused a command line longer than
  `TEXT`, also 128.

Both are 1024 now, so up to 1023 characters, then the 0. The top page of
the program's memory holds the arguments, and the stack starts right
under them, in the same page, as before.

One more thing had to move. `spawn_program` copies the command line
before it uses it, so the program can't change it meanwhile. That copy
was a local array, on the kernel's stack for this process, and that
stack is a single page for everything a system call does: reading the
program's file, the disk driver under that, and so on. 1024 bytes more
there would be a gamble. The copy gets a page of its own now:

```
page: i64 = page_alloc();
if page == 0 {
    return -ERR_NO_MEMORY;
}
defer page_free(page);
line: []u8 = (page as *u8)[0..TEXT];
```

`defer` (step 58) frees the page on every way out of the function, and
there are a dozen of them.

In sh, a command's words get 1024 bytes too (`WORDS`). A pattern that
gives more than that is refused, with "that command is too long".

## Tests

`tests/shell.py`, in a folder `wild` with `b.txt`, `a.txt` and `c.hob`
(made in that order):

- `echo wild/*` gives all three, sorted;
- `wild/*.txt`, `wild/?.hob` and `wild/*a*` each give the names they
  match;
- `'wild/*'` and `"wild/?.hob"`, in quotes, stay as they are;
- `wild/*.zzz` matches nothing, and stays as it is;
- `cat wild/*.txt` shows both files;
- in the folder, `echo *.t?t`;
- 8 files named `a_rather_long_name_N.txt`: `echo wild/a_*` passes 239
  characters of arguments, and they all come back;
- `rm wild/*`, then `rm wild`: the folder was empty.

## Exercises

- **[abc]**: `[abc]` matches one of a, b or c, and `[a-z]` one of a
  range. Add them to `matches`.
- **Folders too**: let `*/notes.txt` work. Expand the folder part first,
  then the name in each of the folders it gives.
- **Hidden files**: names that start with a dot aren't matched by `*`
  elsewhere: `.history` stays out of `rm *`. Should they be, here?
