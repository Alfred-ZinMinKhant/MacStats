# Security

## What the app can do

- Reads system state: CPU, memory, sensors, process names and resource use, listening ports.
- Sends `SIGTERM` to a process you pick in the Dev tab, after two clicks, and only if the process id still
  matches the process name that was shown. It cannot signal processes owned by other users.
- Posts local notifications.
- Registers itself as a login item if you leave "Launch at login" on.

## What it does not do

- No network connections, no telemetry, no accounts.
- No root helper, no privileged tool, no kernel extension.
- It does not write to the SMC. All SMC access is read-only.

## Things to know

- The app is **not notarized**. You are trusting a binary built by CI or by you. Building from source with
  `./make-app.sh` is the way to avoid that.
- It reads the SMC through a private, undocumented interface. A future macOS release could change it.
- The port list runs `/usr/sbin/lsof` with fixed arguments. No user input reaches that command line.

## Reporting a vulnerability

Please open a private security advisory on the GitHub repository (Security tab, "Report a vulnerability")
instead of a public issue.
