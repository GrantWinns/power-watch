# Power Watch

Power Watch shows where your MacBook’s power goes. Track charger input, battery draw and local AI agent activity in the menu bar or dashboard. Keep your Mac awake for a set time or while agents work.

![Power Watch dashboard showing live charger input, battery charge, agent activity and power history](docs/screenshot.png)

<details>
<summary>Menu bar panel</summary>

<img src="docs/menu.png" width="340" alt="Quick Controls showing live watts, a five-minute chart, Persistent and Backpack mode">

</details>

*Screenshots use sample readings.*

## Download

**[Download the disk image (.dmg)](https://github.com/GrantWinns/power-watch/releases/latest)**

1. Open the `.dmg` file.
2. Drag **Power Watch** to **Applications**.
3. Open Power Watch from Applications or from Spotlight.

### First launch

These open-source builds use ad hoc signatures. macOS may ask you to approve a downloaded build. Only continue if you trust the source.

If macOS blocks the first launch, follow these steps.

1. Click **Done**.
2. Open **System Settings → Privacy & Security**.
3. Scroll down to the message *"Power Watch was blocked"*.
4. Click **Open Anyway**.
5. Type your Mac password.
6. Click **Open Anyway** again.

### Updates

Starting with 1.2.0, Power Watch checks the [latest stable GitHub release](https://github.com/GrantWinns/power-watch/releases/latest) daily. For older versions, install a build that includes the checker once to begin receiving updates.

- When a new version is available, macOS can show a notification. Click it to view **Settings → Updates**. The app requests notification permission when needed.
- The dashboard, menu bar panel and Settings show the update even if you dismiss the notification, restart offline or disable macOS notifications.
- **Download** opens the official disk image in your browser. Quit Power Watch, open the disk image and replace your existing copy. If the release has no matching disk image, **View Release** opens the release page instead.
- Use **Power Watch → Check for Updates** anytime. Turn off automatic checks in **Settings → Updates** to check only on demand.

## Function

### Quick Controls

Click the watts in the menu bar to see live power, battery charge, the last five minutes of activity and the current sleep settings. The panel stays available after you close the dashboard. In Power Watch, you can also press **⇧⌘P** or click the **Quick Controls** toolbar button.

- **Persistent** keeps your Mac awake until you turn it off or a safety limit is reached.
- **Backpack** lets the Mac keep running with the lid closed. It uses the selected mode, defaulting to **Agents** if no mode is active. To run indefinitely with the lid closed, select both **Persistent** and **Backpack**.
- If you turn off **Persistent** while **Backpack** is active, the Mac switches to **Agents**. Select **Off** to end both.
- Select **1h**, **3h** or **8h** for a timer. The panel shows the end time.

### Power

- **Menu bar** shows battery draw when unplugged and charger input when plugged in. If charger telemetry is unavailable, it shows the charge percentage. In **Settings → General** you can also choose Mac usage, charge, both live power and charge, or just the icon.
- **Charger input:** The total power from the charger. The bar below it shows the part that the Mac uses (orange), the part that goes into the battery (green) and the unused charger power (gray).
- **Charger:** The charger rating (for example 96 W) and the voltage and current that the Mac and the charger agreed on (for example 20 V · 4.8 A).
- **Energy in / Used:** The energy (Wh) since you connected or disconnected the charger.
- **Peak:** The highest power since you connected or disconnected the charger.
- **Chart:** The power during the last 1 minute to 24 hours. Move the pointer on the chart to see the values. The dashed line shows the average. Keyboard: **⌘1** to **⌘6** select the period.
- **Battery:** The charge, the health, the capacity (mAh) and the number of charge cycles.

### AI agents

Power Watch finds AI agents that run on the Mac: Claude Code, Codex, Gemini CLI, Cursor Agent, OpenCode, Aider, Goose, Ollama, LM Studio, llama.cpp and MLX. It shows:

- the power that each agent uses, with the tools and commands that the agent starts
- if each agent works now (green dot) or waits (gray dot)
- a purple line on the chart

The power is an estimate from the processor. Agents that use a model in the cloud use little power on the Mac. Builds and tests that an agent starts use more.

### Keep awake

The dashboard’s **Keep awake** menu and Quick Controls share the same modes.

| Mode | Function |
| --- | --- |
| Off | The Mac sleeps normally. |
| While AI agents work | The Mac stays awake while an AI agent works. When no agent works for 10 minutes, the Mac can sleep again. |
| For 1 / 3 / 8 hours | The Mac stays awake for this time. |
| Until I turn it off | The Mac stays awake until you select **Off**. |

### Backpack mode (lid closed)

Backpack mode keeps your Mac awake with the lid closed. A network connection is still needed for cloud agents. Keep your Mac ventilated and monitor its temperature.

1. Connect to a network. If you plan to leave Wi-Fi range, connect to a phone hotspot first.
2. Select a **Keep awake** mode.
3. Set **Backpack mode** to on.
4. On first use, approve the Backpack helper in the macOS administrator dialog. After setup you can switch Backpack mode on and off without re-entering a password, even after restarting Power Watch.
5. Check the sleep and network indicators before closing the lid.

**Settings → Backpack** also offers setup, repair and removal. Turn off Backpack mode before removing the helper or uninstalling the app. The helper is limited to one macOS account and the approved app build. A different build or account needs fresh approval. Power Watch never stores your password.

Power Watch turns sleep on again automatically when:

- you set Backpack mode to off, or you select **Off**
- the time of the mode ends
- no AI agent works for 10 minutes (mode **While AI agents work**)
- the battery reaches the cutoff (15% by default, adjustable in Settings)
- the Mac gets too hot
- Power Watch quits, crashes or stops renewing its session for 60 seconds

The system helper verifies the signed Power Watch client. It handles lid sleep and can request a Wi-Fi configuration refresh for the current session when the user enables recovery. It restores normal sleep when the session ends. It leaves a pre-existing sleep override alone. A separate **Restore sleep** action is available for manual recovery and may require administrator approval.

If the lid is already closed when the session ends, the helper asks macOS to sleep immediately.

The menu bar shows a cup for Keep awake, a backpack for Backpack mode and a warning triangle when a monitored connection or power issue needs attention.

### Backpack checks and overnight reports

Open **Settings → Backpack** to check your connection before leaving the Mac unattended. The menu bar and dashboard show the network type and the latest internet check separately.

- **Internet checks** run only during Backpack mode or when you choose **Check Now**. Power Watch sends a small HTTPS request to Apple's captive.apple.com about once a minute and tries Google's www.gstatic.com if needed. No readings or agent details are sent. Checks reject redirects and unexpected content. Two failed rounds trigger an offline warning. Checks retry automatically with increasing delays up to one minute. A successful check means that a test endpoint responded. Individual services can still be unavailable.
- **Automatically refresh Wi-Fi** is optional. After two continuous minutes of failed checks with an active Wi-Fi route, the helper can ask macOS to retry network configuration. It accepts no interface name or command from the client. It only targets the primary built-in Wi-Fi interface, skips missing, conflicting and tunnel routes, and retries sustained eligible outages at most once per 15 minutes. A fresh two-minute observation is required after a sampling gap or loss of an eligible route. The timeline records whether a request was sent. The app never cycles the radio, changes DNS, disables VPNs or restarts agents.
- **Track Codex and Claude connections** is opt-in. While Backpack is active, the app looks for new Codex desktop PubSub and Claude Remote Control connection events in their local operational logs. The latest observed event can be stale. Unknown means there is no supported signal, including when tracking is off. Brief interruptions between samples may be missed. Power Watch doesn't read conversation history, retain log lines or determine whether tasks completed.
- **Power alerts** warn when external power disappears for 10 seconds or the battery loses charge during sustained discharge on a charger. Enable **Warn if Backpack starts on battery** when you expect to be plugged in. The phone hotspot reminder is optional.
- **Report** opens from Quick Controls, the dashboard, Settings or **⇧⌘R**. Choose the last 24 hours or **Overnight** (8 PM to 9 AM local time). Hover over the timeline to compare internet access, power and both agent signals. The timeline spans the selected report period. Confirmed stops show as Not monitoring; other gaps show as No readings (not proof of either downtime or successful connectivity). Neither counts as recorded time. A morning notification is available during the 9 AM hour when Backpack is active and at least an hour was recorded overnight.
- Reports contain timestamps, battery percentages, lid position, connection states, power source and Wi-Fi refresh outcomes. **Settings → General → History** controls local storage of the last 24 hours and deletes both power history and reports. With saving off, data stays in memory until you quit. The CSV export covers the power chart.

### Remote control

You can control Keep awake without the window: from a terminal, a script, Shortcuts or an AI agent.

```sh
alias powerwatch="$HOME/Applications/Power Watch.app/Contents/Resources/powerwatch"

powerwatch awake 8h       # off | agents | 1h | 3h | 8h | always
powerwatch backpack on    # on | off
powerwatch off            # Keep awake and Backpack mode off
powerwatch status         # print the state
```

Each command reports the app’s state. Check `backpack` to confirm activation and `backpackSetup` to confirm that the helper is installed. The commands use links, which also work in Shortcuts and in `open`:

| Link | Function |
| --- | --- |
| `powerwatch://awake/8h` | Sets the Keep awake mode (`off`, `agents`, `1h`, `3h`, `8h`, `always`). |
| `powerwatch://backpack/on` | Sets Backpack mode to `on` or `off`. |
| `powerwatch://off` | Sets Keep awake and Backpack mode to off. |

A link starts Power Watch if it does not run. Power Watch writes its state to `~/Library/Application Support/Power Watch/status.json` after each change.

Set up the helper inside Power Watch before using a link. Because links can come from websites, enabling Backpack mode or changing an active Backpack session via a link requires a local confirmation click. Links cannot install the helper. The normal in-app toggle needs no confirmation after setup.

### Alerts

In **Settings**, you can turn on these alerts:

- **Charger is too weak** warns when the Mac drains the battery while plugged in.
- **Battery reaches** notifies you at the selected threshold (80%, 85%, 90%, 95% or 100%).

### History and export

- Power Watch keeps 24 hours of data on your Mac. The data stays after you quit the app. You can turn this off in Settings.
- **Export CSV** (⌘E or the button in the window) saves the data as a CSV file.

### Open at login

Power Watch starts when you log in. It shows only in the menu bar. To stop this, set **Open at login** to off in **Settings**.

## Resource use

- When the window is closed, Power Watch uses approximately 0–1% of the CPU. It reads the battery data one time every 5 seconds.
- When the window or the menu bar panel is open, it reads the data one time every second.
- The AI agent scan occurs one time every 5 seconds. It takes approximately 1 ms.
- Power history and agent activity stay local. Update checks contact the public GitHub Releases API without including your readings or agent details. The history file is in `~/Library/Application Support/Power Watch/`.

## Requirements

- A Mac with a battery (MacBook)
- macOS 14 Sonoma or later
- Apple silicon or Intel processor (the charger and AI agent power values need Apple silicon)

## Build from the source code

Install Xcode and its command-line tools. Run these commands from the repository root.

- **Build and test** with `make check`. This creates a universal app and runs all six test suites without installing the app or stopping a running session.
- **Create a local ZIP** with `make archive`. It runs the checks, extracts a copy to verify its signature and saves the ZIP in `dist/`. No disk image or Finder session is needed.
- **Send a committed change for review** with `make ship` on a clean `codex/*` branch. It runs the local checks, pushes the tested commit to the same branch on origin, and confirms its SHA. It leaves commits, merges and public releases up to you. Use your existing Git credentials, or sign in once with `gh auth login` and configure Git with `gh auth setup-git`.
- **Download a review build** from the macOS run in the repository’s Actions tab. Pushes to `codex/*` and `main` trigger a clean build and tests on macOS. A passing run saves a verified, ad hoc signed disk image for seven days. Pull requests targeting main run the same checks without uploading an artifact. These checks use no developer certificate or repository secrets.

For individual steps, use the scripts below.

```bash
zsh ./build.sh --no-install  # build the universal app with its embedded helper
zsh ./Tests/backpack.sh      # test the lease and installer without admin privileges
zsh ./Tests/quick-controls.sh  # test controls, report retention and recovery timing
zsh ./Tests/internet.sh         # exercise probes and retries with simulated responses
zsh ./Tests/backpack-power.sh   # simulate charger loss, drain and recovery
zsh ./Tests/agent-connections.sh  # test synthetic desktop connection events
zsh ./Tests/updates.sh       # test release checks and notifications offline
zsh ./build.sh               # build and install in ~/Applications
zsh ./package.sh             # build the disk image in dist/ with a Finder layout
zsh ./package.sh --ci        # verify and package without mounting or opening Finder
```

For release notifications, publish a stable GitHub release tagged `vX.Y.Z` or `X.Y.Z` with the matching `PowerWatch-X.Y.Z.dmg` from `package.sh`. A branch or tag on its own does not trigger an update. The app never runs downloaded code automatically.

The app source is in [`Sources/`](Sources/). The separate [Backpack helper](Backpack/) is signed before the app so that the installer can verify the exact binary. The launch daemon and executable are installed only with local approval at `/Library/LaunchDaemons/local.powerwatch.backpack.plist` and `/Library/PrivilegedHelperTools/local.powerwatch.backpack`.

| File | Contents |
| --- | --- |
| `Reader.swift` | Reads the battery and charger data from IOKit |
| `Monitor.swift` | Samples, session totals, alerts, history file |
| `Agents.swift` | Finds AI agent processes and measures their power |
| `Awake.swift`, `BackpackInstaller.swift`, `BackpackProtocol.swift` | Keep awake, helper setup and communication |
| `BackpackMonitor.swift`, `InternetCheck.swift`, `AgentConnections.swift`, `BackpackPower.swift` | Connectivity, power checks and alerts |
| `BackpackHistory.swift`, `ReportView.swift` | Local 24-hour timeline and overnight report |
| `Updates.swift`, `UpdateViews.swift` | GitHub release checks, saved update state, notifications and download controls |
| `Remote.swift`, `Tools/powerwatch` | Remote control: `powerwatch://` links, status file, command |
| `MainView.swift`, `MenuBar.swift`, `SettingsView.swift`, `AwakeViews.swift`, `Components.swift` | User interface |
| `App.swift`, `QuickPanelController.swift` | App start, windows, menu commands and the native menu bar button |

## License

MIT
