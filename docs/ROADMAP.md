# Roadmap

Ordered by what I think matters most, not by what is most fun. Nothing here is promised.

## Done in 0.1.1

- **Measured the app's own overhead** and cut it from about 3.3% to about 1.5% of one core at idle (see
  `docs/TRADEOFFS.md`, decision 4): sampling by visibility, throttled disk and ports, fewer SMC reads, and a
  menu bar title that redraws only on change.
- **Skip a tick instead of queueing** when the previous background sample has not finished.
- **Unit tests** for the `lsof` parser, process grouping, memory formula, CPU maths, sensor summary and
  alert logic, run in CI.
- **Stop button checks the process name** before signalling.

## Now: correctness and cost

1. **Get below 1%.** What is left is mostly the menu bar title changing and the work of the tick itself.
   Options: a slower tick while the popover is closed, or showing CPU in coarser steps.
2. **Compare process start time, not just name, before stopping a process.** The name check is good, not
   perfect.
3. **Alert permission in the UI.** If macOS has notifications denied, say so in the popover instead of
   failing silently.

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
