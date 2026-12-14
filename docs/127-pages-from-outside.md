# Step 127: Pages from outside

**Goal:** `get` and the Page Viewer fetch pages from web servers as they
are on the Internet, not only from our own `serve`.

Since step 42, `get` sent a request, then printed everything that came
until the server closed the connection. That's HTTP/1.0, as `serve`
speaks it. A web server outside answers differently:

```
HTTP/1.1 301 Moved Permanently
Location: http://www.example.com/
...
```

and our old `get` printed that, and stopped. Or it answered in pieces
("chunked"), which `get` printed as they came, sizes and all. This step puts HTTP in a
library, `disk/http.hob`, that `get` and `view` share, and teaches it what
servers do today.

```
h: Http;
why: []const u8 = http_get(&h, "example.com");
if why.len > 0 { ...it failed: why says why... }
defer http_close(&h);
while true {
    got: i64 = http_read(&h, buf[..]);  // 0 at the page's end
    ...
}
```

## The request: HTTP/1.1

```
GET /new.txt HTTP/1.1
Host: www.outside.test:8080
User-Agent: hobby_os
Connection: close

```

Some servers won't answer 1.0 any more. In 1.1, `Host` is required: one
server holds many sites, and this says which. Its port goes with it when
it isn't 80.

1.1 also keeps a connection open after the page, for the next request.
We don't need that, and `Connection: close` says so. But servers don't
always listen, so we can't count on the connection closing to know where
the page ends.

## Where the page ends

The answer's headers say it, one of two ways.

**Content-Length: 1256**: the page has 1256 bytes. `http_read` counts
them down, and stops at 0, whether the connection is still open or not.
If the connection closes first, the page was cut short, and `h.cut` says
so (`get: ...: the page was cut short`).

**Transfer-Encoding: chunked**: the server doesn't know the size in
advance (it makes the page as it sends it). So it sends the page in
chunks, each with its size first, in hexadecimal, on its own line, and a
chunk of size 0 at the end:

```
1a
<!doctype html><p>Hello, w
5
orld
0

```

`http_read` keeps what's left of the current chunk in `h.chunk`. When
it's 0, `http_chunk_size` reads the next size line: hex digits, and then
anything up to the line's end (a chunk can have "extensions", `5;a=b`,
which nobody uses, and we skip). The caller only sees the page's bytes.

With neither header, the page ends when the connection closes, as in 1.0.
And some answers have no page at all: 204, 304, and `Content-Length: 0`.

Headers' names are in any case: `Content-Length` and `content-length` are
the same header. `http_header(h, "content-length")` compares letters
without their case (`http_same`).

## Sent elsewhere

```
HTTP/1.1 301 Moved Permanently
Location: /new.txt
```

301, 302, 303, 307, 308: the page is elsewhere, and `Location` says where.
`http_get` goes there, up to 5 times; a server that keeps sending us
around (a loop, often) gets "sent elsewhere again and again".

`Location` may be a whole address, or one relative to the page's, as a
link on a page is. So the same function joins both: `url_join`.

## Addresses relative to others

The page at `http://site/a/b/page.html` has links. Where do they go?

