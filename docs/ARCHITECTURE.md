# Architecture

MacStats is a single-process macOS menu bar app. It ticks every two seconds, samples what is currently
visible, keeps the latest numbers in one observable store, and renders them with SwiftUI. There is no server, no network
access and no database. The interesting part is not the UI, it is where each number comes from and how
the app stays correct on hardware it has only been tested on once.

About 1,300 lines of Swift and C across nine files. No third-party dependencies.

## System context

```mermaid
flowchart LR
    subgraph Kernel["macOS kernel and system services"]
        HP["Mach: host_processor_info<br/>host_statistics64"]
        SY["sysctl: memsize, swapusage,<br/>pressure level, boottime, perflevel"]
        NET["getifaddrs counters"]
        LP["libproc: proc_listallpids,<br/>proc_pid_rusage, proc_name"]
        SMC["IOKit: AppleSMC<br/>user client"]
        LSOF["/usr/sbin/lsof"]
    end

    subgraph App["MacStats process"]
        MON["Monitors<br/>(CPU, Memory, Disk, Network,<br/>Process, Sensor, Port)"]
        CSMC["CSMC<br/>(C target)"]
        STORE["StatsStore<br/>(@MainActor, ObservableObject)"]
        UI["SwiftUI<br/>MenuBarExtra + tabs"]
        AL["AlertManager"]
        LI["LoginItem"]
    end

    HP --> MON
    SY --> MON
    NET --> MON
    LP --> MON
    SMC --> CSMC --> MON
    LSOF --> MON
    MON --> STORE --> UI
    STORE --> AL
    LI -. SMAppService .-> Kernel
    AL -. UserNotifications .-> Kernel
```

## Module layout

| File | Responsibility |
|---|---|
| `Sources/CSMC/csmc.c`, `include/csmc.h` | Opens the `AppleSMC` service, reads keys, enumerates keys, decodes SMC data types |
| `Sources/MacStats/Monitors.swift` | One small type per data source: `CPUMonitor`, `MemoryMonitor`, `DiskMonitor`, `NetworkMonitor`, `SensorMonitor`, `ProcessMonitor`, `SystemInfo` |
| `Sources/MacStats/Ports.swift` | Runs `lsof`, parses its field output, flags noisy ports, guards the stop action |
| `Sources/MacStats/Store.swift` | `StatsStore`: owns the timers, runs the monitors, publishes results |
| `Sources/MacStats/Views.swift` | Header gauges, four tabs, small reusable components |
| `Sources/MacStats/Alerts.swift` | Notifies once per episode of critical memory pressure or thermal throttling |
| `Sources/MacStats/LoginItem.swift` | Launch at login through `SMAppService` |
| `Sources/MacStats/MacStatsApp.swift` | App entry, accessory activation policy, debug flags |

The monitors are plain types with a `sample()` method and no knowledge of the UI. The store is the
only place that decides when to call them. That split is what makes the `--dump` flag cheap: it runs the
same store and prints, with no view involved.

## Data flow and threading

```mermaid
sequenceDiagram
    participant T as Timer (main, 2 s)
    participant S as StatsStore (main actor)
    participant Q as sensorQueue (serial, utility)
    participant V as SwiftUI views

    T->>S: tick()
    S->>S: CPU, memory, pressure, thermal (+ disk, network, load when open)
    S->>Q: async: sensors (+ process scan if the popover is open)
    S-->>V: published values change, views redraw
    Q->>Q: SMC reads (8 keys closed, ~15 open), ~500 proc_pid_rusage calls (open only)
    Q-->>S: Task on main actor: sensors, topCPU, topMemory
    S-->>V: published values change, views redraw
```

Rules the code follows:

- **Sample only what someone can see.** The store knows whether the popover is open (the view hands its
  `NSWindow` to the store through a small `WindowReader`). While it is closed, a tick updates only what the
  menu bar title and the alerts need: CPU load, memory, memory pressure, thermal state and the CPU
  temperature (about 8 SMC keys). Load average, uptime, network, disk, the process scan, fans and the
  other sensors are sampled only while the popover is open, and a fresh tick runs the moment it opens.
