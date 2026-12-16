# Roadmap

Ordered by what I think matters most, not by what is most fun. Nothing here is promised.

## Now: correctness and cost

1. **Measure the app's own overhead.** I have not profiled it. It appeared in its own top-CPU list at a few
   percent of one core during development, which is too much. Use Instruments and `powermetrics` to get a
   real number before changing anything.
2. **Stop doing popover-only work while the popover is closed.** The menu bar title needs CPU, memory and
   one temperature. The process scan and the full sensor read can wait until the popover opens, or run at a
   much slower interval.
3. **Guard against overlapping samples.** The sensor queue is serial, but if a sample ever took longer than
   the two second tick, blocks would queue up. Skip a tick instead.
4. **Unit tests for the pure parts.** The `lsof` field parser, the process name grouping, the memory
   formula, the SMC type decoder. They are small functions with clear inputs and outputs.
5. **Compare process start time, not just name, before stopping a process.** The current name check is
   good, not perfect.

## Next: more hardware, fewer shortcuts

6. **Sensor tables for M1, M3, M4 and Intel.** This depends on people sending their "All sensors" dumps
   and what Activity Monitor or another tool shows next to them. I will not guess keys for machines I
   cannot test.
7. **Validate fan reading on a Mac that has fans.**
8. **Replace `lsof` with native socket enumeration** using `proc_pidfdinfo`, which removes the subprocess.
9. **Notarize and publish a signed build**, and add a Homebrew cask, once there is evidence people use it.
10. **Screenshots in the README.**

## Later: features I would only add if people ask

- Choose which values appear in the menu bar, and a shorter title for notched displays.
- Per-process network use.
- Longer history for memory and temperature, not just the 2 minute CPU graph.
- Adjustable alert thresholds.

## Deliberately not planned

- **Mac App Store release.** The sandbox blocks the SMC.
- **Clock frequency.** It needs root or private APIs on Apple Silicon, and I would rather show less than
  show something I cannot defend.
- **Cloud sync, accounts, telemetry.** The app makes no network connections and I want to keep it that way.
