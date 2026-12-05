# Amiga Classic

Experimental MiSTer core for **Amiga 500, Amiga 500 Plus and Amiga 600**, with
OCS/ECS, a 68000, native Amiga SNAC inputs and LLAPI. Its menu, selectors,
configuration layout, ROM loader and disk adapters are owned by this core.
It uses the **unmodified official Main MiSTer** through generic `hps_io`.

This is source under development. Simulation and actual Quartus fit results
are recorded in [CLASSIC-VALIDATION.md](CLASSIC-VALIDATION.md). The first fits
completed but failed timing acceptance; no accepted RBF is supplied yet.
Physical boot and software compatibility remain unvalidated.

## Independent menu and host services

The identifier in `rtl/classic/menu.vh` is `AmigaClassic`. The Main process
therefore uses its ordinary `CONF_STR` machinery instead of its hardcoded
Minimig frontend. There is no modified Main binary or Amiga-specific patch
to Main in this project. The official Main still supplies its standard OSD
renderer, filesystem picker, USB input, block transfers, configuration
persistence and platform services.

The core owns these selectors:

| Menu | Items |
| --- | --- |
| Main page | Load Kickstart, DF0–DF3 ADF selectors, A600 IDE master/slave HDF selectors, Reset and apply settings |
| Machine | A500 / A500 Plus / A600; PAL / NTSC; A500 OCS / ECS; Chip, Slow and Fast RAM; RTC; A600 native IDE; one to four floppy drives |
| Controllers | USER port: USB only / LLAPI 2P / SNAC joystick / SNAC mouse; swap joystick ports; extra CD32-compatible pad buttons |
| Audio and video | Stereo separation; scandoubler effect; aspect ratio; blending; scale; digital/PWM Paula volume |
| CPU label | The actual CPU compiled into the loaded RBF |

Machine and controller changes take effect through **Reset and apply
settings**. Some video output controls use the live status value; resetting
also applies the chipset-side video and audio settings. Selecting a model
does not silently load a different ROM. Load the appropriate raw Kickstart
image explicitly. Mounting or unmounting an HDF triggers reconfiguration and
reset so the native IDE device-presence flags agree with the mounted disks.

The menu hides model-specific items. Invalid model/RAM combinations are
normalised when applied, and the applied values are returned to Main so the
selectors show the effective configuration. The new configuration bit layout
is deliberately separate from Minimig's special Main-side layout; existing
Minimig configuration files are not migration inputs.

## Machine profiles

| Profile | Chipset | Default Chip RAM | Optional Slow RAM | Native IDE | RTC |
| --- | --- | --- | --- | --- | --- |
| A500 | OCS, optionally ECS | 512 KiB | 512 KiB | Disabled | Optional expansion |
| A500 Plus | ECS | 1 MiB | Disabled | Disabled | Enabled |
| A600 | ECS | 1 MiB | Disabled | One channel, master and slave | Optional expansion |

The OCS profile caps Chip RAM at 512 KiB. ECS permits 512 KiB, 1 MiB or
2 MiB, with a minimum of 1 MiB in Plus/A600 profiles. Fast RAM is disabled or
2/4/8 MiB in the existing 24-bit Autoconfig window. Fast RAM uses the
repository's DDR-backed memory path; it does not change the guest CPU model.

Native Amiga serial operation and ordinary MiSTer video/audio output remain.
The USER port belongs to the controller selector. It does not concurrently
serve MT32-pi or a physical floppy adapter.

The Classic source list excludes TG68K, MMU, fast-chip/RTG, CDTV, CDDA,
Toccata, A2065, mechanical-drive samples and the legacy `hps_ext` frontend.
Shared chipset RTL is constrained to OCS/ECS through Classic configuration
and constant tie-offs. AGA code still present in shared source files is not
an exposed operating mode. Actual resource removal and fit must be checked
in a Quartus build.

The current A600 profile includes native Gayle IDE. **PCMCIA is not
implemented or validated.** This implementation does not claim complete
physical A600 motherboard equivalence. A1000/A2000, A1200/CD32/CDTV machines,
AGA, Emu68, later CPUs, MMU/FPU, RTG and Zorro III are outside this project's
current scope. Future A3000 and A4000 work is separate.

## CPU variants

Only one guest CPU is instantiated in each build. CPU selection currently
happens at build time; a runtime selector for absent CPU implementations
would be misleading and is not included.

| Requested variant | Target | Current implementation |
| --- | --- | --- |
| Original Minimig 68000 | `fx68k` | Existing FX68K, retained as the comparison baseline |
| Jotego timing variant | `jtframe` | Same FX68K with a phase-boundary adapter and bounded FastRAM delay recovery; experimental integration |
| Nuked 68000 | `nuked` | Independent CPU plus pin adapter; experimental integration |
| atrac17 / Coin-Op xM68K | Not enabled | Awaiting public CPU RTL and its applicable licence |

