# MacStats

A lightweight, native macOS menu bar system monitor, built for people who code: CPU, memory,
temperatures, fans, **top processes**, and **what is listening on your ports**, in one small popover.
SwiftUI, no dependencies, no network access.

> Inspired by [Stats](https://github.com/exelban/Stats). MacStats is a separate, from-scratch project
> that focuses on the things you check while developing.

<p align="center">
  <img src="docs/screenshots/overview.png" width="190" alt="Overview tab: gauges, CPU graph, memory breakdown">
  <img src="docs/screenshots/processes.png" width="190" alt="Processes tab: top CPU and memory, grouped by app">
  <img src="docs/screenshots/dev.png" width="190" alt="Dev tab: listening ports with stop buttons">
  <img src="docs/screenshots/sensors.png" width="190" alt="Sensors tab: temperatures and fans">
</p>

## Features

- **Menu bar:** live `CPU 23%  RAM 79%  47°` readout
- **CPU:** overall and per-core load, user / system / idle, efficiency vs performance cores, load average
- **Memory:** app / wired / compressed breakdown, memory pressure, swap
- **Temperatures and fans:** CPU, GPU, SSD, battery, Wi-Fi (read from the SMC); fan RPM on Macs that have fans
- **Thermal state:** see when macOS starts throttling
- **Processes:** top CPU and top memory, with helper processes grouped (`Chrome ×30`)
- **Dev tab:** listening TCP ports with the owning process; click to copy `localhost:port`, two-click stop
- **Alerts:** notification when memory pressure turns critical or the Mac starts thermal throttling
- **Launch at login** toggle

## Install

1. Download `MacStats.zip` from the [latest release](../../releases/latest) and move `MacStats.app` to `/Applications`.
2. The app is **not notarized**. The first time, right-click it, then choose **Open**, or run:
   ```sh
   xattr -dr com.apple.quarantine /Applications/MacStats.app
   ```

Requires macOS 14 or later. Built and tested on Apple Silicon (M2).

## Build from source

```sh
git clone https://github.com/Alfred-ZinMinKhant/MacStats.git
cd MacStats
./make-app.sh             # builds build/MacStats.app
./make-app.sh --install   # also copies it to /Applications and launches it
```

Debug flags:

```sh
.build/debug/MacStats --dump               # print one sample to stdout
.build/debug/MacStats --snapshot <dir>     # render each tab to PNG (stand-in controls)
.build/debug/MacStats --screenshots <dir>  # save each tab as PNG with the real controls
.build/debug/MacStats --test-alert         # print notification permission, post one test notification
swift test                                 # run the unit tests
swift scripts/make-icon.swift <dir>        # redraw the app icon (then: iconutil -c icns <dir>)
```

## How it works

| Metric | Source |
|---|---|
| CPU | `host_processor_info` |
| Memory | `host_statistics64`, `vm.swapusage`, `kern.memorystatus_vm_pressure_level` |
| Network | `getifaddrs` byte counters |
| Processes | `proc_listallpids` + `proc_pid_rusage` (footprint matches Activity Monitor) |
| Temperatures, fans | `AppleSMC` via IOKit (`Sources/CSMC`) |
| Ports | `lsof -iTCP -sTCP:LISTEN` |
| Launch at login | `SMAppService` |

## Known limitations

- **SMC is undocumented.** CPU/GPU sensor keys (`Sources/MacStats/Monitors.swift`) were chosen on an M2 and
  checked against Stats. Other chips fall back to a broad `Tp*`/`Tg*` match and may read differently.
  **Reports and "All sensors" dumps from other Macs are very welcome.**
- Fan reading is implemented but untested (developed on a fanless MacBook Air).
- Alerts need notification permission: if macOS has MacStats set to "denied", they are silently dropped.
  `--test-alert` prints the permission status.
- Not App Store compatible: sandboxed apps cannot read the SMC.
- Clock frequency is not shown; it needs root or private APIs on Apple Silicon.

## Documentation

- [Architecture](docs/ARCHITECTURE.md): data flow, threading, where each number comes from, the SMC layer
- [Trade-offs and decision records](docs/TRADEOFFS.md): why it is built this way, and what each choice cost
- [Lessons](docs/LESSONS.md): what went wrong and what it taught me
- [Roadmap](docs/ROADMAP.md): what is next, and what is deliberately not planned
- [Security](SECURITY.md): what the app can and cannot do

## Support

If MacStats is useful to you, you can support its development through
[GitHub Sponsors](https://github.com/sponsors/Alfred-ZinMinKhant).

## License

[MIT](LICENSE)
