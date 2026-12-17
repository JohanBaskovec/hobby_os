# Step 204: Changed lines in the Editor's margin

Editing a file, it's easy to lose track of what you've changed since
you opened it. The title's `*` (step 97) says *that* it changed, not
where. Now the Editor marks the lines themselves, in the margin left of
the text:

- a **green** bar: a line added;
- a **blue** bar: a line changed (new, in place of others);
- a **red** wedge between two lines: lines removed there.

Save, and the marks go: the file is the text again. Undo back to what
was saved, and they go too, because they don't come from a list of
what was typed but from comparing.

## The text as saved

To compare, the Editor keeps the text as it was opened or saved, a
copy on the heap:

```
fn keep_saved() {
    marks.free();                       // (Made again for the new text: a
    free(saved_text);                   // big one's room, given back.)
    none: []u8;
    saved_text = none;
    marking = doc.length <= MARKS_MOST;
    if marking {
        saved_text = try_alloc(doc.length);
        marking = saved_text.len == doc.length;     // (No room: no marks.)
        copy(saved_text, doc.content()[0..saved_text.len]);
    }
}
```

It's called after a file is opened, after it's saved, and for File,
New (an empty text: every line typed is an added line). That's twice
the memory for a file: text.hob's bytes and this copy. So not for a
file over `MARKS_MOST`, 64 KiB: no copy, no marks. The tests found why
it matters. They open a 180 KiB file, then a small one in its place, and
check that the heap shrinks (step 135). With a copy, it didn't: the
copy took the room the Open dialog's lists used to reuse, so those went
at the end of the heap, after the big text, and stayed there: nothing
past them could go back to the kernel. Where a heap's blocks land
matters as much as how many there are.

## Comparing, each time it draws

Each time the Editor draws its window, `find_marks` splits both texts
into lines and compares them with compare.hob (step 201), then walks
the steps. A run of steps that aren't KEPT is one change:

```
        while end < all.len && all[end].kind != KEPT {
            removed = removed || all[end].kind == REMOVED;
            added = added || all[end].kind == ADDED;
            end += 1;
        }
```

Its added lines are marked `CHANGED_LINE` if lines were removed in the
same change (a line edited is one removed and one added), `ADDED_LINE`
if not. A change with only removed lines marks the line after them,
`REMOVED_ABOVE`, where the wedge goes. The marks are a `List[u8]`, one
for each line of the text, kept from one draw to the next so its room
is reused.

Comparing at every key sounds slow: it's every line of both texts. But
compare.hob first walks over the lines the same at the start and the
end, and an edit changes a line or two. Its table is then a few cells,
and what's left is going over the lines once, a little more work than
drawing them. `split_lines` copies nothing: its lines are slices of the
texts.

## Drawing them

The text is drawn 4 pixels right of its box's edge. The marks go in
those 4 pixels, before the line's text:

```
fn draw_marks(line: i64, x: i64, y: i64) {
    ...
    if mark & ADDED_LINE != 0 {
        gfx_rect(x, y, MARK_W, line_h, MARK_ADDED);
    } else if mark & CHANGED_LINE != 0 {
        gfx_rect(x, y, MARK_W, line_h, MARK_CHANGED);
    }
    if mark & REMOVED_ABOVE != 0 {      // A wedge, on the line between.
        gfx_rect(x, y - 1, MARK_W + 3, 3, MARK_REMOVED);
        gfx_rect(x, y - 2, MARK_W, 5, MARK_REMOVED);
    }
}
```

They're drawn after a line's backgrounds (a breakpoint's, the selection)
so those don't cover them.

## Trying it

Open a file in the Editor, change a line, add one, delete one: blue,
green, red. Ctrl-Z back to the text as it was, and the marks are gone.
The title's `*` stays: Undo doesn't know it's back where it started (it
only takes changes back), but comparing does.

## What's next

Step 205 begins users and permissions: who's logged in, and whose files
are whose.
