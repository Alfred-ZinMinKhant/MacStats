# Trade-offs and decision records

Each record has the same shape: context, the options I looked at, what I chose, and what it cost.
Where a decision turned out wrong the first time, the record says so.

## 1. A native SwiftUI app, not a SwiftBar plugin or Electron

**Context.** I wanted a menu bar monitor with live graphs and a popover, and I wanted to understand the
platform APIs underneath it.

**Options.**
- A SwiftBar or xbar script. Twenty minutes of work, but output is text and a dropdown, and every refresh
  starts a process.
- Electron or Tauri. Easy UI, but a web runtime for a tool whose job is to measure resource use.
- A native SwiftUI `MenuBarExtra` app.

**Decision.** Native SwiftUI, Swift Package Manager, no Xcode project, no dependencies.

**Consequences.** Small binary (the zipped app is about 200 KB), direct access to Mach and IOKit, and a
popover that looks like part of the system. The cost is that it only runs on macOS 14 or later, and
`MenuBarExtra` limits how much control I have over the status item compared with raw AppKit.

## 2. SMC access in a small C target

**Context.** Temperatures and fan speed come from the SMC, reached through a private IOKit user client. The
request struct is 80 bytes and must match the kernel's layout exactly.

**Options.** Reproduce the struct in Swift with manual padding, or write it in C and import it.

**Decision.** A four function C target (`CSMC`) behind a header. Swift only sees `smc_read_double`,
`smc_temp_keys_joined`, `smc_fan_count`, `smc_open`.

**Consequences.** The compiler gives the right layout, and I confirmed `sizeof` is 80 with a one-off test.
The cost is a second language in a small project, and one `static` buffer in the key listing function that
is only safe because it is called once, at startup, from one thread.

## 3. Curated sensor keys, with a prefix fallback

**Context.** On Apple Silicon the SMC exposes over a hundred temperature keys with four character names
and no documentation.

**What I did first, and why it was wrong.** I averaged every key starting with `Tp` or `Te` as "CPU". My
app showed 64 degrees with a maximum of 87 while the Stats app, running beside it, showed 43. The extra
keys were efficiency core and other sensors that read much hotter than the performance core dies. The
numbers looked plausible on their own. Only the side by side comparison showed the error.

**Decision.** Use a fixed set of core die sensors for the M2 (`Tp01 Tp05 Tp09 Tp0D Tp0X Tp0b Tp0f Tp0j` for
CPU, `Tg0f Tg0j` for GPU), and fall back to the broad prefix match only when none of those exist.

**Consequences.** CPU temperature now agrees with Stats on my machine. The cost is that correctness is
per chip: M1, M3, M4 and Intel Macs each need their own list, and I have only verified one Mac. The bug
report template asks for the "All sensors" dump for exactly this reason.

## 4. Polling on a timer, but only for what is visible

**Context.** The menu bar title needs live CPU, memory and temperature even when the popover is closed,
and there is no event source for most of these metrics.

**What I did first.** One two second timer sampled everything, whether or not anyone was looking. I had
not measured it. When I did, the idle app used about 3.3% of one core (samples from 2.3% to 3.9%, popover
closed, on the M2 MacBook Air), too much for a monitor.

**What the profile showed.** My guess was the process scan. It was wrong. The profile pointed at three
things: reading all 119 SMC sensors every tick when about 15 are ever displayed, the disk capacity query on
the main thread every tick for a value that changes slowly, and the menu bar title being redrawn on every
tick because the whole app re-rendered whenever the store published anything.

**Decision.** Sample at three depths depending on what is visible, throttle slow values (disk once a
minute), skip a tick if the previous background sample has not finished, and move the menu bar title into
its own observable that changes only when its text changes.

**Consequences.** The idle app now uses about 1.5% of one core (0.9% to 1.8%), measured the same way. That
is a drop of more than half, not a dramatic one, and the numbers are noisy because other apps were running.
The cost is more state to reason about: the store has to know whether the popover is open, and if that
detection were wrong the popover could show stale data. It fails safe in one direction only: before the
popover has ever been opened the app treats it as closed.