- Cheap calls run on the main actor inside the 2 second tick: Mach host calls, a few `sysctl` reads.
- Calls that issue many small system calls run on a background serial queue: SMC reads and the process
  scan (one `proc_pid_rusage` per pid). Results come back with a `Task { @MainActor in ... }`. If the
  previous background sample has not finished, the tick skips it instead of queueing another.
- Slow-changing, expensive values are throttled: disk usage at most once a minute, listening ports at most
  every 10 seconds (plus a refresh when the popover opens). `lsof` is a subprocess.
- The menu bar title has its own tiny observable (`TitleModel`) that changes only when the text changes, and
  the `App` holds the store in `@State`, not `@StateObject`. Otherwise every store update re-rendered the
  status item, which turned out to be the largest remaining cost.
- The CPU, network and process monitors compute deltas, so each is sampled once at startup to prime its
  previous-value state. The first real reading is then a proper interval, not a spike from boot.

## Where each number comes from

| Metric | Source | Notes |
|---|---|---|
| CPU load | `host_processor_info(PROCESSOR_CPU_LOAD_INFO)` | Per-core tick deltas. User, system, idle are summed across cores |
| Efficiency vs performance | `hw.perflevel0/1.logicalcpu` | Efficiency cores are numbered first on Apple Silicon, so the first N cores are the efficiency group. On the M2 that is 4 and 4 |
| Memory used | `host_statistics64` | App memory (`internal - purgeable`) plus wired plus compressed, the same composition Activity Monitor shows |
| Memory pressure | `kern.memorystatus_vm_pressure_level` | Three states: normal, warning, critical. macOS does not expose a percentage here |
| Swap | `vm.swapusage` | |
| Network | `getifaddrs`, `ifi_ibytes/obytes` on `en*` interfaces | The counters are 32 bit, so deltas use wrapping subtraction |
| Disk | `URLResourceValues` on `/` | Uses "available capacity for important usage", which includes purgeable space |
| Per-process CPU and memory | `proc_pid_rusage(RUSAGE_INFO_V4)` | CPU from user plus system time deltas, converted with the Mach timebase. Memory is `ri_phys_footprint` |
| Temperatures, fans | `AppleSMC` through the C target | See below |
| Thermal state | `ProcessInfo.thermalState` | The public, supported signal for throttling |
| Listening ports | `lsof -nP -iTCP -sTCP:LISTEN -F pcn` | Only the current user's processes are visible without root |

## The SMC layer

The System Management Controller is reached through a private IOKit user client. There is no public
header, so the request structure has to match the kernel's layout byte for byte. It is 80 bytes. Swift
can reproduce that with careful padding, but a C struct gets it from the compiler, so this part lives in
a small C target (`CSMC`) with a four function API: open, read a key, list temperature keys, count fans.

A read is two calls through selector 2: one to ask for the key's type and size, one to read the bytes.
`decode` handles the data types seen in practice (`flt`, `ui8`, `ui16`, `ui32`, `sp78`, `fpe2`).

Key discovery happens once at launch. The `#KEY` entry gives the key count (1,809 on the M2 MacBook Air
this was built on), the app walks the index, keeps keys that start with `T`, and keeps only those that
decode to a value between 0 and 130 degrees. That left 119 keys on that machine. The app then works out
which of those the UI can actually show, and reads at three depths: CPU keys only (popover closed), the
summary keys of about 15 sensors (popover open), or all 119 (only while "All sensors" is expanded).

### Mapping keys to meaning

Raw keys have four character names and no documentation. The app groups them like this:

