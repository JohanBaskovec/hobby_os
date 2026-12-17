# Step 203: Find and Replace in the Editor

The Editor could find a text since step 113 (Ctrl-F, then F3 for the
next one). Now it can change it too: Edit, Replace... (Ctrl-H) opens a
dialog with two fields.

```
 Replace ─────────────────────────────
  Find:
  [ colour                          ]
  Replace with:
  [ color|                          ]
              [Replace] [  All  ] [Close]
```

Tab goes from one field to the other. Then:

- **Replace** (or Enter): if what's selected is what's looked for, it's
  replaced, and the next one is found and selected. Pressing it again
  replaces that one, and so on: each one, seen before it changes. A
  selection that isn't it is only found, not changed: the first press
  finds the first one.
- **All**: every one, from the start of the text, at once. The status
  bar says how many: `Replaced 12 times`.
- **Close** (or Esc). What was typed is kept for the next time, and F3
  goes on finding it.

## One dialog, two uses

The Find dialog (step 113) was a window of its own with one field. It
now knows what it's for, `FOR_FIND` or `FOR_REPLACE`, and draws one
field or two, and two buttons or three:

```
fn dialog_layout(iw: i64, ih: i64) {
    if dialog_for == FOR_REPLACE {
        dialog_buttons[0] = Button { ..., label: "Replace", ... };
        dialog_buttons[1] = Button { ..., label: "All", ... };
        dialog_buttons[2] = Button { ..., label: "Close", ... };
        buttons_used = 3;
        return;
    }
    ...
```

The buttons are a slice of the array, `dialog_buttons[0..buttons_used]`,
for drawing them and for widgets.hob's `button_event`, which says which
was clicked. Typing goes into the field that has the *focus*, the one
with the cursor; Tab moves it. The Replace dialog is taller than Find's,
so if one is open when the other is asked for, it closes and the other
opens: desk gives a window its size when it's made.

## Replacing one

```
fn replace_next() {
    take_fields();
    ...
    from: i64, to: i64 = selected();
    if to - from == wanted_len && equal(doc.content()[from..to], wanted[0..wanted_len]) {
        doc.new_group();
        anchor = -1;
        doc.remove(from, to);
        if !doc.insert_text(with_text[0..with_len]) { ... }
    }
    find_next();
}
```

`remove` and `insert_text` are what Cut and Paste use, and both note
what they do for Undo (step 113). In a group of their own, one Ctrl-Z
undoes one replacement. `find_next` looks from the cursor, which is now
after the text just put in, so replacing "a" with "aa" doesn't find the
"a" it just made.

## Replacing all

All could do the same in a loop, but that's two changes in Undo's log
for each one, and the log keeps 256 changes: more than 128
replacements, and the first ones would fall out of it. Undo would then
put back only some of them.

So it's one change. text.hob's new `replace_all` finds them all first,
from the first one's start to the last one's end, and builds what that
part of the text becomes:

```
    b: Builder = builder(changed);
    i = first;
    while i < last_end {
        if i + what.len <= last_end && equal(t.bytes[i..i + what.len], what) {
            b.add(with);
            i += what.len;
        } else {
            b.add_char(t.bytes[i]);
            i += 1;
        }
    }
    t.remove(first, last_end);
    _ = t.insert_text(b.text());
```

That's one removal and one insertion, and one Ctrl-Z puts all of it
back. Only if that part of the text is bigger than the log's room for
bytes (16 KiB) can it not be undone, as for a paste that big.

Each match is looked for after the end of the one before, in the text
as it was: "aa" in "aaa" is found once, and replacing "a" with "ab"
doesn't go on finding the "a"s it puts in. Before anything changes, it
makes sure the text has room for what it grows by; with no memory,
nothing changes.

Its tests run with text.hob's others (`hobc -t text.hob`):

```
test "replace_all: each one, then undone in one go" {
    t: Text;
    _ = t.set("a cat, a hat, a mat");
    t.new_group();
    expect(t.replace_all("at", "og") == 3);
    expect(equal(t.content(), "a cog, a hog, a mog"));
    expect(t.undo() && equal(t.content(), "a cat, a hat, a mat"));
}
```

## Trying it

Open a file in the Editor, Ctrl-H, type what to find, Tab, what to put
there, then All. Ctrl-Z, and it's all as it was.

## What's next

Step 204: the Editor marks, in its margin, the lines changed since the
file was saved, with step 201's compare.hob.
