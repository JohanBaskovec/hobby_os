# Step 119: putting text together

**Goal:** a way to write "Error 2 of 3: unknown name" without a page of
`copy` and `format_int`. std.hob's `Builder` writes pieces one after the
other into room you give it:

```
room: [40]u8;
b: Builder = builder(room[..]);
b.add("Ln ");
b.add_int(line + 1);
b.add(", Col ");
b.add_int(column + 1);
draw(b.text());                         // "Ln 3, Col 11"
```

## Before

Hob has no `+` for texts. Here's the Editor's status bar, before:

```
    place: [40]u8;
    copy(place[..], "Ln ");
    n: i64 = 3 + format_int(place[3..], line + 1);
    copy(place[n..], ", Col ");
    n += 6;
    n += format_int(place[n..], column + 1);
```

Every piece needs its position, its length counted by hand (`3`, `6`:
change the text, forget the number, and the bar shows garbage), and
nothing checks that it fits: one `copy` too many writes past `place`,
over whatever is next on the stack. Every program had its own way out:
the Editor's `say(a, b, c, d)`, four pieces at most; the Page Viewer's
`put(to, at, text) -> at`; get's and serve's `add`, the same thing
again; desk's `put` and `put_number`, for its settings; and the chat
server of step 89 had already written a small `Text` structure: this
step's idea, for itself only.

## Why not `+`?

`"Ln " + n` would be a new text. Where does it live? In Python or Java,
in the heap, freed later by a garbage collector. Hob has `alloc`, which
never gives memory back (it's `sbrk`): a status bar redrawn 60
times a second would eat the memory, a little each time. C has no `+`
for the same reason, and its answer is `snprintf(buf, size, "Ln %d",
n)`: the caller chooses the memory. Go's `strings.Builder` and Rust's
`String` grow in the heap, with a garbage collector or a precise free.

So a Builder doesn't own memory: you give it room, an array on the stack
most of the time, gone when the function returns, like any local.

```
struct Builder {
    room: []u8,                         // where the text goes
    len: i64,                           // how much of it there is
    cut: bool,                          // something didn't fit
}

fn builder(room: []u8) -> Builder {
    return Builder { room: room, len: 0, cut: false };
}
```

## What doesn't fit

```
fn Builder.add(b: *Builder, text: []const u8) {
    n: i64 = text.len;
    if n > b.room.len - b.len {
        n = b.room.len - b.len;
        b.cut = true;
    }
    for i: i64 in 0..n {
        b.room[b.len + i] = text[i];
    }
    b.len += n;
}
```

A text too long for its room is cut, and `b.cut` says so. Never past the
room: that's the whole point. For a status bar or a window's title, a cut
text is fine (the bar is only so wide anyway). For an HTTP request, a cut
one is wrong, and `cut` is what to check. C's `snprintf` does the same:
it writes what fits and returns the length the whole text would have had;
`strcat` didn't check anything, and is the source of decades of buffer
overflows.

## The methods

| | |
|---|---|
| `b.add(text)` | text, at the end |
| `b.add_char(c)` | one character |
| `b.add_int(n)` | n in decimal: `-42` |
| `b.add_padded(n, width)` | n after spaces, `width` characters in all: numbers lined up in a column |
| `b.text()` | what's been put together: a slice of the room |
| `b.clear()` | empty again, the same room |

They're methods (step 64): `b.add(...)` is `Builder.add(&b, ...)`, the
address taken for you. `text()` is a slice *of the room*: it's valid as
long as the room is, and changes if the Builder adds more.

## Used

- **the Editor**: the status bar's message is a Builder, `said`, over its
  128 bytes; `say(a, b, c, d)` stays for messages without numbers, and
  the others are built: "Copied 12 bytes", "Error 2 of 3: ...". The
  window's title (`*notes.txt - Editor`) and "Ln 3, Col 11" too.
- **the Page Viewer**: its status bar, its HTTP request, the address a
  link goes to (from the page's own, cut if it's too long), its title.
- **desk**: `/desk.txt`, written with one Builder over `saved`;
  `put_number` is gone.
- **chat**: its `Text` is gone, replaced by std.hob's.
- **get** and **serve**: their requests and answers' headers.

The global `said` can't be set where it's declared: a global's value is
in the program's data, known when it's compiled, and
`builder(message[..])` is a call, made when it runs. `main` sets it,
first thing.

## What it costs

A program that doesn't use a Builder doesn't carry one: step 83 leaves
out what nothing reaches. Almost: that step marks methods by their name
alone, `.text` keeps every method called `text`, whatever its type. hobc
says `tok.text` everywhere (a field, but the scan can't tell), and `.add`
and `.clear` too: it grew by 725 bytes, Builder's methods, never called.
A function too many costs bytes; one too few would be a program that
jumps nowhere.

## A name in the way, again

The Page Viewer had a local `said` already, the status code of the HTTP
answer. Now that `said` is a global, it's `answer`: a name can't hide
another (step 118 had the same with hobc's `max`).

## Tests

- `programs/builder`: an empty text; "Ln 3, Col 11"; negative numbers,
  0, and the smallest `i64`; `add_padded`, with a number wider than its
  width; a text too long for its room (cut, and cut again for a
  character or a number once full); `clear`.
- The screen's tests check the Editor's status bar and errors, the Page
  Viewer's status bar, desk's settings, as before; `net.py` checks get,
  serve and chat.

## Exercises

- `b.add_hex(n)`, for addresses: `0x80200000`.
- `b.add_float(x, decimals)`, with math.hob's way of printing floats.
- hobc puts the tests' runner together with `put_text` (decl.hob).
  Rewrite it with a Builder. (hobc imports std.hob: since step 118's
  seed, it can.)
- A `Builder` over `alloc`'s memory that grows: when it's full, alloc
  twice the room and copy. What happens to a `text()` taken before?
