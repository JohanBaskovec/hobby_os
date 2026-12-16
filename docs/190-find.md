# Step 190: find

`ls` shows one folder. To ask "where are all my Hob files?" or "which of
these are links?", you'd `cd` into each folder in turn and look. `find`
does that walk for you: it goes down into every folder under the one you
give it and prints each path it meets, or only the ones you ask for.

```
sh> find / -name 'sans*'
/sans.font
/sans_big.font
/sans_bold.font
/sans_bold_big.font
sh> find ft
ft/one.txt
ft/s
ft/sub
ft/sub/three.hob
ft/sub/two.txt
sh> find ft -type f -name '*.txt'
ft/one.txt
ft/sub/two.txt
sh> find ft -type l
ft/s
```

Unix's `find` has dozens of tests and actions (`-size`, `-newer`,
`-exec`...). Ours has the two most used: `-name` and `-type`. Several
folders can be given, and with none it starts from `.`.

## A walk, depth first

`walk(folder)` lists the folder, sorts its names, and goes through them:
it prints each one that's wanted, and when one is a folder, it calls
itself on it before going on to the next name. So a folder's contents
come right after it, and the output reads like a tree:

```
walk("ft")
    ft/one.txt
    ft/s
    ft/sub            -> walk("ft/sub")
                             ft/sub/three.hob
                             ft/sub/two.txt
```

This is recursion on the program's stack, one frame per level. Folders
aren't deep in practice, and the stack grows when it needs to (step 73).
What each level keeps is small: the folder's entries live on the heap,
not in the frame.

### Room for a folder

`list(folder, entries)` fills what room it's given, and returns how many
entries the folder really holds, even when that's more. So `walk` first
asks with room for 32; when the answer is bigger, it frees that and asks
again with room for all of them. Most folders take one call.

### Paths, made and given back

Each name becomes a path, `join(folder, name)`: the folder, a `/`, the
name. At the root, `/` is already there, so `/` and `docs` make `/docs`,
not `//docs` (which step 163 made mean another machine). The path is
allocated, used for the print and the walk below it, then freed: on a big
disk, `find /` makes thousands of them, and free (step 133) puts each
one back for the next.

## -name: sh's wildcards, shared

The pattern after `-name` is the same as sh's wildcards (step 183): `*`
for any characters, `?` for any one. sh had the matching code as
`matches`; now find needs it too, so it moved into std as `name_matches`,
and sh calls it from there. One copy, tested once, for both.

The quotes matter:

```
sh> find / -name '*.font'        find gets *.font
sh> find / -name *.font          sh expands it first, in the current folder
```

Without them, sh would expand `*.font` against the names *here* before find
ever saw it, just as a Unix shell does. In quotes, sh leaves it alone
(step 183) and find matches it against the names in each folder.

The name is matched, not the whole path: `-name '*.txt'` is about the
last part, `ft/sub/two.txt` matches because `two.txt` does.

## -type, and links

`-type f` is a file, `d` a folder, `l` a link (step 189). An entry from
`list` says which with its `folder` and `link` fields.

find doesn't go into a link, even one to a folder. A link can point
anywhere, above itself too:

```
sh> ln -s .. ft/up
sh> find ft          ft/up/ft/up/ft/up/...
```

The kernel stops a path that goes through more than 8 links (step 189),
so this wouldn't run forever, but it would print a lot of nonsense first.
Unix's find doesn't follow links either, unless given `-L`.

## When a folder can't be read

`find nope` prints `find: nope: no such file or folder` on the errors
stream and goes on with the other folders given; at the end it exits with
1 if anything went wrong, 0 if not, so `find x && echo found all` (step
184) works as it should.

## List, in a real program

The folders given are kept in a `List[[]const u8]` (step 187): pushed as
the arguments are read, then gone through with `.all()`. find was the
first program to use std's List outside the tests, and it sorts each
folder's entries with `order.sort` (step 80).

## Trying it

```
sh> find / -name '*.font'
sh> find / -type d
sh> find / -type l
sh> mkdir a; mkdir a/b; write a/b/c.txt hi; find a
```

## What's next

find answers "where is it?". Step 191's `df` and `du` answer "how much
room is left, and who took it?".