The Jotego wrapper uses **FX68K** in its default path. It is an alternative
timing integration, not a second unrelated 68000 implementation. Its
artificial-memory-delay compensation cannot consume real Agnus/DMA,
Blitter or CIA waits. The Classic adapter discards remaining recovery debt
at FastRAM bus boundaries and realigns to the nominal chipset phases. A
watchdog resumes ordinary wait states during long backend stalls, before
the vendor counter can overflow. Directed real-CPU/bridge tests and integrated
DDR/cache and A600-reset tests passed; no speed gain is claimed. See the
[JTFRAME notes](rtl/classic/jotego/README.md).

Nuked's CPU and microcode are vendored unchanged; the adapter handles its
physical signal polarity, driven/released bus pins and next-clock contract.
See [Nuked provenance and adapter details](rtl/classic/nuked/PROVENANCE.md).

There is no xM68K stub, substitute CPU or working menu option presented as
xM68K. At the inspected Development-Modules revision, it remains in the
upstream pending list.

## ROM and disk services

### Kickstart

Use **Load Kickstart** with a raw 256 KiB or 512 KiB ROM. The generic boot
index zero and menu download index one are accepted. The loader transfers
bytes through the existing Minimig memory bridge, creates the necessary
ROM aliases and holds the guest CPU until the entire image and all pending
writes have completed. An eight-byte FIFO retains bytes already in flight
when HPS backpressure rises. Invalid size, non-contiguous addresses or FIFO
overflow hold the CPU and report a ROM error.

A platform reset preserves a completed ROM in SDRAM, reapplies the machine
configuration and restarts the CPU without another upload. A reset during a
replacement invalidates that image and discards the remaining transfer until
file-end; a new complete upload can then recover. This retention applies to a
reset with memory contents preserved, not FPGA reconfiguration or power loss.

The loader does not decrypt encrypted ROM containers and does not accept a
1 MiB combined CD32/CDTV image. No Commodore ROM is included. The system
simulation generates its own small test program in a padded ROM image.

### Floppy disks

Four generic block slots feed an FPGA-side Amiga MFM encoder/decoder and
the existing Paula floppy stream. The supported image is the standard raw
**880 KiB ADF**: 80 cylinders, two sides, eleven 512-byte sectors per track.
Read-only mounts are respected. Writes are decoded and checked before a
sector is handed back to the host.

Extended ADF, custom-track/copy-protected formats, IPF, SCP and physical
floppy hardware are not implemented by this new generic backend. The
presence of old source files in the repository does not enable these
formats in Amiga Classic.

### Hard disks

The A600 uses two generic block slots for a single Gayle ATA channel.
Images are **raw complete-disk HDFs with 512-byte sectors**. An existing RDB,
if present, is part of the image. The FPGA adapter does not invent an RDB
around a partition image, apply partition offsets, or decode VHD/CHD.

Implemented commands include IDENTIFY, sector read/write, CHS/LBA28,
initialise parameters, supported multiple-sector handling, software reset
and the adapter's flush response. The generic host protocol supplies block
transfer acknowledgement; it provides no separate filesystem `fsync`
result or explicit host-storage error code. Do not equate that acknowledge
with a stronger persistence guarantee.

See the [IDE command and format details](rtl/classic/ide/README.md).

## Controllers and keyboard

USB keyboard, USB mouse and USB controllers use generic Main events. A
core-side bridge maps PS/2 key positions to Amiga scancodes and delivers
paced events to the real CIA keyboard interface. It handles Caps Lock,
held modifiers and the Ctrl + both GUI/Amiga-key reset chord. Mouse movement
and three USB mouse buttons use the native Amiga input path. Wheel
extensions are outside this implementation.

USER modes are mutually exclusive. LLAPI reuses the repository's existing
2P implementation and USB fallback. Native SNAC joystick mode maps the
Amiga DB9 inputs to one controller, with USB on the other port. Native
SNAC mouse mode routes quadrature to Amiga mouse port 0 even when joystick
ports are swapped. The two native mouse button lines are separate from
joystick fire, preventing clicks from selecting automatic joystick mode.

A mode change releases USER outputs for a 150 microsecond guard interval.
Inactive LLAPI logic cannot drive the connector. Native quadrature
edge-history registers now advance on the same 7 MHz enable as the mouse
counters, avoiding the demonstrated dropped-edge regression.

Pin mapping, keyboard-layout limitations, the FIFO behaviour and precise
test coverage are in [the input notes](rtl/classic/input/README.md).
SNAC electrical adapters and LLAPI wire-protocol operation still need
physical validation. No new LLAPI version or rumble support is claimed.

## Source organisation

