# Power Watch

Power Watch is a macOS menu bar app for MacBooks. It shows the power (watts) that the charger supplies and how the Mac uses it. It also keeps the Mac awake for AI agents, also with the lid closed.

![Power Watch window](docs/screenshot.png)

## Download

**[Download the disk image (.dmg)](https://github.com/GrantWinns/power-watch/releases/latest)**

1. Open the `.dmg` file.
2. Drag **Power Watch** to **Applications**.
3. Open Power Watch from Applications or from Spotlight.

### First start: macOS stops the app

Power Watch does not have an Apple registration. Thus, macOS shows this message: *"Apple could not verify Power Watch"*.

To open the app:

1. Click **Done**.
2. Open **System Settings → Privacy & Security**.
3. Scroll down to the message *"Power Watch was blocked"*.
4. Click **Open Anyway**.
5. Type your Mac password.
6. Click **Open Anyway** again.

Do this procedure one time only.

## Function

### Power

- **Menu bar:** Shows the power now. You can select a different value in Settings (power that the Mac uses, battery charge, or both).
- **Power coming in:** The total power from the charger. The bar below it shows the part that the Mac uses (orange), the part that goes into the battery (green) and the unused charger power (gray).
- **Charger:** The charger rating (for example 96 W) and the voltage and current that the Mac and the charger agreed on (for example 20 V · 4.8 A).
- **Energy in / Energy used:** The energy (Wh) since you connected or disconnected the charger.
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

Select a mode in the **Keep awake** menu (main window or menu bar panel):

| Mode | Function |
| --- | --- |
| Off | The Mac sleeps normally. |
| While AI agents work | The Mac stays awake while an AI agent works. When no agent works for 10 minutes, the Mac can sleep again. |
| For 1 / 3 / 8 hours | The Mac stays awake for this time. |
| Until I turn it off | The Mac stays awake until you select **Off**. |

### Backpack mode (lid closed)

macOS sleeps when you close the lid. **Backpack mode** stops this. AI agents continue to work, and the Mac stays connected to Wi-Fi or to your phone hotspot. You can close the Mac and put it in your bag.

1. Connect the Mac to your phone hotspot. (On home or office Wi-Fi, the Mac goes offline when you leave.)
2. Select a **Keep awake** mode.
3. Set **Backpack mode** to on.
4. Type your Mac password. (macOS asks for it each time.)
5. Close the lid.

Power Watch turns sleep on again automatically when:

- you set Backpack mode to off, or you select **Off**
- the time of the mode ends
- no AI agent works for 10 minutes (mode **While AI agents work**)
- the battery charge decreases to 15% (on battery power)
- the Mac gets too hot
- Power Watch quits or stops

If the lid is closed at that time, the Mac goes to sleep immediately.

When Keep awake is on, the menu bar shows a cup. When Backpack mode is on, it shows a backpack.

If Backpack mode is on and the Mac is not on a phone hotspot, Power Watch shows a red warning in the window and the menu bar panel, adds a Wi-Fi warning icon to the menu bar, and sends one notification. The warning stays until you connect to a hotspot or set Backpack mode to off. You can turn off this warning in Settings.

Hold the pointer on the ⓘ icons next to **Keep awake** and **Backpack mode** to see a short explanation.

### Remote control

You can control Keep awake without the window: from a terminal, a script, Shortcuts or an AI agent.

```sh
alias powerwatch="$HOME/Applications/Power Watch.app/Contents/Resources/powerwatch"

powerwatch awake 8h       # off | agents | 1h | 3h | 8h | always
powerwatch backpack on    # on | off
powerwatch off            # Keep awake and Backpack mode off
powerwatch status         # print the state
```

Each command prints the new state. The commands use links, which also work in Shortcuts and in `open`:

| Link | Function |
| --- | --- |
| `powerwatch://awake/8h` | Sets the Keep awake mode (`off`, `agents`, `1h`, `3h`, `8h`, `always`). |
| `powerwatch://backpack/on` | Sets Backpack mode to `on` or `off`. |
| `powerwatch://off` | Sets Keep awake and Backpack mode to off. |

A link starts Power Watch if it does not run. Power Watch writes its state to `~/Library/Application Support/Power Watch/status.json` after each change.

Backpack mode still asks for your Mac password on the Mac. A link cannot skip this. Thus, set Backpack mode to on before you walk away. Keep awake modes do not need a password.

**CAUTION:** A Mac that works in a closed bag can get hot. Do not keep a very busy Mac in a closed bag for a long time.

If sleep stays off (for example, after a restart), Power Watch shows a warning. Click **Turn sleep on**.

You can change the battery limit, the agent idle time and the display setting in **Settings** (⌘,).

### Alerts

In **Settings**, you can turn on these alerts:

- **The charger is too weak:** The charger is connected, but the battery charge decreases. Use a charger with more watts.
- **The battery charge is at 80%** (or 85, 90, 95, 100%): You can disconnect the charger.

### History and export

- Power Watch keeps 24 hours of data on your Mac. The data stays after you quit the app. You can turn this off in Settings.
- **Export CSV** (⌘E or the button in the window) saves the data as a CSV file.

### Open at login

Power Watch starts when you log in. It shows only in the menu bar. To stop this, set **Open at login** to off in **Settings**.

## Resource use

- When the window is closed, Power Watch uses approximately 0–1% of the CPU. It reads the battery data one time every 5 seconds.
- When the window or the menu bar panel is open, it reads the data one time every second.
- The AI agent scan occurs one time every 5 seconds. It takes approximately 1 ms.
- Power Watch does not send data. The history file is in `~/Library/Application Support/Power Watch/`.

## Requirements

- A Mac with a battery (MacBook)
- macOS 14 Sonoma or later
- Apple silicon or Intel processor (the charger and AI agent power values need Apple silicon)

## Build from the source code

Xcode is necessary.

```bash
./build.sh      # build the app and install it in ~/Applications
./package.sh    # build the disk image in dist/
```

The source code is in [`Sources/`](Sources/):

| File | Contents |
| --- | --- |
| `Reader.swift` | Reads the battery and charger data from IOKit |
| `Monitor.swift` | Samples, session totals, alerts, history file |
| `Agents.swift` | Finds AI agent processes and measures their power |
| `Awake.swift` | Keep awake and Backpack mode |
| `Remote.swift`, `Tools/powerwatch` | Remote control: `powerwatch://` links, status file, command |
| `MainView.swift`, `MenuBar.swift`, `SettingsView.swift`, `AwakeViews.swift`, `Components.swift` | User interface |
| `App.swift` | App start, windows, menu commands |

## License

MIT
