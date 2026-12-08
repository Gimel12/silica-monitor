# Silica

Silica is a native macOS system monitor. Open **Overview** to watch CPU and GPU activity, whole-Mac power, temperatures, memory pressure and storage. Open **Apps & Services** to find which applications and background services are using resources.

![Silica Apps & Services dashboard with example readings](Artwork/apps-and-services.png)

*Example readings for the Apps & Services dashboard.*

## Build and run

Use a Mac running macOS 14 or later with the Xcode Command Line Tools installed. Install them with `xcode-select --install` if needed. The build uses the Swift compiler and the macOS SDK bundled with the tools.

```sh
git clone https://github.com/Gimel12/silica-monitor.git
cd silica-monitor
./build.sh
open build/Silica.app
```

You can also download the [source ZIP](https://github.com/Gimel12/silica-monitor/archive/refs/heads/main.zip), extract it, and run the last two commands in the extracted folder. To keep Silica, drag `build/Silica.app` into Applications. The build signs the app locally and targets the architecture of the Mac running the build.

## Using the monitor

- **Overview** shows utilization for each CPU core, GPU activity, power draw for the Mac and its compute components, memory usage and free disk space.
- **Apps & Services** lets you search and sort applications and services. CPU usage is expressed per core, so a multithreaded app can exceed 100%. Memory is reported per task, and eligible app helpers are grouped with their owning application.
- **Processor**, **Graphics** and **Neural Engine** show activity histories and the available hardware counters. Neural Engine activity is shown in watts on supported Apple silicon.
- **Memory** shows wired and compressed memory, swap usage and pressure. **Storage** shows local volume capacity, available space, and read/write activity across local devices.
- **Power & thermals** charts whole-system wattage, CPU/GPU/Neural Engine power, battery flow on laptops and the average temperature of the readable CPU and GPU sensors.

Choose **Live** to pause or resume. Charts retain up to 15 minutes of readings in memory while the app is open. Apps & Services has its own three- or five-second refresh interval and samples processes while that page is selected. Silica reads local counters without administrator access and does not send telemetry or save process lists.

## Reading per-app rankings

**Power** uses macOS energy counters. The **Compute** label covers CPU, GPU and Neural Engine energy for a resource group Silica can attribute exclusively to the displayed app or service. **CPU only** uses the CPU energy reported for that entry. Choose the CPU-only ranking to compare entries on the same basis. The whole-Mac reading also covers loads such as the display. Apple describes these counters in the [XNU CPU accounting documentation](https://github.com/apple-oss-distributions/xnu/blob/main/doc/observability/recount.md) and [resource coalition implementation](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/kern/coalition.c).

**GPU time** shows milliseconds of recorded GPU command-queue work per second. Multiple queues may overlap. A dash indicates missing access, unsupported counters or a sample still gathering its baseline.

**Memory** normally uses physical footprint. A resident-memory fallback covers protected processes. **Disk I/O** adds the bytes read and written per second where macOS provides process-level counters.

## Hardware support

The system dashboard uses Mach counters, IOKit, IOReport and the system management controller. Sensor availability depends on the Mac, its firmware and macOS. Silica displays unavailable readings as a dash or an explicit status. M5 CPU/GPU temperature sensors and whole-system, CPU, GPU and Neural Engine wattage have been tested on an M5 Pro. Intel Macs have no Apple Neural Engine. Native Liquid Glass controls are enabled on macOS 26 and later when built with Xcode 26 or newer.

## Source and acknowledgments

You may download this source, build it and run Silica on your Mac. The AppleCLPC energy channel mappings are adapted from [macmon](https://github.com/vladkens/macmon). Its [MIT license](Licenses/macmon-MIT.txt) is included in both the source tree and the app bundle.
