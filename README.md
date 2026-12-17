# mimo-um-710

Turn a MIMO UM-710 into a standalone 800 × 480 dashboard on macOS. The CLI sends RGB565 pixels directly over USB. It needs no virtual desktop or screen recording permission.

![MIMO dashboard with weather for Gangnam-gu, Seoul, Orca agents, Rex sessions and system metrics](dashboard.png)

## Hardware

The Nanovision MIMO UM-710 is a 7-inch USB LCD. A single Mini-B connector carries both power and display data. The CLI draws directly into the display controller's framebuffer, so the Mac's pointer and windows stay on the desktop.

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
| Interface 1 | HID (0x03), one endpoint. The CLI leaves it alone. |
| EDID pixel clock | 33 MHz |
| Horizontal timing | 800 active + 40 front porch + 128 sync + 88 back porch = 1,056 pixels |
| Vertical timing | 480 active + 1 front porch + 3 sync + 21 back porch = 505 lines |
| Nominal refresh | 33,000,000 / (1,056 × 505) ≈ 61.88 Hz |

The panel refreshes independently of USB updates. The dashboard updates the clock every second and reuses the rest of the image until the minute or data changes. It sends changed 200-pixel blocks in batches of up to 32. A full RGB565 frame (65,536 colors) contains 768,000 bytes before command headers.

The CLI checks the USB ID, interface, EDID checksum and timing before enabling the display. Other MIMO models and panel revisions remain untested. The exact DisplayLink chip model is unknown.

## Build and run

Tested on Apple Silicon with a DisplayLink device identified as `17e9:401a`. The program checks the panel timing before sending pixels. Quit DisplayLink Manager if it holds the USB interface.

Install Xcode Command Line Tools and Homebrew, then run these commands.

```sh
brew install libusb macmon
make
./mimo --self-test
./mimo dashboard
```

The self-test runs without a monitor. Press Ctrl+C to stop dashboard updates.

To display a single message, pass UTF-8 text as an argument or pipe it to the CLI.

```sh
./mimo "안녕하세요"
date | ./mimo
./mimo ""
```

An empty message clears the panel.

## Dashboard

Run these commands from the project directory. Restart the dashboard after editing a file.

```sh
./mimo dashboard                      # config.json or built-in defaults
./mimo dashboard --config news.json   # News instead of agent counts
./mimo dashboard --config mixed.json  # Rotate the middle and bottom widgets
```

Use [config.example.json](config.example.json) as a starting point for your private `config.json`. An explicit file replaces the local file. Missing settings use built-in defaults. The default layout shows `clock-weather`, `agents` and `system` in 80, 200 and 200 pixel areas.

```json
{
  "layout": {
    "top": "clock-weather",
    "middle": ["agents", "news"],
    "bottom": ["system", "codex"]
  },
  "rotate": 20
}
```

Each slot accepts one widget name or an ordered array of distinct names. Arrays advance every `rotate` seconds (1–86400). Only widgets in the layout start collectors. Rotating widgets keep collecting while hidden.

`heights` sets the top, middle and bottom areas in pixels. The three positive integers must total 480. The default is `[80, 200, 200]`.

| Setting | Default | Options |
| --- | --- | --- |
| `news.category` | `top` | `top`, `nation`, `world`, `business`, `technology`, `science`, `sports` |
| `news.limit` | 10 | 1–100 headlines |
| `news.refresh` | 300 | 60–86400 seconds between feed requests |
| `news.rotate` | 10 | 1–86400 seconds of visible time per group of up to four headlines |
| `system.interval` | 2 | 1–60 seconds per sample |
| `system.metrics` | `["cpu", "ram", "power"]` | Ordered subset of these metrics |

The news widget displays headlines from [Google News Korea](https://news.google.com/rss?hl=ko&gl=KR&ceid=KR:ko) at 24 pt. Each row pairs a headline with its right-aligned publisher. Long headlines end with an ellipsis. It keeps the last successful feed in memory if a refresh fails.

The clock uses Korean Standard Time. The dashboard reads the following optional commands from your PATH. A dash indicates unavailable data.

- `orca` counts agents across local and paired remote environments. Each host polls independently. After a response, the dashboard waits 15 seconds if agents are working or waiting, or 60 seconds if the host is idle. New work on an idle host may take a minute to appear. Failed hosts retry after 15, 30, 60 and then 120 seconds. **일부 집계** indicates that some hosts are missing from the total. The paired environment list refreshes every 5 minutes.
- `rex` counts local sessions, windows and panes. It waits 30 seconds between polls.
- `codexbar` supplies the optional `codex` widget with 5-hour and weekly usage and reset times.
- [macmon](https://github.com/vladkens/macmon) streams CPU usage, used RAM and system power every 2 seconds. The graphs show the last 30 samples. CPU and RAM use fixed scales. The power scale adjusts to the recent peak. Tested with macmon 0.12.3.

Weather data comes from [Open-Meteo](https://open-meteo.com/) under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The dashboard sends the configured coordinates every 10 minutes and converts weather codes into SF Symbols.

The default location is Gangnam-gu, Seoul. Set all three weather fields in the selected JSON file. The dashboard no longer reads `location.local.h`.

```json
{
  "weather": {
    "location": "서울시 강남구",
    "latitude": 37.5172,
    "longitude": 127.0473
  }
}
```

The USB implementation follows the [Linux DRM udl protocol and display timing code](https://github.com/torvalds/linux/tree/v6.6/drivers/gpu/drm/udl).
