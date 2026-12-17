# NeoLabel
NeoLabel is a native macOS app (SwiftUI) to set up and configure label printers via CUPS: add, change and remove printer queues, change media size and print settings, and print a test label. Every change is read back from CUPS, so you see whether it really worked.

Version 1.0.0. Bundle identifier `com.nebura7.NeoLabel`. Category: Utilities.

![NeoLabel showing the settings of a DYMO LabelWriter 450 Turbo, with "Applied and verified" under a changed setting](Design/Screenshots/printer-settings.png)

## What it does
NeoLabel replaces the CUPS web interface and Terminal for label printers such as the Brother QL-820NWB or the DYMO LabelWriter 450 Turbo.

- Lists all CUPS queues with model name, queue name, status, connection type (USB, IPP over USB, network, Bluetooth) and device URI. If the driver names a printer picture (`*APPrinterIconPath` in the queue's PPD), the same picture as in System Settings is shown.
- Shows every option the driver reports (`lpoptions -p <queue> -l`), such as media size, quality and cut mode. Values use the readable names from the queue's PPD, e.g. `30252 Address · 28 × 89 mm` instead of `w79h252`. The raw value is what goes to CUPS.
- Changes an option, then reads it back from CUPS and shows **Applied and verified** or **Printer still reports X**.
- Every row has a **(?)** button that explains the setting in plain words.
- Sets the default printer.
- Prints a small test label in the current media size, after asking for confirmation.
- Shows **Problem** (orange) in the list and the overview when the printer itself reports an error, even if CUPS still calls the queue idle. The details are in Troubleshooting.
- **Add Printer**: choose a device from `lpinfo -v` or type a URI. Then choose a driver: IPP Everywhere, driverless entries, or vendor drivers from `lpinfo -l -m` (searchable). A driver matching the device name is suggested, and drivers that cannot work with the connection (IPP Everywhere over plain USB) are disabled with a reason. A network address without a path (`ipp://192.0.2.1`) gets a hint to add `/ipp/print`. The sheet shows the exact `lpadmin` command before it runs. Afterwards the queue is checked with `lpstat -e`, `lpstat -v` and `lpoptions`.
- **Change Connection or Driver** of an existing queue with `lpadmin -p <queue> -v <uri> -m <model>`. The app asks for confirmation first and writes the old URI and driver to the command log.
- **Remove** (sidebar, next to Add Printer) deletes the selected queue with `lpadmin -x <queue>` after a confirmation that shows the command. Waiting jobs are cancelled; the printer and its driver stay installed. Afterwards the app checks with `lpstat -e` that the queue is gone.
- **Network printers macOS manages**: printers that macOS only found on the network (Bonjour) are shown as **On the network**. macOS creates a temporary queue for them while an app uses them and deletes it again about a minute later, so they cannot be removed or changed. **Install as Permanent Printer…** opens Add Printer with their address.
- Every action ends with a popup that says whether it worked (and what CUPS now reports) or why it failed.
- **Show/Hide**: hide printers in NeoLabel (right click). This is an app preference stored in UserDefaults and does not change CUPS.

**Modes.** A switcher at the top of the right side picks what it shows. By default there are only the two modes for everyone; **More** adds three for technical users (**Less** hides them again). The View menu opens every mode with ⌘1 to ⌘5. Every launch starts in the default layout (Printer mode, two modes, default window size); only hidden printers are remembered.

| Mode | Shows |
|---|---|
| Printer | overview, connection and driver, settings (above) |
| Troubleshooting | printer alerts from `printer-state-reasons` in plain words (out of labels, cover open, offline …), waiting print jobs (`lpstat -o`) with **Cancel All Jobs…** (`cancel -a`), **Resume Printer…** (`cupsenable` + `cupsaccept`) when the printer is stopped, and a checklist of common causes |
| CUPS Log | warnings and errors from `/private/var/log/cups/error_log`, only this printer or all, newest first, Copy All. If the filter finds nothing, it says how many lines belong to other printers |
| Technical | raw output of fixed read-only commands (`lpoptions -p`, `lpoptions -p -l`, `lpstat -l -p`, `lpstat -o`, `cupsctl`), plus PPD file, printer picture and log path; Copy per section or all |
| Commands | every executed command with exit code and output, plus "Copy All" (⇧⌘L). Commands are also logged to OSLog (subsystem = bundle id, category `commands`). |

Cancel and Resume ask for confirmation, show the command, and read the result back like every other action. Technical only runs the commands in its fixed list (`CUPSService.technicalCommands`), so it can never change a setting.

The app calls the CUPS command line tools (`lpstat`, `lpoptions`, `lp`, `lpinfo`, `lpadmin`, `cancel`, `cupsenable`, `cupsaccept`, `cupsctl`) by absolute path, with an argument array (no shell) and `LC_ALL=C`. Every command has a timeout: 10 seconds, 30 seconds for `lpinfo`, and 90 seconds for `lpadmin` (IPP Everywhere asks the printer, which can take about a minute for an unreachable address). Besides the commands, the app only reads the queues' PPD files in `/private/etc/cups/ppd` (for readable names and the printer picture) and the CUPS error log. No third party dependencies.

## Screenshots
Serial numbers and raw printer attributes are blacked out.

| Printer: overview | Troubleshooting |
|---|---|
| ![Printer mode with queue name, status, device URI, default printer and test print](Design/Screenshots/printer-overview.png) | ![Troubleshooting mode with a printer alert, print jobs and the checklist](Design/Screenshots/troubleshooting.png) |
| **CUPS Log** | **Technical** |
| ![CUPS Log mode filtered to one printer](Design/Screenshots/cups-log.png) | ![Technical mode with the raw output of read-only CUPS commands](Design/Screenshots/technical.png) |
| **Commands** | **Printer: settings** |
| ![Command log with exit codes and output](Design/Screenshots/command-log.png) | ![Printer settings with readable values and a verified change](Design/Screenshots/printer-settings.png) |

## Architecture
MVVM with a small service layer. Views talk to the view models, never to `PrinterService` or `CUPSService`. One exception: `ContentView` and `CommandLogView` read `CommandLog` directly. It is only an observable list of the commands that already ran, so a view model in between would add nothing.

```
Views  <->  PrinterSettingsViewModel  ->  PrinterService  ->  CUPSService  ->  LoggingCommandRunner  ->  CommandRunner  ->  CUPS tools
            PrinterSetupViewModel         (validate, write,    (one function     (writes every result    (Process, timeout,
            DiagnosticsViewModel           verify, add/change,  per command)      to CommandLog)          LC_ALL=C)
            (all @Observable)              test print, jobs,
                                           diagnostics)
```

- `NeoLabelApp` builds the chain once at start: `CommandRunner` → `LoggingCommandRunner` → `CUPSService` → `PrinterService` → `PrinterSettingsViewModel`.
- `DiagnosticsViewModel` holds the Troubleshooting, CUPS Log and Technical data of the selected printer. After Cancel or Resume it asks `PrinterSettingsViewModel` to reload the list.
- `PrinterSettingsViewModel` creates a `PrinterSetupViewModel` for the Add Printer and Change Connection and Driver sheet, and passes it the same `PrinterService`.
- `CommandRunning` is the only protocol. `CommandRunner` (real), `LoggingCommandRunner` (decorator) and `FakeCommandRunner` (tests only) implement it.
- `CUPSParser`, `LPAdmin`, `MediaSize` and `TestLabelRenderer` are enums without cases, used only for their static helper functions.

## Project structure
```
NeoLabel/
  App/          NeoLabelApp            entry point, builds the object chain
  Models/       Printer, PrinterStatus, ConnectionType      (Printer.swift)
                PrinterSetting, VerificationResult          (PrinterSetting.swift)
                DiscoveredDevice, DriverModel, QueueCheck   (DeviceAndDriver.swift)
                MediaSize              media size names to millimetres (Dymo points, Brother mm)
                PrinterAlert, PrintJob, TechnicalSection    (Diagnostics.swift)
                HelpText               texts of the (?) buttons
  Services/     CommandRunner          CommandRunning protocol, CommandResult, Process runner
                CommandLog             in-app log, OSLog, LoggingCommandRunner
                CUPSParser             parses lpstat, lpoptions, lpinfo output and the CUPS log
                CUPSService            one async function per CUPS command, CUPSError
                LPAdmin                lpadmin arguments, validation, driver rules and suggestion, error texts
                PrinterService         validate, write, read back, compare
                TestLabelRenderer      draws the test label PDF
  ViewModels/   PrinterSettingsViewModel, PrinterSetupViewModel, DiagnosticsViewModel
  Views/        ContentView, PaneMode, PrinterListView, PrinterSettingsView, PrinterSetupView,
                DiagnosticsViews       Troubleshooting, CUPS Log and Technical modes
                CommandLogView, HelpButton (the (?) popups),
                ViewHelpers            copyToClipboard, actionResultAlert (the ✓/✗ popup)
                RowIcon                icon tiles in front of the rows
  Resources/    Assets.xcassets        app icon and the four custom setting icons
  NeoLabelTests/  parser, settings, media size, add and remove printer, diagnostics tests, fixtures, FakeCommandRunner
  NeoLabelUITests/  launch test (starts the real app, reads CUPS only)
Design/         make_icon.swift, Icons/Inbox/grey_v2 (icon originals),
                Screenshots/ (images in this README)
```

## Rules before writing
Before every write, the queue must exist (`lpstat -e`), the option key must exist, and the value must be one of the choices the driver reported. Anything else is rejected.

For `lpadmin`, the following rules apply. Each argument is passed as its own array element.
- Queue names must match `^[A-Za-z0-9_-]{1,127}$` and must not exist yet.
- URIs must use one of these schemes: ipp, ipps, ippusb, usb, dnssd, lpd, socket, http, https. They must not contain spaces or control characters, and must not start with `-`.
- The driver must be `everywhere` or a name that `lpinfo -m` returned. Driver names may contain spaces, so they are read with `lpinfo -l -m`.
- `everywhere` (IPP Everywhere) is only allowed for ipp, ipps, dnssd and ippusb URIs, and is always sent together with `-v`. With `usb://` lpadmin fails ("Unable to connect to …"), and without `-v` it fails with "Unable to copy PPD file".
- The "Printer drivers are deprecated" line from lpadmin is only a warning. The exit code decides whether a command failed.
- Printers that macOS manages on the network (see What it does) cannot be removed or changed.

## Admin rights
Option changes (`lpoptions -o`) are user level and need no admin rights. Adding, changing or removing a printer (`lpadmin`) changes the system queue. On macOS this normally works directly for admin users. If CUPS refuses (Forbidden / not authorized), NeoLabel shows the exact command to run in Terminal. The app never uses sudo or asks for a password.

## Requirements
- macOS 26.5 or later (deployment target of the app)
- Xcode 26 or later to build it
- A label printer that CUPS can reach (USB or network). For vendor drivers such as the DYMO LabelWriter driver, the driver must be installed; IPP Everywhere needs no driver.
- An admin user account for adding, changing and removing printers (see Admin rights)

## Build and run
Open `NeoLabel/NeoLabel.xcodeproj` in Xcode and run the `NeoLabel` scheme. From the command line:

```sh
cd NeoLabel
xcodebuild -scheme NeoLabel -destination 'platform=macOS' build
xcodebuild -scheme NeoLabel -destination 'platform=macOS' -only-testing:NeoLabelTests test
```
The unit tests use recorded (sanitised) CUPS output and a fake command runner. They never touch a real printer. The UI test (`NeoLabelUITests`) starts the real app and only reads CUPS; note that it quits a NeoLabel that is already running, also one started from Xcode.

## Sandbox note
The App Sandbox is **turned off** (`ENABLE_APP_SANDBOX = NO`), because a sandboxed app cannot start `lpstat`, `lpoptions` or `lp`. For this reason NeoLabel cannot be distributed through the Mac App Store; it is distributed as a download (see Releases) or built from source.

## Releases (GitHub Actions)
`.github/workflows/build.yml` runs the unit tests on every push and pull request. Pushing a tag such as `v1.0.0` also builds a Release (universal, Intel and Apple Silicon), zips it with a SHA-256 checksum and creates a **draft** release, which is checked and published by hand.

Without signing secrets the zip is only ad-hoc signed and not notarized. The v1.0.0 release is built this way, because the author has no paid Apple Developer Program membership. macOS then blocks the first start of the downloaded app ("Apple could not verify…"). To open it anyway: System Settings > Privacy & Security > **Open Anyway**, confirmed with an admin password (since macOS 15, right click > Open no longer skips this). Building it yourself in Xcode needs none of this. For a release that opens without warnings, add these repository secrets (Settings > Secrets and variables > Actions):

| Secret | Content |
|---|---|
| `DEVELOPER_ID_P12` | "Developer ID Application" certificate with private key, exported as .p12, then `base64 -i cert.p12` |
| `DEVELOPER_ID_P12_PASSWORD` | password of the .p12 |
| `APPLE_ID` | Apple ID of the Apple Developer Program account |
| `APPLE_TEAM_ID` | 10 character team ID |
| `APPLE_APP_PASSWORD` | app-specific password from appleid.apple.com |

The workflow then signs with Developer ID, notarizes and staples the app. Notarization requires the Hardened Runtime, which is on in the project (`ENABLE_HARDENED_RUNTIME = YES`). A Developer ID needs a paid Apple Developer Program membership.

## Security
What the app does to stay safe:
- **No shell.** Every tool runs by absolute path with an argument array, so typed text cannot become a command. Inputs are checked first (see Rules before writing); nothing may start with `-`.
- **No extra rights.** No sudo, no password prompt. The app can do exactly what the logged-in user can do.
- **Read-only Technical mode.** It only runs a fixed list of five read-only commands (`CUPSService.technicalCommands`).
- **Confirmation and read-back.** Every change asks first, shows the exact command, and checks the result with CUPS.
- **No network, no dependencies.** The app only talks to the local CUPS tools and reads local files (PPDs, CUPS error log).
- **Passwords in printer URIs** (`ipp://user:secret@host`) are shown as `•••` on screen, in the command log, in OSLog, in copied text and in error messages (`Redaction.hidingPasswords`).
- **Unencrypted network printers** (`ipp://`, `http://`, `socket://`, `lpd://`) get a warning in the setup sheet, because labels often carry names.
- **No label content.** NeoLabel only configures printers. It never sees what other apps print, and its own test label contains no personal data.

Recommendations:
- Let staff work with **standard user accounts**. Then only an admin can add, change or remove printers; NeoLabel shows "not authorized" and the command for the admin.
- Use **USB** or `ipps://` for label printers, or put network printers in a separate network.
- The v1.0.0 release is **not notarized** (see Releases). Download it only from this repository's Releases page and compare the SHA-256 checksum. Do not teach staff to bypass Gatekeeper warnings for other apps.
- The Technical and log views contain serial numbers, queue names and IP addresses (but no label content). Keep that in mind before pasting them into a support e-mail.

NeoLabel has not had an independent security audit.

## Known limitations
- No privilege escalation (no sudo, no password prompt). Non-admin users must run the shown `lpadmin` command themselves.
- Printer options are changed at **user level** only (`lpoptions`, stored in `~/.cups/lpoptions`). System wide option defaults (`lpadmin -o`) are not implemented.
- CUPS marks printer drivers (PPDs) as deprecated. `lpadmin` prints a warning, but they still work in the current macOS.
- A driver change cannot be undone automatically. The old values are written to the command log so you can restore them by hand.
- Custom media sizes (`Custom.WIDTHxHEIGHT`) are shown but cannot be edited.
- The test label is a simple PDF that is scaled with `fit-to-page`. How it looks on the label depends on the driver.
- Tested on hardware with a DYMO LabelWriter 450 Turbo (USB) and a Brother QL-820NWB (USB and Wi-Fi). Adding a printer was tested on hardware with IPP Everywhere over Wi-Fi; adding with a vendor driver, Cancel All Jobs and Resume Printer are covered by unit tests.
- Alerts are only as good as what the driver reports. The DYMO LabelWriter 450 Turbo (USB) often reports `offline-report` although it is connected and prints fine (see the Troubleshooting screenshot).
- The CUPS log only contains warnings and errors (`LogLevel warn` in `cupsd.conf`). NeoLabel does not change the log level.
- The printer picture in the list comes from the driver. Drivers that name no picture show a plain printer symbol.
- Without App Sandbox (see Sandbox note). The v1.0.0 release is not notarized. Notarization only happens when the release workflow has signing secrets (see Releases).

## Credits
- The app icon and the four custom setting icons (Media Size, Continuous Paper, Halftoning, Test Print) were generated with AI (Google Gemini) and then resized for the app.
- All other icons are SF Symbols from Apple. Printer pictures in the list are provided by the installed printer drivers.

## License
MIT License, see [LICENSE](LICENSE). Copyright © 2026 nebura7.
