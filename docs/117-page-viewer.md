# Step 117: a page viewer

**Goal:** see a web page in a window. `view` (Start, Programs, Page
Viewer) fetches a page with HTTP, as `get` does (step 42), lays out its
HTML in its window, and follows its links. With step 116's loopback, the
page can come from `serve`, on this computer:

```
sh> serve &
```

then Page Viewer: `http://127.0.0.1/`, which is `disk/index.html`:

```
  ┌ hobby_os - Page Viewer ───────────────────────────┐
  │ [Back] http://127.0.0.1/                          │
  │┌─────────────────────────────────────────────────┐│
  ││ Hello from hobby_os!                            ││  ← h1
  ││                                                 ││
  ││ This page comes from a small operating system   ││  ← p, wrapped
  ││ for RISC-V, running in QEMU. It was read from   ││
  ││ ...                                             ││
  ││  ■ hello.txt                                    ││  ← li, a link
  ││  ■ serve.hob, the server itself                 ││
  │└─────────────────────────────────────────────────┘│
  │ Done: 886 bytes                                   │
  └───────────────────────────────────────────────────┘
```

- The address bar: type an address, Enter. `http://host:port/path`, or
  a file on the disk: `/index.html`.
- Back: the page before (16 are kept).
- A click on a link: its page. The wheel, the arrows, Page Up and Down:
  scroll.

`view` doesn't run scripts, nor read style sheets, nor show pictures: a
browser does far more. It does the three things at the heart of one:
fetch, lay out, follow.

## Fetch

`fetch` is `get`'s code: `dns_resolve` (a name, or an address as it is;
`localhost` is 127.0.0.1), `tcp_connect`, the request:

```
GET /hello.txt HTTP/1.0
Host: 127.0.0.1
User-Agent: hobby_os view
```

then `read` until the server closes the connection, into `page` (64
KiB at most). The headers end at the first empty line, `\r\n\r\n`; the
first line has the status: `HTTP/1.0 200 OK`. A header that says
`text/html` makes it HTML; anything else is shown as text, its lines as
they are. An address without `http://` is a file: `read_file`, HTML if
its name ends in `.html`.

The status is kept before the page is moved over the headers: the first
version read it after, and said `127.0.0.1 says: html>`, a piece of the
page where the status had been. A slice is a view of memory, not a copy.

## Parse

HTML is text with tags in it: `<h1>Hello</h1>`. `parse_html` walks it
once and makes a list of **tokens**:

| token | from |
|---|---|
| a word, with its style (plain, bold, heading), its link, a space before it or not | text |
| a new line | `<br>`, `<tr>`, `<hr>`; `\n` in `<pre>` |
| a gap (a new paragraph) | `<p>`, `<h1>`..., `<ul>`, `<div>`, `<pre>`... |
| a bullet | `<li>` |

Text between tags is cut into words at spaces, tabs and new lines: in
HTML, any number of them is one space (`text_of`). `<pre>` keeps its new
lines. Entities are turned into their characters: `&amp;` `&lt;` `&gt;`
`&quot;` `&#39;` `&nbsp;`.

A tag's name is lowercased (`<P>` is `<p>`), and a `/` first closes.
`<b>` and `<strong>` count up and down (they can be inside one another);
a heading's words are bold, dark red. `<a href="hello.txt">` notes the
link (its `href`, found by `attribute`), and the words until `</a>` are
in it. `<style>` and `<script>` are skipped to their end; `<title>`'s
text becomes the window's title.

A tag view doesn't know: nothing, its text shown. That's what browsers
do too, and why the web works at all: a page made for a newer browser
still shows in an older one.

## Lay out

`lay_out` places the tokens from the page's top, as wide as the window:

- a word goes after the last one, with a space if it had one before it;
  if it doesn't fit before the right margin, on the next line: word
  wrapping;
- a new line: the next line; a gap: half a line more, once (`</h1><p>`
  is one gap, not two); a bullet: a square, and its words indented.

The window's size changes: everything is laid out again, at the new
width. Each word's place is computed when it's drawn: for a page of a few
hundred words, that's quick. (A bigger page, or many fonts, and browsers
keep the result: a "layout tree", laid out again only when it changes.)

The same pass notes where each link's words are (`boxes`): a click in
one follows its link. `follow` makes the address from the page's:

| href | from `http://127.0.0.1/docs/a.html` |
|---|---|
| `http://10.0.2.2/` | as it is |
| `/hello.txt` | `http://127.0.0.1/hello.txt` |
| `b.html` | `http://127.0.0.1/docs/b.html` |

## Tests

`tests/screen.py`, `test_page_viewer`: `serve &` in a Terminal; Start,
Programs, Page Viewer:

- `http://127.0.0.1/`: the heading at the page's top, in its colour; the
  window's title from `<title>`; Done on the status bar; the paragraph
  after a gap; the links in blue.
- A click on the first link: `hello.txt`, as text, the title its
  address. Back: the page again.
- `http://127.0.0.1/nothing.html`: `127.0.0.1 says: 404`.
- `/index.html`: the same page, from the disk.

Then `serve` is stopped, from the serial port's shell.

## Exercises

- **Fetching in the background**: while a page comes, the window doesn't
  answer. Read it with poll, as talk does (step 116), and show it as it
  arrives.
- **Headings' sizes**: two fonts, every heading the same size. Make a
  bigger one (`tools/mkfont.py` makes the fonts) for `<h1>`.
- **Forms**: `<form action="/find"><input name="q"></form>`: a field in
  the page, and `GET /find?q=...` on Enter. serve would need to answer
  it.
- **Redirects**: `301 Moved`, and a `Location:` header: go there.
- **Links' places**: hovering a link could show its address on the
  status bar: desk sends the pointer's moves only while a button is held.
