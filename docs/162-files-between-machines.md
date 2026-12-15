# Step 162: files sent from one machine to the other

**Goal:** a machine shares a folder; the others take files from it and
put files in it.

```
hobby> fileserve &                      (on beta)
hobby> send notes.txt beta              (on alpha)
send: 412 bytes to beta:/notes.txt
hobby> fetch beta                       (on alpha)
notes.txt               412
photos/
hobby> fetch beta:/notes.txt copy.txt   (on alpha)
fetch: 412 bytes into copy.txt
```

## fileserve

It shares `/public`, on TCP port 7778. Each connection gets a copy of it
(`fileserve -c`, as serve since step 43), and carries one request, a
line, then its answer:

| request | answer |
|---|---|
| `LIST /photos` | `OK`, then a line each: `d name` (a folder), `f size name` (a file); the end: the connection closes |
| `GET /notes.txt` | `OK 412`, then the 412 bytes |
| `PUT /notes.txt 412`, then the bytes | `OK` |

or `ERR` and why. A path starts at `/public`'s `/`, and can't go up
(`..`): only what's in `/public` is shared. A PUT that doesn't all come
leaves no half file. It says each request on its console, as serve
does: `PUT /notes.txt: 412 bytes`.

That's FTP's idea (1971), and HTTP's (step 42: `serve`), made smaller: a
line of text to ask, the size before the bytes, so the other end knows
where they end.

## netfiles.hob

The clients' side, a library: `find_machine("beta")` asks "hobby?"
(step 161) and takes the address of the one with that name (or an
address, as text); `ask(ip, request)` connects and sends the line;
`answer_of` reads `OK ...` or `ERR why`. A `Reader` reads the connection
a line, or some bytes, at a time: what `read` gave beyond the line waits
in its buffer for the bytes after it.

## fetch and send

`fetch beta:/notes.txt [file]` GETs into a file here (its own name if
none is given); `fetch beta:/photos/` (or `fetch beta`) LISTs. `send
file beta[:/path]` PUTs: the size first (file_size), then the file, 4 KB
at a time.

## A root of 512

With fileserve, fetch, send and netfiles.hob, the disk `make newdisk`
fills had 255 files in its root, and the root holds 256 (32 blocks of 8
entries): `mk` (step 123), writing hobc2, found it full, with 3 MiB of
the disk still free. Other folders grow a block at a time; only the root
has a fixed size, in the superblock. tools/mkfs.py gives it 64 blocks
now, 512 entries; the journal moves to 129-209, the contents start at
210. The kernel, the boot loader and `check` read the layout in the
superblock, so nothing else changes; a disk of steps 137-161 is still
read, and mkfs.py (`make run`) makes it today's, as since step 122.

## The test

`tests/two.py`: beta runs `fileserve &`; alpha sends hello.txt, and beta's
`/public/hello.txt` is it; alpha fetches it back under another name;
LIST shows it; a file that isn't there, a path that goes up, a machine
that isn't there: each said. tests/fs.py: the 512th entry, then a full
root; a disk of the old layout read, then upgraded.

## What's next

Step 163: the other machine's folders in Files.
