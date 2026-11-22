# Power Watch

Power Watch is a macOS menu bar app. It shows the power (watts) that the charger supplies to a MacBook. It shows the power now and during a period of time.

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

- **Menu bar:** Shows the power now. When the charger is disconnected, it shows the battery charge (%). Click it to see a short summary and a small chart.
- **Main window:**
  - **Power coming in:** The total power from the charger.
  - **Into battery** (green): The power that goes to the battery.
  - **Running the Mac** (orange): The power that the Mac uses. The green value and the orange value together equal the total.
  - **Peak in:** The highest power since the app started.
  - **Chart:** The power during the last 1 minute to 6 hours. Move the pointer on the chart to see the values.
  - **Battery:** The charge (%), the battery health and the number of charge cycles.

Power Watch starts when you log in. It shows only in the menu bar. To stop this, set **Open at login** to off in the menu bar panel.

## Resource use

- When the window is closed, Power Watch uses approximately 0–1% of the CPU.
- When the window is closed, it reads the battery data one time every 5 seconds. When the window is open, it reads the data one time every second.
- Power Watch does not use the network. It does not collect data.
- Power Watch keeps the chart data for 6 hours. When you quit the app, it deletes the data.

## Requirements

- A Mac with a battery (MacBook)
- macOS 14 Sonoma or later
- Apple silicon or Intel processor

## Build from the source code

Xcode is necessary.

```bash
./build.sh      # build the app and install it in ~/Applications
./package.sh    # build the disk image in dist/
```

The source code is in one SwiftUI file: [`Sources/PowerWatch.swift`](Sources/PowerWatch.swift).

## License

MIT