| Reading | Keys used |
|---|---|
| CPU | `Tp01 Tp05 Tp09 Tp0D Tp0X Tp0b Tp0f Tp0j` (average and max). Fallback: every `Tp*`, `TC0*`, `TCXC` |
| GPU | `Tg0f Tg0j`. Fallback: every `Tg*`, `TG0*` |
| SSD | `TH0*` (hottest) |
| Battery | `TB*T` (average) |
| Wi-Fi | `TW0P` |

The curated lists are the M2 core-die sensors. The fallbacks exist so an unmapped chip still shows
something, but they average sensors that read very differently, which is exactly the mistake the curated
list was added to fix. See `TRADEOFFS.md`, decision 3.

## Process list

`ProcessMonitor` lists every pid, asks `proc_pid_rusage` for each, and groups by process name. A helper
suffix is stripped so `Brave Browser Helper (Renderer)` rolls into `Brave Browser`, which is what you want
when the question is "which app is eating my RAM". It returns the top five groups by CPU and the top five
by memory.

Two properties to know about:

- CPU percent is of one core and can exceed 100 for a multi-process group.
- Memory is physical footprint, which includes compressed and swapped pages. On a machine under memory
  pressure the group totals can add up to more than installed RAM. The UI says "includes compressed".

## Stopping a process

The Dev tab lists listening ports with the owning process. Stopping one takes two clicks (the button turns
into "Kill?"), then sends `SIGTERM`. The port list can be up to ten seconds old and the OS reuses pids, so
the store checks that the pid still resolves to the same process name before sending anything. If it does
not match, nothing is signalled and the list refreshes.

## Lifecycle

- The app sets the accessory activation policy, so it has no Dock icon even when run as a bare binary.
- The UI is a `MenuBarExtra` in window style. The menu bar title is plain text built from the store.
- Launch at login goes through `SMAppService.mainApp`. It is turned on at first launch and the footer
  toggle wins afterwards. If the app is reinstalled at a different path, `followBundleIfMoved` registers
  it again so the login item points at the copy that exists.
- `AlertManager` posts at most one notification per episode: critical memory pressure, or a thermal state
  of serious or critical. It re-arms only after the state recovers.

## Failure behaviour

| Condition | What happens |
|---|---|
| `AppleSMC` cannot be opened | Temperature and fan sections show "SMC unavailable"; everything else works |
| Fanless Mac | Fan section says so; no fan keys are read |
| A key stops decoding | That key is skipped for the tick |
| A process cannot be inspected (owned by root) | It is skipped in the process list |
| `lsof` fails to start | Port list is empty |
| Notification permission denied | Alerts are silently not shown |

## Debug entry points

```sh
MacStats --dump               # one sample to stdout, then exit
MacStats --snapshot <dir>     # render each tab to PNG with stand-in controls, then exit
MacStats --screenshots <dir>  # show the real popover content in a window and save each tab as PNG
MacStats --login-debug        # print launch-at-login status and try to register
MacStats --login-off          # unregister the login item
MacStats --test-alert         # print the notification permission status and post one test notification
```

`--snapshot` swaps `ScrollView` and the segmented `Picker` for plain stand-ins, because `ImageRenderer`
cannot draw AppKit-backed controls, so it shows layout and data only. `--screenshots` hosts the real view in
a window and reads the pixels with `cacheDisplay`, which draws the real controls and needs no
screen-recording permission. The README images come from that mode.

## Tests

`swift test` runs 26 unit tests, and CI runs them on every push. They cover the parts that are pure
functions: the `lsof` parser, process name grouping, the memory formula, the CPU tick maths (including
32 bit counter wrap and efficiency/performance core split), the sensor summary (including the case that
produced the wrong temperature), the once-per-episode alert logic, and number formatting. Each of those was
pulled out of its monitor into a static function so it can be tested without touching the system.

Not covered: anything that needs real hardware or the window system (SMC reads, popover visibility, login
item registration, notification delivery). Those are checked by hand with `--dump`, `--screenshots`,
`--test-alert` and by comparing against Activity Monitor and Stats.
