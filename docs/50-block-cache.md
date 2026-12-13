# Step 50: a block cache

**Goal:** stop reading the same sectors from the disk again and again.
Step 49 found that the disk is what the harts wait for most: a disk read
waits for the device with the kernel lock held, so every other hart that
needs the kernel waits too. And most reads are reads of something read a
moment ago: `std.hob` for every compile, `hobc` itself, the folder we're
in, the program just started.

Now the sectors read stay in memory, in the **block cache**:

```
hobby> wc std.hob
667 lines, 3645 words, 22333 bytes
hobby> cache
Block cache: 100 of 2048 sectors (50 KiB)
Reads:       2 found in the cache, 100 from the disk (1%)
Writes:      0, to the disk and the cache
hobby> wc std.hob
667 lines, 3645 words, 22333 bytes
hobby> cache
Block cache: 100 of 2048 sectors (50 KiB)
Reads:       71 found in the cache, 100 from the disk (41%)
Writes:      0, to the disk and the cache
```

The second `wc` made 69 reads (the program `wc`, `std.hob`, the folder),
and the disk none. On 3 harts, 3 copies at once (`bench`, step 49), with
the cache and without:

| 3 copies on 3 harts | Without the cache | With it |
|---|---|---|
| `bench wc std.hob` | 0.070 s | 0.005 s |
| `bench hobc primes.hob` | 0.33 s | 0.17 s |

Every operating system has one. Unix had it from its first versions (the
"buffer cache"); Linux's "page cache" holds files the same way, and uses
all the memory nobody else wants for it.

## Where it goes

Everything that reads the disk calls `disk_read(sector, buffer)`, and
everything that writes calls `disk_write(sector, buffer)`: the file system
(`fs.s`), open files (`file.hob`), the shell's `sector`. About twenty
callers. The cache goes between them and the device, under the same two
names, so none of them changes:

```
fs.s, file.hob, ...  ->  disk_read / disk_write      (disk.s: to the cache)
                         cache_read / cache_write    (cache.hob)
                         disk_device_read / _write   (disk.s: the device,
                                                      disk_read until now)
```

`disk.s` passes the cache along, because the cache is written in Hob, as a
part of the kernel (`hobc -k`, step 30), and a part has no globals: the
memory for its `Cache` is in `disk.s`'s `.bss`.

```
disk_read:
    mv      a2, a1              # (sector, buffer) -> (cache, sector, buffer)
    mv      a1, a0
    la      a0, block_cache
    j       cache_read
```

How big is a `Cache`? `cache.hob` knows (`size_of(Cache)`), `disk.s`
reserves `CACHE_BYTES`. If one changes without the other, the kernel would
write past its room into whatever follows. So `disk_init` asks first:
`cache_init(cache, CACHE_BYTES)` says whether the two agree, and the
kernel stops with a message if they don't.

## Reading

```
fn cache_read(c: *Cache, sector: i64, buf: i64) {
    slot: i64 = cache_find(c, sector);
    if slot >= 0 {                      // A hit: no disk.
        c.hits += 1;
        cache_use(c, slot);
        copy_sector(buf, cache_data(c, slot));
        return;
    }
    c.misses += 1;                      // A miss: the disk, into the cache.
    slot = cache_take(c, sector);
    ...
    disk_device_read(sector, cache_data(c, slot));
    copy_sector(buf, cache_data(c, slot));
}
```

A hit costs a copy of 512 bytes: 64 loads and 64 stores. A miss costs
what a read always cost, and a copy.

The cache holds 2048 sectors, 1 MiB. Its memory comes from the page
allocator as it fills, a page (8 sectors) at a time. A disk of 4 MiB, and
all of `hobc`, its sources and `std.hob`, fit with room to spare. If
there's no page left, the read goes straight to the disk, as before: the
cache is a help, never a need.

### Finding a sector: a hash table

Looking at 2048 slots for each read would cost more than it saves. Each
sector goes in a **bucket**, `sector % 512`, and each bucket has a chain
of the slots holding its sectors. With 2048 sectors in 512 buckets, a
chain has 4 slots at most, usually fewer: a search looks at a handful.

```
bucket[sector % 512] -> slot -> slot -> slot     (chain[slot]: the next)
```

### Making room: the least recently used

When the 2048 slots are full, a new sector takes the place of an old one.
Which? The one nobody has asked for for the longest time: what was used a
moment ago is likely to be used again soon, and what wasn't used for a
long time probably won't be. That's **LRU**, "least recently used".

