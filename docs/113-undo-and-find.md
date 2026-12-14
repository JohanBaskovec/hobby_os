# Step 113: Undo and Find in the Editor

**Goal:** the Editor (steps 97 and 102) gets two things every editor
needs. **Undo** (Ctrl-Z, or Edit, Undo) takes back what was typed,
deleted, cut or pasted, a word or a run at a time, as far back as 256
changes. **Find** (Ctrl-F, or Edit, Find...) asks for a text and selects
it; **Find Next** (F3) selects the next one.

The Edit menu is now:

| item | key |
|---|---|
| Undo | Ctrl-Z |
| Cut, Copy, Paste | Ctrl-X, Ctrl-C, Ctrl-V |
| Select All | Ctrl-A |
| Find... | Ctrl-F |
| Find Next | F3 |

(with a separator line after Undo, Paste and Select All).

Both live in `disk/text.hob`, the text the Editor edits, and are tested
there with test blocks; `user/editor.hob` only adds the keys and the
menu.

## Undo: a log of changes

There are two ways to undo. One keeps copies of the whole text, before
each change: simple, but the text can be 64 KiB, and 256 copies would be
16 MiB. The other keeps **what changed**: "put `two` in at 4", "took `cd`
away at 2". To undo one, do its opposite: take `two` out at 4, put `cd`
back at 2. That's what text.hob does.

```
struct Change {
    at: i64,            // where in the text
    start: i64,         // its bytes, in undo_bytes
    len: i64,
    inserted: bool,     // put in; or taken away
    group: i64,         // one Undo, one group
}
```

`Text` has a log of them, `changes` (256 at most, oldest first), and one
buffer for all their bytes, `undo_bytes` (16 KiB), in the same order. A
change's bytes are `undo_bytes[start..start + len]`.

Every change goes through two places: `insert` (one byte typed), and
`remove` and `erase` and `backspace` (bytes taken away). Each now calls
`note` first, then does the work with two new raw operations, `put` and
`take`, which only move bytes: no note, no cursor. `undo` uses the same
two, so undoing is never noted itself.

### Groups

Undoing one letter at a time would be tedious. Changes come in **groups**:
`new_group` starts one, and `undo` takes back the whole last group, the
last change first:

```
fn Text.undo(t: *Text) -> bool {
    if t.count == 0 {
        return false;
    }
    group: i64 = t.changes[t.count - 1].group;
    while t.count > 0 && t.changes[t.count - 1].group == group {
        c: Change = t.changes[t.count - 1];
        if c.inserted {
            t.take(c.at, c.at + c.len);       // out again
            t.cursor = c.at;
        } else {
            t.put(c.at, t.undo_bytes[c.start..c.start + c.len]);   // back
            t.cursor = c.at + c.len;
        }
        t.used = c.start;
        t.count -= 1;
    }
    ...
}
```

Who decides the groups? The Editor, which knows the keys. It starts a
new group:

- when the kind of key changes: typing, Backspace, Delete, anything else;
- at the start of a word: a letter typed after a space;
- for each menu item and Ctrl key: a cut, a paste.

So "one two three" is three groups ("one ", "two ", "three"), and three
Undos. Typing over a selection is one group: the selection taken away and
the letters typed in come back together.

### Runs, merged

A word is several keys, so several changes. `note` merges them into one,
when they're in the same group and follow on:

| | the last change | this one | merged |
|---|---|---|---|
| typing on | put in `on` at 0 | put in `e` at 2 | put in `one` at 0 |
| Delete again | took `c` at 2 | took `d` at 2 | took `cd` at 2 |
| Backspace again | took `d` at 3 | took `c` at 2 | took `cd` at 2 |

Backspace goes backwards: each new byte goes **in front** of the change's
bytes, and its place moves back by one. 256 changes are then 256 words or
runs, not 256 letters.

### When it's full

When the log has 256 changes, or `undo_bytes` has no room, the oldest go
(`drop_oldest`): they can't be undone any more, as in every editor with a
limit. A change bigger than all of `undo_bytes` (a 20 KiB paste) can't be
kept at all; then nothing before it can be undone either (it would be
undone in the wrong text), so the log is emptied (`forget`). A new text,
File New or Open, forgets too.

## Find

```
fn Text.find(t: *Text, what: []const u8, from: i64) -> i64 {
    ...
    places: i64 = t.length - what.len + 1;     // where it could start
    for k: i64 in 0..places {
        i: i64 = (from + k) % places;          // from on, round to 0
        if equal(t.bytes[i..i + what.len], what) {
            return i;
        }
    }
    return -1;
}
```

It looks from the cursor on, and goes round to the start: the search
covers everything, from where you are. (It compares at each place: fine
for 64 KiB. Large editors use smarter searches, such as Boyer-Moore,
which skips ahead when a byte can't be in a match.)

The Editor's `find_next` selects what it found: the selection's anchor at
its start, the cursor at its end, scrolled into sight. Since the cursor is
after the match, F3 looks from there and finds the next one. Nothing
found: the status bar says `Not found: ...`.

Ctrl-F opens the same dialog as Save As and Open, with "Find:" and a
title of its own. It starts with what's selected, if it's short and on
one line (select a word, Ctrl-F, Enter: its next place), or else what
was looked for last.

## Keys

`disk/gfx.hob` gets two key codes: `KEY_F` (33) and `KEY_F3` (61), as
QEMU's keyboard sends them.

## Tests

- `disk/text.hob`'s test blocks (run by `tests/run.py`):
  - typing "one ", a new group, "two": two changes, two Undos, then none;
  - two Backspaces, a group, two Deletes: one change each, undone back
    to the start, the cursor where it was;
  - a part removed, a paste: undone; a new text: nothing to undo;
  - 266 groups: the log keeps 256, and the first 10 can't be undone;
  - find: from 0, from after the first, round to the start, not there,
    longer than the text.
- `tests/screen.py`, `test_editor`: "one two three", Ctrl-Z: "one two",
  Ctrl-Z: "one", Ctrl-Z, Edit, Undo: "Nothing to undo". In
  `numbers.txt`: Ctrl-F (the dialog), "line 5", Enter: Ln 50 (it looks
  from the cursor, on line 22); F3: Ln 51; "five" typed over it, Ctrl-Z:
  "line 51" again. `test_clipboard`: Edit, Cut moved down the menu.

## Exercises

- **Redo**: Ctrl-Y. Keep the undone changes in a second log; a new
  change empties it.
- **Saved, again**: after Undo back to where it was saved, the title's
  `*` could go. Note the log's length at each save.
- **Replace**: Edit, Replace...: two fields, and Replace All as one
  group, so one Undo takes all of it back.
- **Case**: a Find that doesn't care about capitals.
