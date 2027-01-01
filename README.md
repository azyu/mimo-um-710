# mimo-um-710

**English** · [Korean](README.ko.md)

Turn a MIMO UM-710 into an 800 × 480 dashboard for your Mac. Arrange widgets in the SwiftUI menu bar app or send a message from the [command line](#command-line). Both write pixels directly over USB without a virtual desktop or screen recording permission.

![Mimo sample dashboard with a clock, weather, Codex usage, Orca agents, Rex sessions and CPU, RAM and power graphs](docs/screenshots/compact.png)

## macOS app

You can build and preview a layout without a panel. The editor uses Korean labels. The steps below use keyboard shortcuts and button positions.

### Build and run

Install Homebrew and Xcode Command Line Tools with a current Swift compiler. The app requires macOS 14 or later. A newer libusb build can raise that minimum. Run these commands from the repository root.

```sh
brew install libusb
make app
open Mimo.app
```

Press **⌘O** and open [compact.json](compact.json) to see the four tiles above with sample data. The clock shows the current time in Seoul. Opening the file starts neither live collection nor USB output. To include news, try [five-widgets.json](five-widgets.json).

The Makefile defaults to the Apple Silicon Homebrew prefix. For another prefix, run `make app USB="$(brew --prefix libusb)"`. The locally signed `Mimo.app` contains libusb and its license. The build leaves the app in the project directory without installing or notarizing it.

### Edit and preview

1. Select the **Codex** tile at the top right. Drag a white handle to resize it, or drag inside the tile to move it. Press **⌘Z** to undo.
2. Use the right sidebar to set the position, size, layer order, lock, accent color and text size. Arrow keys move the selected tile by 1 px. Hold Shift for 10 px. The checkbox above the canvas snaps drags to an 8 px grid.
3. Use **+** in the right sidebar to rotate multiple widgets in the same tile. The arrows change their order. The shared interval defaults to 20 seconds.
4. Press **⌘S** to save and apply the draft. While you edit, a connected panel keeps showing the last applied layout.

![The top of the editor canvas with eight resize handles around the selected Codex tile](docs/screenshots/resize.png)

The four buttons above the canvas select the following layouts, from left to right.

| Layout | How it works |
| --- | --- |
| **Three rows** | Drag the dividers to adjust row heights. |
| **Grid** | Arrange four equal tiles in a 2 × 2 grid. |
| **Focus** | Put one large tile on the left and two smaller tiles on the right. |
| **Free layout** | Drag widgets from the left sidebar to add up to 16 tiles. |

In a fixed layout, drop a widget from the left sidebar onto a tile to replace its contents. Drag one tile onto another to swap them. Switching to a smaller preset can remove tiles. Use **⌘Z** to restore them.

### Preview music, weather and calendar

Press **⌘O** and open [daily.json](daily.json) to preview Now Playing, daily weather, the calendar and weekly weather in a 2 × 2 grid with sample data. For live data, press **⌘S** to apply the layout, then turn on the switch below the canvas on the right. See [Data sources](#data-sources) for permissions.

![A track in progress, hourly weather, a month with today highlighted and a seven-day forecast](docs/screenshots/daily.png)

### Waiting agents

Both `compact.json` and `five-widgets.json` enable the two checkboxes near the bottom of the right sidebar. The first pins the agents widget in its tile when Orca reports a waiting or blocked agent. The second temporarily enlarges that tile on the panel. The canvas keeps its original layout. The panel returns to that layout when the wait ends.

Click the link below the checkboxes to preview two waiting agents without sending a frame.

### Send to the UM-710

1. Use the sliders button at the bottom left to check the [data sources](#data-sources). Live weather sends the configured coordinates to Open-Meteo. Press **Return** to confirm changes, then **⌘S** to apply them.
2. To check live data without writing to USB, turn on the switch below the canvas on the right. It uses the applied settings. If the draft changes which sources to query, the canvas shows sample data until you apply it.
3. Connect the UM-710. Stop any other client using it, including the CLI dashboard. Quit DisplayLink Manager if it holds the USB interface.
4. Click **▶** at the top right. This saves any pending edits, starts live collection and replaces the panel contents. Click **■** to stop and restore the previous preview mode. The last frame may remain on the panel.

Closing the editor leaves output running. Use the Mimo menu bar item to reopen the editor, reconnect, stop or quit. Mimo retries a failed USB connection after 4 seconds and reconnects when the Mac wakes.

### Files

**⌘O** imports an app layout or a [three-row CLI configuration](#dashboard) into the draft. The app never opens the CLI's private `config.json` automatically.

| File | Purpose |
| --- | --- |
| `~/Library/Application Support/Mimo/layout.json` | Last applied layout |
| `previous.json` in the same directory | Previous valid layout |
| `unreadable-<id>.json` in the same directory | Copy of an unreadable file before Mimo saves a replacement |

The export menu next to the folder icon saves the draft. Its first item preserves the version 1 `canvas`, appearance, rotation and waiting settings. The second item is available only in three-row mode. It exports a CLI configuration without app-only settings. **Both exports contain the configured weather coordinates.** Review them before sharing.

## Command line

With the same build tools and libusb installed, run the offline self-test from the repository root.

```sh
make
./mimo --self-test
```

A successful self-test exits silently and needs no display. For a nonstandard Homebrew prefix, use `make USB="$(brew --prefix libusb)"`.

**The commands below write to the panel.** Stop output in the app first. Run one command at a time. Press **Ctrl+C** to stop a dashboard.

| Command | Result |
| --- | --- |
| `./mimo "Hello"` | Display a single UTF-8 message |
| `date \| ./mimo` | Display text from standard input |
| `./mimo ""` | Clear the panel |
| `./mimo dashboard` | Load `config.json` from the current directory if present, otherwise use the defaults |
| `./mimo dashboard --config news.json` | Show [news](news.json) in the middle row |
| `./mimo dashboard --config mixed.json` | [Rotate widgets](mixed.json) in the middle and bottom rows |

## Dashboard

The CLI accepts three rows. The free layouts [compact.json](compact.json) and [five-widgets.json](five-widgets.json) and the grid [daily.json](daily.json) work only in the app. You can use any [widget name](#data-sources) in a CLI row.

Start with [config.example.json](config.example.json) for your private `config.json`. An explicit `--config` file replaces the local configuration. Missing settings use built-in defaults. Restart the CLI dashboard after editing a file.

```json
{
  "layout": {
    "top": "clock-weather",
    "middle": ["agents", "news"],
    "bottom": ["system", "codex"]
  },
  "heights": [80, 200, 200],
  "rotate": 20
}
```

This example keeps the clock visible. Every 20 seconds the middle row switches between agents and news, and the bottom row switches between system graphs and Codex usage. Each row accepts one widget name or an ordered list of distinct names. The default rows are `clock-weather`, `agents` and `system`.

| Setting | Default | Allowed values |
| --- | --- | --- |
| `heights` | `[80, 200, 200]` | Three integers from 40 to 400 px, totaling 480 |
| `rotate` | 20 | 1–86400 seconds between widget changes |
| `news.category` | `top` | `top`, `nation`, `world`, `business`, `technology`, `science`, `sports` |
| `news.limit` | 10 | 1–100 headlines |
| `news.refresh` | 300 | 60–86400 seconds between requests |
| `news.rotate` | 10 | 1–86400 seconds of visible time per page of up to 5 headlines |
| `system.interval` | 2 | 1–60 seconds per sample |
| `system.metrics` | `["cpu", "ram", "power"]` | Choose one or more of `cpu`, `gpu`, `ram`, `power` and `temp` in display order, without duplicates |
| `calendar.showEvents` | `false` | Set to `true` to show event titles and times in the calendar widget |

## Data sources

The app starts collection when you enable live preview or USB output. The CLI starts it with `dashboard`. Only widgets in the applied layout collect data. A rotating widget keeps collecting while hidden. A dash indicates an unavailable reading.

| Widget | Source and behavior |
| --- | --- |
| `clock-weather` | Shows Korea Standard Time and current weather. |
| `weather-daily` | Shows the current temperature, today's low and high, and six hourly forecasts with precipitation chances starting at the next full hour. |
| `weather-weekly` | Shows daily conditions, lows, highs and precipitation chances for seven days starting today. |
| `now-playing` | Mimo reads the track title, artist and playback position from the running Music app on your Mac every 2 seconds. It needs macOS Automation permission and never launches Music. A music note replaces missing artwork. Long titles scroll in one-second steps during playback unless Reduce Motion is on. Pausing keeps the track visible and turns the filled part of the progress bar white. Stopping clears it. |
| `calendar` | Highlights today in a monthly calendar without requiring permission. If you enable events, Mimo checks every 15 seconds for up to 3 events in progress or starting in the next 7 days. |
| `agents` | `orca` counts working, waiting and completed agents across local and paired environments. Blocked agents count as waiting. `rex` counts local sessions, windows and panes every 30 seconds. |
| `system` | [macmon](https://github.com/vladkens/macmon) reports frequency-adjusted CPU and GPU usage, used RAM, system power and average CPU temperature (`TEMP`, °C). Graphs show up to 30 samples. Only the power scale adjusts to recent peaks. |
| `codex` | `codexbar` checks 5-hour and weekly usage and reset times every 5 minutes. |
| `news` | [Google News Korea](https://news.google.com/rss?hl=ko&gl=KR&ceid=KR:ko) supplies headlines in Korean. The app fits the page to the tile. If a refresh fails, Mimo keeps the last successful feed in memory. |
| `geeknews` | Shows titles from the [GeekNews feed](https://news.hada.io/rss/news) in newest-first order. Open [geeknews.json](geeknews.json) in the app to see both news widgets side by side. |

Both news widgets use `news.limit`, `news.refresh` and `news.rotate`. Each advances its own page while visible. `news.category` applies to Google News.

**Permissions.** Click the sliders button at the bottom left to open data settings. The first section lists Music automation and full access to calendars, in that order.

- A **minus sign** means the permission is unused. This happens when the draft lacks the corresponding widget or when upcoming events are off for the calendar.
- An **orange question mark** means Mimo needs permission. Click the button on the right to request access now, or wait for Mimo to ask when the widget first collects live data.
- A **red ×** means access was denied. Click the button on the right to open System Settings. Mimo checks access again when you return.

Pressing **Esc** to cancel does not revoke permissions already granted in macOS.

**Calendar events.** In data settings, turn on the option below the calendar permission to show upcoming events. Press **Return**, then **⌘S** to apply the change. Mimo never edits events. Event titles can remain on the panel after you stop output.

**Weather widgets.** Mimo sends the configured coordinates to [Open-Meteo](https://open-meteo.com/) about every 10 minutes. All active weather widgets share one request. Mimo uses Korea Standard Time and maps weather codes to SF Symbols. Weather data is licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

Install optional commands on your `PATH` for the widgets you use. For system graphs, run `brew install macmon`. Mimo was tested with macmon 0.13.0.

**System graphs.** Click the sliders button at the bottom left. Select **GPU** and **TEMP**, then press **Return** and **⌘S**. To display all five graphs in the order shown below, use the `system.metrics` list from [config.example.json](config.example.json).

![Sample graphs for CPU and GPU usage, RAM, system power and average CPU temperature](docs/screenshots/system.png)

**Orca polling.** Mimo polls each host independently, waiting 15 seconds after an active response or 60 seconds after an idle one. New work on an idle host may take a minute to appear. Failed requests retry after 15, 30, 60 and then 120 seconds. A partial count means some hosts are missing. Mimo refreshes the paired environment list every 5 minutes.

**Weather location.** The default is Gangnam-gu, Seoul. To change it, set all three fields in the selected JSON file. The label controls the displayed name. The coordinates determine the forecast. Mimo ignores `location.local.h`.

```json
{
  "weather": {
    "location": "Gangnam-gu, Seoul",
    "latitude": 37.5172,
    "longitude": 127.0473
  }
}
```

## Hardware

Mimo was tested on Apple Silicon with a Nanovision MIMO UM-710 identified as `17e9:401a`. One Mini-B cable carries power and display data. Hanwha notes that some setups require two USB ports on the computer. The driver checks the USB ID, interface, EDID checksum and display timing before enabling the panel. Other models and revisions remain untested. The exact DisplayLink chip model is unknown.

### Published UM-710 specifications

| Property | Specification |
| --- | --- |
| Panel | 7-inch (17.78 cm) color LCD, 800 × 480 pixels (WVGA), 5:3 |
| Active area | 152.4 × 91.4 mm, 0.1905 mm pixel pitch |
| Panel colors | 16.7 million |
| Maximum brightness | 350 cd/m² |
| Contrast | 400:1 |
| Viewing angles | 65° left and right, 60° up, 50° down |
| Response time | 20 ms typical, 30 ms maximum |
| Input | USB 2.0 High Speed, 5-pin Mini-B |
| Power | 5 V USB bus power. The series manual lists 2–4.5 W across models. |
| Dimensions with stand | 195 × 97.5 mm, roughly 180–210 mm tall with the display mounted |

Sources include the [Nanovision user manual, page 19](https://www.manualslib.com/manual/2739202/Nano-Vision-Mimo-Um-710.html?page=19) and [Hanwha Japan's UM-710 product sheet](https://www.hanwha-japan.com/products/um710/). They report different weights and maximum heights. The dimensions above are approximate.

### USB and display timing on the tested unit

| Property | Observed value |
| --- | --- |
| USB manufacturer and product | `DisplayLink` / `nanovision MiMo` |
| Vendor ID and product ID | `0x17e9` / `0x401a` |
| USB specification / device revision | `bcdUSB 0x0200` / `bcdDevice 0x0007` |
| Interface 0 | Vendor-specific (0xff), bulk OUT `0x01`, interrupt IN `0x82` |
| Interface 1 | HID (0x03), one endpoint. Mimo leaves it alone. |
| EDID pixel clock | 33 MHz |
| Horizontal timing | 800 active + 40 front porch + 128 sync + 88 back porch = 1,056 pixels |
| Vertical timing | 480 active + 1 front porch + 3 sync + 21 back porch = 505 lines |
| Nominal refresh | 33,000,000 / (1,056 × 505) ≈ 61.88 Hz |

The panel refreshes independently of USB updates. The dashboard updates the clock every second. When tile positions and sizes stay the same, the app redraws only widgets whose content has changed. The shared USB driver sends changed 200-pixel blocks in batches of up to 32. A full RGB565 frame (65,536 colors) contains 768,000 bytes before command headers.

The USB implementation follows the [Linux DRM udl protocol and display timing code](https://github.com/torvalds/linux/tree/v6.6/drivers/gpu/drm/udl).

## Verification

Run these checks from the repository root without a panel. The tests cover the CLI, USB packet encoding, layout import and export, editing, rendering, rotation and waiting behavior.

```sh
make test
.build/mimo/Tests --screenshots
```

The test runner prints `Mimo tests passed`. The second command writes sample PNGs to `.build/mimo/`.

**Hardware test.** Stop other panel clients before running `.build/mimo/Tests --panel`. It writes all four layouts to the UM-710, checks repeated frames, exercises live system metrics and reconnection, and leaves a static sample on the panel.
