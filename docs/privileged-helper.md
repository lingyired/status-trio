# Privileged power helper

Status Trio ships one privileged helper. It exists for power-management and
thermal writes that no unprivileged process may perform: power mode (Low/High),
the `disablesleep` flag that keeps a Mac awake with the lid closed (issue #295),
and opt-in SMC fan control (`Auto` / `Full Speed`). Those are the only
operations it exposes, and the only reason it needs root.

## Why a helper at all

Low Power Mode is set with `pmset`, which refuses to run as anything but root:

```
$ pmset -b powermode 1
'pmset' must be run as root...
```

There is no public API that toggles it from an app process, so the write has to
happen in a root process. Reading the state needs no privilege:
`ProcessInfo.processInfo.isLowPowerModeEnabled` is what the app already uses,
and it is also what the daemon reads back after a change.

## Shape

- **Daemon**: `StatusTrioPowerHelper`, a SwiftPM executable target at
  `Sources/StatusTrioPowerHelper`, packaged as
  `Contents/Helpers/StatusTrioPowerHelper`.
- **LaunchDaemon plist**: `Support/StatusTrioPowerHelper.plist`, packaged as
  `Contents/Library/LaunchDaemons/com.lingsmbp.StatusTrio.PowerHelper.plist`.
  It uses `BundleProgram` (relative to the bundle root) and a `MachServices`
  entry, so no installer script ever writes to `/Library/LaunchDaemons`.
- **Shared protocol**: `Sources/PowerHelperProtocol`, a dependency-free target
  that names the XPC interface and the Mach service. The daemon depends only on
  it, so a root process never links AppKit, SwiftUI, or Sparkle.
- **Registration**: `SMAppService.daemon(plistName:)` (macOS 13+), wrapped by
  `PrivilegedHelperManager`. Feature intent is persisted separately from the
  system's registration and approval state.

## On-demand, not always-on

The first feature opt-in registers the daemon if needed. The app contacts it
only while the feature is enabled, and macOS controls whether it is allowed to
run. Normal use requires three gates:

1. The user ticks **Low Power Mode Control** in Settings › Battery.
2. The user approves the helper in System Settings › General › Login Items.
3. The app opens an XPC connection (the daemon starts lazily on that first
   connection and exits itself again once the app is done with it).

Unticking the App control stops new requests, health checks, approval retries,
and status polling, but keeps the daemon registered. It hides the Low Power
Mode control and persists the opt-out across app launches; it does not change
the system's current power mode. A registered helper must not turn the feature
back on when the app restarts.

The System Settings background switch independently controls authorization.
Turning the App feature off is not an uninstall or a revocation of that grant.
Keeping registration avoids repeatedly rebuilding the system's approval state
on ordinary App toggles. Health recovery may still unregister and re-register
an approved but unreachable helper; it is bounded and stops if the user opts out.

### Native approval versus live availability

The native `SMAppService.status` and actual XPC availability are observed
separately. On the tested macOS 27 system, the status can remain
`requiresApproval` while launchd starts the registered daemon and the signed
client successfully reads its state. The app preserves that native report;
it does not relabel it as approved. Settings displays both the reported
approval and live helper availability, and the power control uses the latter.

The app checks native status at launch, on the Battery and Keep Awake
settings pages, and on return from Login Items opened through the app.
Ordinary activation re-reads once, throttled to at most one read per minute
so switching apps cannot become a query loop, and the status panel uses the
last known state. Helper operations use XPC and query native status on
failure or when registration has not yet been observed.
The approval window observes status at 2, 6, 14, 30 and 60 seconds by default.
Startup only observes an existing pending registration. Explicit opt-in and
recovery can retry registration in that window. A successful XPC round trip
ends the window, even if macOS still reports pending. An idle app has no
standing native-status timer or XPC heartbeat.

An XPC failure can prompt a fresh native-status read. A pending failure never
unregisters the helper. When a prior write may have left lid-sleep prevention
on, the app gives cleanup up to five background probes and stops early when
cleanup succeeds. Low-battery automation checks the Helper once when it needs
to act and can use a subsequent readiness event if the initial check fails.
Feature opt-out cancels scheduled work and ignores late replies. An accepted
XPC request can finish or reach its transport timeout before the daemon exits.



The plist deliberately has no `RunAtLoad` and no `KeepAlive`. Registration is
not a permanently running process: after existing connections finish, the
helper exits on the idle policy below. Launchd retains its job metadata, but
there is no helper process consuming memory or CPU after exit.

## Idle exit

launchd does **not** stop an idle job for us. A `MachServices` job that never
exits itself keeps running after the client is gone — measured on macOS 27 with
an equivalent user LaunchAgent, both with and without `EnableTransactions`
(`EnableTransactions` only tells launchd how to kill the job once something
else decides to stop it). Without help, quitting the app left
`StatusTrioPowerHelper` running as root until logout.

So the daemon owns its own lifetime (`IdleExitMonitor`, `Sources/StatusTrioPowerHelper`):

- The listener counts accepted connections. Each accepted connection is a
  reason for a root process to exist.
- When the last one ends — invalidated or interrupted, which is what the daemon
  sees both when the app invalidates its connection and when the app quits or
  dies mid-connection — the process exits after 5 seconds of no clients. The
  window is short enough that the helper is gone soon after a quit, and long
  enough for one app interaction (a popover read, then a toggle a few seconds
  later) to reuse the same process.
- The window starts when the daemon starts, too. launchd spawns the daemon for
  any Mach message, so a daemon that never gets a *usable* connection — a peer
  the code-signing requirement rejects, a request cancelled in flight — would
  otherwise linger forever with a connection count of zero.

Exiting is safe because launchd starts the job again on the next Mach message,
and `Support/StatusTrioPowerHelper.plist` sets `ThrottleInterval` to 1 second.
launchd's 10-second default would otherwise delay the relaunch that follows an
idle exit, so the next toggle would wait out the throttle instead of reaching a
fresh helper; `scripts/verify-privileged-helper-bundle.sh` pins that value.
`IdleExitMonitorTests` covers the policy: an exit after an idle window, no exit
while a client is connected, a connection cancelling a pending exit, and never
exiting twice for one window.

## Client authorization

A root daemon that accepted any client would let any local process change power
settings. The daemon refuses every connection that is not the signed app:

- `NSXPCListener.setConnectionCodeSigningRequirement` is the authoritative gate.
  Foundation evaluates the requirement against the peer's audit token before the
  delegate runs, so a mismatched caller never reaches the service.
- The requirement is
  `anchor apple generic and identifier "com.lingsmbp.StatusTrio" and certificate leaf[subject.OU] = "HCB7JKMQ2F"` —
  an Apple-anchored chain, the exact app identifier, and the signing team.
- The delegate re-checks the caller by PID as a second opinion and logs any
  rejection.

Because the requirement is Apple-anchored, an Ad-hoc-signed build can never
satisfy it. That is intentional: relaxing the requirement to make Ad-hoc work
would let any unsigned binary drive the daemon. Local end-to-end testing
therefore needs a Developer ID identity (see below), not an Ad-hoc build.

## Build variants

`scripts/build-app.sh` takes `PRIVILEGED_HELPER=1|0` (default `1`).

- `1` copies and signs the daemon and its plist, and writes
  `STIncludesPrivilegedHelper=true` into `Info.plist`.
- `0` omits both and writes `false`. This is what an App-Store-style build needs,
  since a root LaunchDaemon cannot ship there.

At runtime the app reads `STIncludesPrivilegedHelper`; when it is false the Low
Power Mode control is not offered at all, rather than offered and failing.
`scripts/verify-privileged-helper-bundle.sh` enforces both directions: the helper
and plist are present and well-formed when the flag is true, and absent when it
is false.

## What can and cannot be verified

- **CI / static**: the daemon is signed and hardened, its `minos` is 13.0 and its
  SDK is 26+, its plist names the right `Label`/`BundleProgram`/`MachServices`/
  `AssociatedBundleIdentifiers`/`ThrottleInterval`, and it embeds the
  Apple-anchored client requirement. `scripts/verify-privileged-helper-bundle.sh`
  checks all of this, and the non-publishing release workflow runs it.
- **Not in CI**: the live XPC round trip and the actual `pmset` write. A CI
  runner cannot grant the administrator approval a LaunchDaemon needs, so these
  are a manual Developer-ID check: build with a Developer ID identity, install
  the app, tick the control, approve it in Login Items, and confirm
  `sudo launchctl print system/com.lingsmbp.StatusTrio.PowerHelper` shows the
  daemon and that toggling the switch changes `pmset -g`.
  Also disable the App feature, wait for the last connection to end plus the
  5-second idle window, and verify the job remains registered with
  `state = not running`. Re-enable the feature without another system grant,
  and repeat to verify there are no ordinary unregister/register cycles.
- **Local, without root or a Developer ID**: the daemon's own lifetime, because a
  user LaunchAgent can run the same binary under the same `MachServices` name
  (`logout` moves the name back to the system domain). `swift build -c release
  --product StatusTrioPowerHelper`, copy the binary somewhere outside
  `~/Documents`, register a LaunchAgent for it with `ThrottleInterval 1`, and
  send it one Mach message. There is no approved app here, so the connection is
  rejected — the daemon still has to disappear about 5 seconds later, which is
  the case that used to leak a root process. Measured on macOS 27: the daemon
  exited with status 0 five seconds after the rejected connection, and a second
  message one second later started a new one immediately. A copy of the daemon
  built with the client requirement removed was used to confirm the other half —
  a connection that stays open keeps the process alive, and it exits 5 seconds
  after that connection is invalidated. Running the helper out of `~/Documents`
  hangs it inside `dyld` instead: a launchd-spawned process gets no TCC grant for
  that folder.

## Notes

- macOS 26 renamed the Battery settings control from "Low Power Mode" to a
  unified **Power Mode** (Automatic / Low / High). `pmset -g` now prints
  `powermode` rather than `lowpowermode`. The daemon writes
  `pmset -a lowpowermode 0|1`, which remains the accepted argument, and reads the
  state back through `ProcessInfo`.

## `disablesleep` and protocol version 3 (#295)

The "keep awake with the lid closed" quick action needs a second kind of
power-management write: `pmset -a disablesleep 0|1`. Ordinary `IOPMAssertion`s
(including `PreventUserIdleSystemSleep`) cannot stop the forced sleep that
happens when the lid closes, so it goes through the same daemon.

> **Helper boundary (#395).** The "keep the system awake" quick action uses a
> local `PreventUserIdleSystemSleep` assertion and does **not** involve the
> helper at all: the display may still turn off, the Mac just does not enter
> idle sleep. Only the lid-closed toggle and the Low/High Power Mode switches
> cross the privileged boundary; nothing about the new assertion needs install
> approval, and it disappears when the app process exits.

- The protocol gained `readDisableSleep` / `setDisableSleep` and was bumped to
  `PowerHelperProtocolVersion.disableSleep = 3`. The app reads the version handshake
  before using these methods and reports an outdated daemon as "helper needs
  updating" rather than failing silently — the same rule the High Power Mode
  methods follow.
- `DisableSleepCommand` owns the argument shape and the `pmset -g` `SleepDisabled`
  parse as a pure value, so both are unit-tested without root.
- **Residual safety.** `disablesleep` is a persisted system setting: it survives
  the app quitting and even a reboot. The app therefore records that *it* turned
  `disablesleep` on (`sleepControl.ownsDisableSleep`). On launch it only writes
  `disablesleep 0` when that marker is set and the system still reports
  `SleepDisabled 1`; a value the user set by hand is never touched. Quitting the
  app resets the setting through `applicationShouldTerminate` (a `.terminateLater`
  reply with a timeout) so a normal quit never leaves the Mac unable to sleep.

## SMC fan control and protocol version 4

The opt-in Fan Control card on the Fan detail page switches fans between native
automatic cooling and hardware-maximum cooling (`Full Speed`), either across
all fans at once or independently per fan on multi-fan Macs. Writing AppleSMC
fan keys (`F*Md`/`F*md`, `F*Tg`, `FS! `, and `Ftst`) requires root privileges,
so it routes through `StatusTrioPowerHelper` under `PowerHelperProtocolVersion.fanControl = 4`.

- `FanControlCommand` and `FanControlDiagnostic` in `PowerHelperProtocol` own the
  80-byte SMC packet codec (`flt `, `fpe2`, `ui8 `, `ui16`), mode interpretation
  (`0` and `thermalmonitord` `3` both map to `.automatic`; `1` maps to `.max`),
  and wire encoding as pure values unit-tested without root.
- On Apple Silicon Macs where `thermalmonitord` locks `F*Md` in mode `3`,
  `SystemSMCFanRunner` writes `Ftst = 1` and retries within a bounded window
  before writing the fan's SMC-reported `F*Mx` ceiling to `F*Tg`. Returning all
  fans to `.automatic` clears `FS! = 0` and `Ftst = 0` so native thermal
  management resumes immediately.
- **Residual safety.** `FanControlController` records `fanControl.ownsOverride`
  before issuing a `.max` write. Normal app termination (`applicationShouldTerminate`),
  system sleep (`NSWorkspace.willSleepNotification`), turning **Fan Control** off
  in Settings, and post-crash launch recovery all restore `.automatic` across
  every fan without keeping a standing background daemon or temperature poller.
