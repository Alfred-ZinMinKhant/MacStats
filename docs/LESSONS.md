# Lessons

What this project taught me, in the order it taught it.

## Plausible numbers are not correct numbers

My first CPU temperature was an average of every sensor whose name started with `Tp` or `Te`. It read
64 degrees. The monitor I was replacing read 43. Nothing in my own output looked wrong: no negative
values, no absurd spikes, a sensible range. The only thing that exposed it was running both apps at the
same time and looking at the two readouts. For any tool that reports measurements, the test that matters
is agreement with an independent reference, and that has to be done by hand because the reference is
outside the code.

## Undocumented interfaces move the risk into your own table

The SMC has no schema. Every four character key is a guess until it is checked against something. Once
the guess is made, it is the part of the app most likely to be wrong on someone else's Mac, and it is data,
not logic. I ended up treating the sensor key list as the product's riskiest asset: it is isolated in one
place, documented, and the bug template asks users for the raw dump so the table can be extended from real
machines instead of from my one laptop.

## Define the metric before you display it

"Memory used" has at least three defensible definitions. I settled on app plus wired plus compressed
because it matches what Activity Monitor shows, and then hit a second problem: per-process footprint
includes compressed pages, so the group totals can exceed installed RAM. The fix was not a different
formula, it was a label that says "includes compressed". Naming what a number means is part of
computing it.

## A reviewer finds things the author does not

Writing the architecture notes meant re-reading every function as if someone else wrote it. That turned up
a real defect in a feature I considered finished: the Stop button acted on a port list that could be ten
seconds old, and pids are reused, so it could signal the wrong process. It was a small fix, but it was
only found because I was asked to explain the design, not because a test failed. I now treat writing the
design down as a review step, not a documentation step.

## Platform registration state outlives your files

Launch at login broke after I moved the app from the build folder to `/Applications`. macOS kept a record
keyed on the old path and the same bundle identifier, and refused the new registration with a generic
"Operation not permitted". Deleting the old app did not clear it. Changing the bundle identifier did. The
general lesson: when an OS service remembers an identity, moving or reinstalling is not a no-op, and a
generic error code is a sign to look at state, not at your code.

## Rendering a UI headlessly is worth the hour

`ImageRenderer` cannot draw AppKit-backed controls, so my first snapshots were mostly empty boxes. Adding a
snapshot mode that swaps those controls for plain stand-ins let me check layout without screen control
permissions, and it showed that two tabs were taller than their container. That check cost less than
one round trip of "can you send a screenshot".

## Say what you could not test

Three things in this project are unverified, and the README says so: fan reading (the Mac I built on has no
fan), the critical-pressure and throttling notifications (I did not want to push my own 8 GB machine
into critical memory pressure on purpose), and every chip other than the M2. Writing that list down is
more useful to a reader than a clean-looking feature table.

## Small tools are still systems

At 1,300 lines this is a small program, and it still had a concurrency boundary (main actor store, two
background queues), a state machine (alerts that fire once per episode), a data-integrity question (which
sensors mean what), a security question (a button that sends signals), and a packaging problem (login
item identity). The ratio of design decisions to lines of code was higher than in most larger projects I
have worked on, which is why the decision records are the longest part of this repository.