| link | goes to |
|---|---|
| `http://other/x` | as it is |
| `//other/x` | `http://other/x` (the page's scheme) |
| `/x` | `http://site/x` (from the server's root) |
| `x` | `http://site/a/b/x` (in the page's folder) |
| `../x` | `http://site/a/x` (the folder above) |
| `?q=1` | `http://site/a/b/page.html?q=1` |
| `#part` | the page itself |

`url_add_path` folds `.` and `..`: `/a/b/../c/./d` is `/a/c/d`, and
nothing goes above the root (`/../x` is `/x`). The `#part` is dropped: it
names a place in the page, for the browser; the server never sees it.

The Page Viewer had its own, simpler joining since step 117. It now uses
`url_join`, for links and for files from the disk too: `../hello.txt`,
from `/accents.html`, is `/hello.txt`.

## https

Most of the web is `https://` now: HTTP inside TLS, which encrypts it and
proves the server is who it says. TLS needs big-number arithmetic,
hashes, ciphers, certificates and the authorities that sign them: a
project of its own. `http.hob` says what it can't do:

```
hobby> get www.outside.test:8080/secure
get: www.outside.test: https: hobby_os can't (it would need TLS)
```

(Here the server sent us, with a 301, to its https:// address, as many
sites do with every plain-HTTP request.) So
hobby_os reaches the plain-HTTP corners of the web, and servers on its
own network.

## Names, without DNS: /hosts

A test needs a name, `www.outside.test`, that QEMU's DNS server doesn't
know. On Unix, `/etc/hosts` gives names to addresses before DNS is
asked; hobby_os now has `/hosts`:

```
# address  names
10.0.2.2   www.outside.test outside
```

`dns_resolve` reads it first (`dns_hosts`). `localhost` is always
127.0.0.1, without the file.

## Accents

Pages outside are in UTF-8, and they're full of entities, `&eacute;`,
`&mdash;`, `&#8217;`. The Page Viewer's fonts have ASCII only (95
characters). Until now, `é` in a page came out as two strange bytes.

`character()` reads one character at a time, from a page's text: an
entity (`&amp;`, `&#233;`, `&#xe9;`, or one of the usual names), or a
UTF-8 sequence: a character is 1 to 4 bytes, the first says how many,
and gives the number's first bits; each byte after it, `10xxxxxx`, gives 6
more.

```
é    U+00E9    c3 a9       110 00011  10 101001
—    U+2014    e2 80 94    1110 0010  10 000000  10 010100
```

Then `nearest()` turns the number into what our font has: Latin-1's
letters without their accents (a table of 64, from À to ÿ), dashes to
`-`, curly quotes to straight ones, `«` to `<<`, `…` to `...`, `©` to
`(c)`; anything else, `?`.

```
<title>Caf&eacute; &mdash; menu</title>
<h1>Café — déjà vu</h1>
<p>&laquo;Un caf&#233;&raquo; &amp; 2 &lt; 3, &#x2026;
```

## In the Page Viewer

`view` uses `http.hob` too:

- after redirections, its address field shows where the page really is,
  and its links go from there;
- an error says from which server: "Can't get the page from
  www.outside.test: ...", and an answer that isn't 2xx shows its status:
  "www.outside.test says: 404 Not Found";
- a page longer than it keeps says so: "(its first ones: there's more)",
  and one cut short, "(cut short)".

## Tests

`tests/net.py`: `Outside`, a few lines of Python that answer as a server
outside does, on this computer (10.0.2.2 for hobby_os, or
`www.outside.test`, in the image's `/hosts`):

- `/new.txt`, with Content-Length, and the connection kept open 5 s:
  `get` is done in less than 4;
- the request, byte by byte: HTTP/1.1, `Host` with its port,
  `Connection: close`;
- `/old`: 301 to `/new.txt`; `/away`: 302, headers in lowercase, to
  another name, then a page in 3 chunks (one with an extension);
- `/secure`: sent to https://: "hobby_os can't";
- `/loop`: sent to itself: 6 requests, then "sent elsewhere again and
  again";
- `/short`: Content-Length 100 and 10 bytes: "cut short";
- a 404, with its page, and its status.

Step 42's test of `get` against a server played a segment at a time now
expects the HTTP/1.1 request. `tests/screen.py`: the Page Viewer shows
`/accents.html`, its title and heading without accents, its paragraph's
entities, and follows its link, `../hello.txt`.

## Exercises

- Send `Accept-Encoding: gzip`? Not before writing `inflate`. (It's a
  good exercise on its own: Huffman codes and a sliding window.)
- Keep the connection open (drop `Connection: close`), and fetch a page's
  next link on it.
- `get -o file`: write the page into a file named after the address's
  last part.
- Make `nearest()` know Greek or Cyrillic letters, by sound: `π` as `p`.
