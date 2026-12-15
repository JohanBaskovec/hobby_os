# Step 151: Processes, further

**Goal:** three things a task manager is for, in Processes (step 148):

- **sorting:** a click on a column's title sorts the rows by it: the
  busiest first, the biggest, the nicest, or by name. Again on the same
  title: as the kernel lists them.
- **priorities:** a right-click menu sets the one chosen to Normal,
  Low or Lowest priority (nice 0, 4 or 9: step 149). A new column, NI,
  shows each one's.
- **a whole tree:** End Process Tree ends the one chosen and every
  process it started, and those they started, and so on down: a
  Terminal and the shell in it, and whatever that shell runs.

## Sorting

The table stays as the kernel gives it; what changes is the order the
rows are shown in, `order`: row `r` on the screen is `table[order[r]]`.
`sort` fills it after each measure, and after each click on a title:

```
fn before(a: i64, b: i64) -> bool {
    p: *Process = &table[a];
    q: *Process = &table[b];
    if sort_by == BY_NAME {
        return compare(process_name(p), process_name(q)) < 0;
    } else if sort_by == BY_CPU {
        return busy[a] > busy[b];
    }
    ...
}
```

Names, states and PIDs from the smallest; niceness, CPU and memory from
the biggest, since that's what one looks for. An insertion sort: it
keeps rows that are equal in the kernel's order, so they don't jump
about each second.

The row chosen is remembered by its PID, not its place: when the rows
move, the choice moves with them. The arrows move it in the order
shown.

The title sorted by is underlined.

## The right-click menu

Processes gives desk its menu once (`window_context_menu`, step 145):

```
End Process
End Process Tree
----------------
Normal Priority
Low Priority
Lowest Priority
```

On a right click, desk first says where (`EVENT_CONTEXT`): the row
there is chosen, so the menu is about it. Then the item comes as
`EVENT_MENU`, its index counting the line across.

## Priority, through desk

`nice` (step 149) works for the caller and its descendants only, as
`kill` does. Processes didn't start the programs it lists: desk did. So,
as for End Process (`REQUEST_END`, step 148), it asks desk, with a new
request:

```
fn window_set_nice(pid: i64, value: i64) {
    m: Message = window_message(REQUEST_NICE, 0);
    m.args[0] = pid;
    m.args[1] = value;
    send(&m);
}
```

and desk calls `nice(pid, value)`. A process that isn't desk's (the
kernel's shell, say) is refused by the kernel; the NI column, measured
again a second later, says what happened.

## A tree

The table says who started whom: each process's `parent`. The tree of
the one chosen is found as a set, grown until it stops growing: a
process whose parent is in it is in it.

```
mine[k] = k == i;                   // the chosen one
grew: bool = true;
while grew {
    grew = false;
    for k: i64 in 0..count {
        if !mine[k] && table[k].pid != 0 {
            for j: i64 in 0..count {
                if mine[j] && table[k].parent == table[j].pid {
                    mine[k] = true;
                    grew = true;
                }
            }
        }
    }
}
```

At most 32 processes: a few passes over 32 by 32 is nothing. Then desk
is asked to end each one, the chosen one last. The status says "Ending
terminal and 1 more...", then "Ended terminal and 1 more" once the
chosen one is gone.

(PID 0, the kernel's shell, is everyone's parent at the root, and is
never in a tree: it can't be ended.)

## The test

`tests/screen.py`'s `test_processes_further`: `desk hang`; on hang's
row, the menu's Lowest Priority: its NI is 9. A click on NI's title:
hang first; again: the kernel's shell first. Then a Terminal (with its
sh): End Process Tree on its row, and both rows are gone, "Ended
terminal and 1 more", hang still there.

## What's next

Step 152: a graph of each hart's load over the last minute, in
Processes.
