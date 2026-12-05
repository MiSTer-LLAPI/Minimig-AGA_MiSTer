# Amiga Classic validation record

Date: **2026-12-05**. Base revision:
`e170c35441b9efc5df87723a86ef287e35e2e785`.
The commands below were run locally against the new Classic source, using
**Icarus Verilog 12.0** and **Verilator 5.032**.

## Results

| Check | Result | What it establishes |
| --- | --- | --- |
| `tests/classic/baseline_test.sh` | PASS | Classic configuration clamps; 24-bit wrapper/Autoconfig policy using a CPU fixture; real Gayle one-channel CS1/CS2 and 16-bit behaviour |
| `tests/classic/host_test.sh` | PASS | 256 model/RAM cases; real userio/68000 bridge framing; complete 256/512 KiB ROM maps; in-flight FIFO bytes, final acknowledgement, invalid input and reset policy |
| `tests/classic/floppy_test.sh` | PASS | Independent MFM vectors, checksums, block backpressure, ADF read/write and routing; actual Paula/FIFO register-started DMA, word sync and completed sector writes |
| `tests/classic/ide_test.sh` | PASS | Real `ide.v`: IDENTIFY, CHS/LBA, multi-sector reads/writes, master/slave, read-only media, bounds, MULTIPLE, flush response, reset and timeout |
| `tests/classic/input_bridge.sh` | PASS | Key mapping, make/break queue/pacing and actual CIA SDR capture, Caps Lock, modifiers, mouse deltas/buttons and reset chord |
| `tests/classic/controllers.sh` | PASS | USB/native/LLAPI mapping, USER isolation, 150 microsecond mode guard, OSD handling and inactive LLAPI cleanup |
| `tests/classic/quadrature.sh` | PASS | 384 native mouse transitions with asynchronous offsets, both axes/directions and both swap states through real userio/JOY0DAT |
| `tests/classic/nuked_test.sh` | PASS | Real isolated Nuked CPU: reset fetch, byte/word writes, readback, TAS, DTACK waits/stability, RESET, STOP/IRQ2/RTE; 53 reads and 11 writes |
| `tests/classic/nuked_bridge_test.sh` | PASS | Real Nuked, Amiga clocks and 68000 bridge; correct read-data phase, byte/word/TAS, DMA/peripheral waits, RESET and IRQ/RTE; old phase fails as a negative control |
| `tests/classic/jotego_characterization.sh` | PASS, unresolved integration demonstrated | Nominal legitimate waits and twelve recovered artificial phases; also reproduces ten inverted Phi1/Phi2 slots after a boundary with eleven phases still owed |
| `tests/controllers/run.sh` | PASS | Existing controller regression suites from the base project |
| `tests/classic/lint.sh fx68k` | PASS with warnings | Full Classic FX68K HDL elaboration under Verilator compatibility models |
| `tests/classic/lint.sh nuked` | PASS with warnings | Full Classic Nuked HDL elaboration under Verilator compatibility models |
| `tests/classic/system_test.sh fx68k` | PASS | Real HPS ROM upload and integrated CPU/chipset boot under digital memory/PLL models |
| `tests/classic/system_test.sh nuked` | PASS | Real HPS upload and integrated CPU/chipset boot after aligning the CPU read-data phase with the bridge |
| `tools/classic/test_build_tools.py` | PASS | Nine synthetic timing-acceptance regressions, including negative slack, missing clocks/corners, incomplete data and non-finite values; no actual synthesis |
| Quartus synthesis, fitter and static timing | NOT RUN | Quartus is unavailable in this environment |
| Main OSD rendering and persistence on DE10-Nano | NOT RUN | Generic Main protocol/source reviewed; requires actual RBF and hardware |
| Physical SNAC and LLAPI adapters | NOT RUN | Logic simulation is not an electrical/wire-protocol test |
| Kickstart, AmigaOS, games and demos | NOT RUN | System test uses an original synthetic diagnostic ROM |

The original ten functional suite groups completed successfully, including
the full-image host test; the subsequently added Nuked bridge regression
also passed and is now part of the runner. Its logs were retained for review. The previous
native quadrature sampling was also used as a negative control: it failed
on transition four, demonstrating that the regression detects a real
sampling problem rather than merely restating the implementation.

## Integrated CPU evidence

The final full-system run uses the actual `emu` interface without framebuffer
macros or ports. It sends a generated 256 KiB raw ROM through `hps_io` file
index, file-start and file-data commands, obeying the HPS wait signal. It
does not preload memory or force CPU state/acknowledgements.

The CPU fetches stack/reset vectors `0007fffc` / `00f80100`, configures and
reads CIAA DDRA/PRA, disables ROM overlay, verifies ChipRAM word/longword
and byte-lane access, checks DMACONR and the default OCS DENISEID, and writes
COLOR00. It then writes the required success signature `600d0001` to the
observed mailbox at `$F00000` at **580.985 ms simulated time with FX68K** and **580.987 ms with Nuked**.
`rom_loaded=1`, `rom_error=0`, CPU reset is released and halt is inactive.
The 256 KiB transfer accounts for most of that simulated time.

The initial Nuked integration read the previous bus word because its
clock phase preceded the bridge's read-data latch. Aligning the predicted
clock level to `~c3`, then registering it in the fast-clock domain, resolved
that failure. The directed real-bridge test also verifies this phase choice;
restoring the old `c1` choice fails its negative control. The vendored CPU
and microcode have not been modified.

The system runner records `source.sha256`, `build.log` and `simulation.log`
with each invocation. Reproduction instructions and model details are in
[tests/classic/system_readme.md](tests/classic/system_readme.md).

## Limits and remaining gates

Verilator warnings remain in inherited RTL. The simulation waivers handle
known Quartus constructs and coarse combinational-bus diagnostics. They
are not timing exceptions and do not establish that the FPGA can meet its
clock constraints. Simulation models are used only for simulation; the
original synthesised SDRAM RTL is unchanged.

The complete-system test currently uses the default A500 OCS profile. The
separate configuration, IDE and input suites cover their listed cases;
they do not convert the system test into complete A500 Plus/A600 software
validation. Fast RAM has directed mapping tests but still requires full
software and DDR stress testing on hardware.

The Jotego characterization's success means its observations are repeatable.
The phase-boundary counterexample remains a reason **not** to enable the
variant. xM68K integration remains externally blocked on public source and
applicable licensing; it has no local implementation or passing test.

Before a release, run the supplied Quartus flow, inspect resource use and
constrained paths, and resolve all timing failures. The static PLL's nominal
frequency is only one operating condition: runtime NTSC PLL reconfiguration
also requires a valid timing analysis. Then validate real official Main
menu rendering, configuration persistence, ROM loading, disks, video/audio
and both controller interfaces on DE10-Nano. Software comparisons need
identical ROM, model, RAM and disk settings across CPU variants.

This source snapshot is a reviewable experimental implementation. It is not
a published release or a claim that the full Amiga compatibility matrix has
passed.