The slots are in a list, from the most recently used to the least:

```
newest -> slot -> slot -> ... -> slot <- oldest
```

A slot used (`cache_use`) moves to the front: out of the list (its
neighbours link to each other), then in front of `newest`. A new sector
takes the slot at the back, `oldest`, after leaving its old bucket's
chain. Each slot knows both neighbours (`newer`, `older`), so all of this
is a few stores, whatever the size of the cache: a doubly linked list.

The links are slot numbers plus one. 0 means "none", which is what the
kernel's `.bss` holds at start: an empty cache needs no setting up.

## Writing: through

A write goes to the disk at once, and into the cache ("write-through").
The disk is always up to date: Ctrl-A X right after a command, a `reboot`,
`mkfs.py` reading `disk.img` afterwards, nothing is ever missing.

Couldn't writes wait in the cache too? The file system writes some
sectors again and again: for each block of a file it allocates, it
rewrites the FAT sector that says which block comes next. Compiling
`primes.hob` (22 sectors of program) asks for 55 to 90 sector writes.
Kept in the cache, "dirty", they could go to the disk once.

The catch: until they're written, they exist nowhere but in memory, and
QEMU stopped then loses them. They have to be written before anyone can
notice: when the kernel goes back to a program, when a process gives its
hart back (it ended, or sleeps), after each command of the shell, before
`reboot`. That version was written and measured: two compiles asked for
143 sector writes, and 110 went to the disk. 23% saved, because `hobc`
writes its program in many small `write` calls, and each call ends with
its sectors on the disk. Not worth four places where forgetting a flush
loses files. Linux does keep its writes (for up to 30 seconds), and asks
you to `sync` before pulling the plug.

## What's left

Writes still wait for the disk, and with the kernel lock. On one hart, a
compile takes 0.055 s; three at once take 0.17 s, no faster than one after
the other:

```
hobby> bench hobc primes.hob
hobc: wrote primes (10868 bytes)
copies  time       speed-up  busy  lock
     1  0.085 s      1.00    33%    0%
     2  0.166 s      1.02    65%   36%
     3  0.232 s      1.09    87%   44%
```

Those writes, dozens per compile, each waiting for the disk with the lock
held: that's step 51.

## Testing

`tests/cache.py` boots a disk with three files of 640 KiB: `big1` and
`big2` the same random bytes, `big3` the same but for byte 600000. It
checks `cache`'s lines; that a file read twice goes to the disk once (the
misses don't grow, the hits do); that a file written, then written again,
reads back the new text, and that `disk.img`, read on your computer
afterwards (`mkfs.py --get`), has it too. Then `cmp big1 big2`, which reads
1.25 MiB: more than the cache holds, so it fills up, and the least
recently used sectors make room. The answers must stay right: "the same",
and for `big3` the difference at byte 600000. Twice, the second time with
the cache already full.

Everything else tests it too: every test that reads a file now reads
through the cache.

## The cost

| | |
|---|---|
| `cache.hob` | ~150 lines of Hob, half of them comments |
| `disk.s` | `disk_read` and `disk_write` go to the cache; the device's are `disk_device_read` and `disk_device_write`; `cmd_cache` |
| `shell.s` | the `cache` command |
| memory | 70 KiB of tables in `.bss`, up to 1 MiB of pages |

## Try it

```
make run
hobby> cache
hobby> time hobc primes.hob
hobby> time hobc primes.hob
hobby> cache
hobby> bench wc std.hob
```

The first `hobc` reads `hobc` (111 KB), `std.hob` and `primes.hob` from
the disk, the second from the cache.

### Exercises

- **Read ahead**: a program read sector n of a file; it will probably want
  n+1 next. Read a few more sectors into the cache on a miss (the virtio
  disk can take a request for several sectors at once: one wait for all).
  Does `time hobc primes.hob` get faster the first time?
- **Write back**: keep the writes in the cache, and add a `sync` command
  (and a call before `reboot`) that writes them. Measure `bench hobc
  primes.hob`. Then stop QEMU with Ctrl-A X before `sync`: what's lost?
- **Bigger**: with `make run MEM=512M`, let the cache take 1/16 of the
  free memory at start (`pages_free`). The tables can't be in `.bss` then:
  where do they go?
- **Who uses it**: count hits and misses per file. Which files are read
  the most?

## Next

Step 51: a disk that sleeps. While the disk works, the kernel lock is
free: the file system gets a lock of its own, and the other harts go on.