| Path | Responsibility |
| --- | --- |
| `AmigaClassic.qpf`, `AmigaClassic.qsf`, `classic.qip` | Separate Quartus project and CPU selection |
| `AmigaClassic.sdc` | Classic clock/CDC constraints without inherited blanket multicycle exceptions |
| `rtl/classic/menu.vh` | Core-owned menu and selectors |
| `rtl/classic/classic_frontend.sv` | Generic HPS integration, SD slots and host-bus ownership |
| `rtl/classic/classic_profile.sv` | Model limits, menu masks and configuration encoding |
| `rtl/classic/classic_host.sv` | ROM upload, reset and configuration sequencing |
| `rtl/classic/cpu_wrapper_classic.v` | 68000 bus and 24-bit Fast RAM boundary |
| `rtl/classic/floppy/`, `ide/`, `input/` | Independent disk and input host services |
| `tests/classic/` | Functional, subsystem and full-system simulations |

Shared source changes are guarded by `AMIGA_CLASSIC`; the upstream project
remains in the repository for comparison. Consult this document for Classic
features. The historical Minimig feature list below the Classic introduction
in the root README describes the upstream project, not this new target.

## Reproducing validation

Dependencies: Bash, Python 3, Icarus Verilog, Verilator, GNU make and a C++
compiler. The recorded local run uses Icarus 12.0 and Verilator 5.032.

```sh
bash tests/classic/run.sh
bash tests/classic/lint.sh fx68k
bash tests/classic/lint.sh nuked
bash tests/classic/lint.sh jtframe
bash tests/classic/system_test.sh fx68k /tmp/classic-system-fx68k
bash tests/classic/system_test.sh nuked /tmp/classic-system-nuked
bash tests/classic/system_test.sh fx68k /tmp/classic-system-plus a500plus
SYSTEM_REBOOT=1 bash tests/classic/system_test.sh nuked /tmp/classic-system-a600 a600
bash tests/classic/jotego_phase_test.sh
SYSTEM_REBOOT=1 bash tests/classic/system_test.sh jtframe /tmp/classic-system-jtframe a600
```

The functional runner includes complete 256/512 KiB ROM-transfer tests and
can take several minutes. Set `CLASSIC_TEST_DIR` to retain its suite logs in
a chosen directory. The system runner generates its own ROM, uses real
`hps_io`, the chipset and SDRAM/DDR models, and records the exact source
hashes, build log and simulated CPU mailbox result. See the
[system test details](tests/classic/system_readme.md).

Verilator elaboration retains known upstream warnings. Compatibility
waivers model Quartus constructs; a passing run is not warning-free lint or
a substitute for synthesis. Simulation-only RAM/SDRAM adaptations are kept
separate from synthesised RTL.

Quartus instructions and the manual build gate are supplied in
[`tools/classic/`](tools/classic/). A fit must pass its timing check before
an RBF is considered for hardware testing. This environment has no Quartus
installation; the GitHub Actions workflow runs Quartus 17 in an isolated
container. After correcting tool-compatibility errors, all three first fits
completed with 48-53% ALM use but failed setup timing in the shared IDE geometry
calculation. A sequential calculation replaces that path and is undergoing
new fits. HPS/video clock diagnostics also need the structural evidence now
collected by the auditor. Consult the validation record and actual workflow
result before treating any build as accepted.

## Provenance

Base: [`MiSTer-LLAPI/Minimig-AGA_MiSTer` at
`e170c35441b9efc5df87723a86ef287e35e2e785`](https://github.com/MiSTer-LLAPI/Minimig-AGA_MiSTer/tree/e170c35441b9efc5df87723a86ef287e35e2e785).
The baseline FX68K and shared chipset/platform sources come from that tree.

Protocol reference: [`MiSTer-devel/Main_MiSTer` at
`6e943e565776eef92f198bf2d60fae41c66c1cf7`](https://github.com/MiSTer-devel/Main_MiSTer/tree/6e943e565776eef92f198bf2d60fae41c66c1cf7),
inspected read-only; none of its special Minimig frontend is required.

Nuked CPU: [`MiSTer-devel/MegaDrive_MiSTer` at
`1b3f21f4dc958a3e133c40e1828ba531b87a56f9`](https://github.com/MiSTer-devel/MegaDrive_MiSTer/tree/1b3f21f4dc958a3e133c40e1828ba531b87a56f9/rtl/nuked-md),
from nukeykt's Nuked-MD-FPGA, GPL-2.0-or-later. Original files and notices
remain intact; hashes are recorded in its provenance file.

JTFRAME: [`jotego/jtcores` at
`e379464c72b4d42536eb25f0c2051fa77fdf6a12`](https://github.com/jotego/jtcores/tree/e379464c72b4d42536eb25f0c2051fa77fdf6a12),
GPL-3.0-or-later, with original paths and blob hashes in the JTFRAME notes.

xM68K availability reference: [`Coin-OpCollection/Development-Modules` at
`c21c4dc83a6be6299db81678fcfa1f1de0b40c00`](https://github.com/Coin-OpCollection/Development-Modules/tree/c21c4dc83a6be6299db81678fcfa1f1de0b40c00).
No xM68K source is copied or relicensed here.

Existing copyright, licence notices and history are retained. New Classic
integration files specify GPL-3.0-or-later unless their individual header
states another compatible licence. The synthetic system-test ROM generator
contains only newly written test code.
