# Step 118: min, max, clamp and abs, once

**Goal:** `min`, `max`, `clamp` and `abs` in std.hob, generic, for every
program. Eleven programs had their own copies: the same seven lines
again and again, at the end of desk, the Editor, Files, the Terminal...
They're gone.

```
import "std";

    w = min(w, screen_width);           // i64
    c = max(c, 'a');                    // u8
    alpha = clamp(alpha, 0.0, 1.0);     // f64
    speed = min(abs(dx) + 1, MAX_SPEED);
```

## Why every program had its own

Before step 78, a function was for one type. `min` of two `i64`s isn't
`min` of two `u8`s (`bltu`, not `blt`) or of two `f64`s (`flt.d`), so
std.hob couldn't pick one for everybody. And before step 76, a name was
global to the whole program: a `min` in std.hob would have taken the
name from every program that wanted its own. So each program wrote the
`i64` one it needed, and the libraries hid theirs behind a prefix:
gfx.hob's `gfx_min`, text.hob's `_clamp`, math.hob's `abs`, for `f64`s.

Both reasons are gone. Step 78 made a function for any type, one copy per
type used; step 76 made a program's own names come first. So std.hob
says it once:

```
// min: the smaller of a and b.
fn min[T](a: T, b: T) -> T {
    if b < a {
        return b;
    }
    return a;
}
```

`min(3, 7)` is `min[i64]`; `min(c, 'a')`, with `c` a `u8`, is `min[u8]`:
a number says least what `T` is (step 78). A program that uses none of
them has none of them: a generic makes code only when it's used.

## clamp: who wins

```
fn clamp[T](n: T, low: T, high: T) -> T {
    if n > high {
        n = high;
    }
    if n < low {
        n = low;
    }
    return n;
}
```

When `low > high`, one has to win, and it isn't a detail. The Page
Viewer scrolls with `clamp(scroll, 0, height - page)`: when the page is
shorter than the window, `height - page` is negative, and the scroll must
be 0, not -120. Every copy in the programs gave `low`, so std.hob's does
too. A test says it: `clamp(5, 0, -3)` is 0.

## abs: a zero of any type

```
fn abs[T](n: T) -> T {
    if n < n - n {                      // (n - n: a zero of type T)
        return -n;
    }
    return n;
}
```

Why not `n < 0`? In `abs[f64]`, `0` is a number without a point, compared
with an `f64`, and Hob doesn't convert silently:

```
error: mismatched types: f64 and a number: write the number with a point (2.0), or convert it (n as f64)
    (in abs[f64], used at ...)
```

and `0.0` would be wrong for `abs[i64]`. `n - n` is a zero of whatever
`T` is. (For a NaN, `n - n` is NaN, `n < NaN` is false, and abs gives the
NaN back: right.) So math.hob's `abs`, for `f64`s only, went: a program
that imported both math.hob and std.hob would have had two `abs`, and
hobc would have asked which one (step 76's `ambiguous_name`).
order.hob's own `min` went for the same reason.

## The seed

hobc imports std.hob too. Built by the seed compiler (step 19)... which
is from step 78's first part: before generics. It stopped at once:

```
std.hob:174:7: error: expected ( after the function's name
fn min[T](a: T, b: T) -> T {
      ^
```

That's what `make seed` is for: the compiler's own source can use
something new only once the seed understands it. So this step is two
commits. The first only replaces `seed/hobc` with the compiler of step
117, built from step 117's sources by the old seed. `tools/seedcheck.py`
checks exactly that for every commit that changes a seed: the new one
must be what its sources build. The second commit is std.hob's generics.

## A name in the way

One more place broke. Hob doesn't let a name hide another: a
local variable can't be called like a global. hobc had one, in
`stmt.hob`:

```
                    max: i64 = frame_max;
```

harmless until std.hob had a `max`. It's `most` now. The other programs
had none: a `min:` or `max:` is a field of a structure in a test, and a
field doesn't hide anything.

## What's left

The kernel (src/*.hob) has no std.hob: it keeps `file_min`, `scr_min`,
`scr_clamp`, `cl_min`. gfx.hob imports nothing, so it keeps `gfx_min` and
`gfx_max`; desk and the Terminal, which used them, use std.hob's now.

## Tests

- `programs/min_max`: min and max of `i64`s, negative too; clamp above,
  below, between, and with `low > high`; abs; `u8`s (200 stays 200, not
  -56); `f64`s, abs among them.
- `errors/min_two_types`: `min(n, x)` with an `i64` and an `f64`: `T` is
  one type.
- Every program that lost its copies is built again, and the screen's
  tests run them as before.

## Exercises

- `max` of three: `max(a, max(b, c))`. Write `max3[T]`, or a `biggest[T]`
  of a slice (tests/programs/generics.hob has one).
- `sign[T](n)`: -1, 0 or 1, of the type of `n`. What is the zero, and
  the one?
- gfx.hob could import std.hob and drop `gfx_min`. What would every
  program that imports gfx.hob, and not std.hob, need?