## 5. Processes through libproc, grouped by name, measured by footprint

**Context.** The useful question is "which app is using my memory", and an app like a browser or an IDE is
dozens of processes.

**Options.** Parse `ps` or `top` output, or call `proc_listallpids` and `proc_pid_rusage` directly.

**Decision.** libproc, grouped by process name with the ` Helper` suffix stripped, and memory reported as
`ri_phys_footprint`, which is the number Activity Monitor's Memory column uses.

**Consequences.** No subprocess and exact numbers. The costs: roughly one system call per process every
two seconds; processes owned by root are skipped because the calls fail for them; the pid buffer holds
4,096 entries, so a machine with more processes would be truncated; and group totals can exceed installed
RAM because footprint counts compressed pages. The UI labels the list "includes compressed".

## 6. Listening ports through `lsof`

**Context.** "Something is already running on 3000" is a common interruption while developing.

**Options.** Walk every process's file descriptors with `proc_pidfdinfo` and read socket state natively,
or run `lsof` and parse its field output (`-F pcn`).

**Decision.** `lsof`, refreshed on popover open and every ten seconds.

**Consequences.** About fifty lines and a format that has been stable for decades. The cost is a
subprocess per refresh, and it only sees the current user's processes. A native implementation is on the
roadmap. Ports above 49152 and a short list of system helpers are hidden by default behind a toggle,
because without that the list is mostly noise.

## 7. Launch at login with `SMAppService`, and an identifier change to escape a stuck record

**Context.** A menu bar monitor is only useful if it is always there.

**Decision.** `SMAppService.mainApp`, turned on at first launch, with a footer toggle.

**What went wrong.** I first registered the app from the build folder. After I installed it to
`/Applications`, registration failed with "Operation not permitted" and the status was "not found". macOS
had a record tied to the old path and the same bundle identifier. Unregistering from the old path cleared
the record but registration from the new path still failed. Giving the installed app a new bundle
identifier (`dev.zinminkhant.macstats.menubar`) worked.

**Consequences.** Login launch works from `/Applications`. A disabled record for the old identifier is
left behind in the system's background items list. It does no harm, but I could not remove it from code.
The install script now deletes the build copy after installing so there is only ever one app on disk.

## 8. Unsigned, direct distribution

**Context.** I wanted people to be able to try it.

**Options.** Mac App Store, a notarized direct download, or an unsigned download.

**Decision.** An unsigned download on GitHub Releases, with the Gatekeeper workaround in the README.

**Consequences.** The App Store is not possible: the sandbox blocks the SMC, which is half the point of the
app. Notarization needs a paid Apple Developer account, which I am deferring until there is evidence anyone
uses it. Until then every user hits a one-time "unidentified developer" prompt, and some will bounce.

## 9. Verification by comparison, then tests for the pure parts

**Context.** Most of the correctness risk is in numbers matching reality, which unit tests cannot judge.

**Decision.** Two layers. By hand: `--dump` for headless output, `--screenshots` for layout, and a side by
side comparison with Activity Monitor and Stats. In code: the logic that does not need hardware was moved
into static functions and covered by 26 unit tests that run in CI.

**Consequences.** The comparison caught the temperature bug and a clipped layout. The tests now pin the
`lsof` parser, process grouping, the memory formula, the CPU maths, the sensor summary and the alert logic.
I checked that the sensor test fails when the original bug is put back (it reports 61.4 where 43 is
expected). Still uncovered by tests: anything that needs the real SMC, the window system, the login item
service or notification delivery.

## 10. Two clicks and a pid check before stopping a process

**Context.** A "stop this process" button on a database port is a loaded gun.

**Decision.** The first click arms the button ("Kill?"), the second sends `SIGTERM`, not `SIGKILL`, so the
process can shut down cleanly. A review pass found that the list can be ten seconds old and pids get
reused, so a click could in principle signal an unrelated process. The store now checks the pid still
resolves to the same name before sending.

**Consequences.** The name check is not a perfect identity test (two processes can share a name), but it
removes the common case. A stricter check would compare process start time, which is a small follow-up.
