# Amiga Classic validation record

Date: **2026-12-05**. Base revision:
`e170c35441b9efc5df87723a86ef287e35e2e785`.
The commands below were run locally against the new Classic source, using
**Icarus Verilog 12.0** and **Verilator 5.032**.

## Results

| Check | Result | What it establishes |
| --- | --- | --- |
| `tests/classic/baseline_test.sh` | PASS | Classic configuration clamps; 24-bit wrapper/Autoconfig policy using a CPU fixture; real Gayle one-channel CS1/CS2 and 16-bit behaviour |
| `tests/classic/host_test.sh` | PASS | 256 model/RAM cases; real userio/68000 bridge framing; complete 256/512 KiB ROM maps; in-flight FIFO bytes, final acknowledgement, invalid input, retained-ROM reset and interrupted-upload recovery |
| `tests/classic/floppy_test.sh` | PASS | Independent MFM vectors, checksums, block backpressure, ADF read/write and routing; actual Paula/FIFO register-started DMA, word sync and completed sector writes |
| `tests/classic/ide_test.sh` | PASS | Real `ide.v`: IDENTIFY, CHS/LBA, multi-sector reads/writes, master/slave, read-only media, bounds, MULTIPLE, flush response, reset and timeout |
| `tests/classic/input_bridge.sh` | PASS | Key mapping, make/break queue/pacing and actual CIA SDR capture, Caps Lock, modifiers, mouse deltas/buttons and reset chord |
| `tests/classic/controllers.sh` | PASS | USB/native/LLAPI mapping, USER isolation, 150 microsecond mode guard, OSD handling and inactive LLAPI cleanup |
| `tests/classic/quadrature.sh` | PASS | 384 native mouse transitions with asynchronous offsets, both axes/directions and both swap states through real userio/JOY0DAT |
| `tests/classic/nuked_test.sh` | PASS | Real isolated Nuked CPU: reset fetch, byte/word writes, readback, TAS, DTACK waits/stability, RESET, STOP/IRQ2/RTE; 53 reads and 11 writes |
| `tests/classic/nuked_bridge_test.sh` | PASS | Real Nuked, Amiga clocks and 68000 bridge; correct read-data phase, byte/word/TAS, DMA/peripheral waits, RESET and IRQ/RTE; old phase fails as a negative control |
| `tests/classic/jotego_characterization.sh` | PASS, direct-connection counterexample demonstrated | Nominal legitimate waits and twelve recovered artificial phases; also reproduces ten inverted Phi1/Phi2 slots after a boundary with eleven phases still owed |
| `tests/classic/jotego_phase_test.sh` | PASS, ten cases | Real FX68K/JTFRAME/Amiga bridge; chip phases, DMA/CIA waits, byte/word/TAS, FastRAM fetch, RESET/IRQ/RTE, four boundary phases and long-stall fallback |
| `tests/controllers/run.sh` | PASS | Existing controller regression suites from the base project |
| `tests/classic/lint.sh fx68k` | PASS with warnings | Full Classic FX68K HDL elaboration under Verilator compatibility models |
| `tests/classic/lint.sh nuked` | PASS with warnings | Full Classic Nuked HDL elaboration under Verilator compatibility models |
| `tests/classic/system_test.sh fx68k` | PASS | Real HPS ROM upload and integrated CPU/chipset boot under digital memory/PLL models |
| `tests/classic/system_test.sh nuked` | PASS | Real HPS upload and integrated CPU/chipset boot after aligning the CPU read-data phase with the bridge |
| FX68K A500 Plus system profile | PASS | 2 MiB Chip non-aliasing; 8 MiB Fast Autoconfig and actual DDR accesses; native IDE/Gayle absent despite mounted HDF metadata |
| FX68K A600 system profile with reboot | PASS twice | Same memory checks; Gayle and ATA IDENTIFY/status/software reset; public RESET followed by a second complete diagnostic without reupload |
| Nuked A600 system profile with reboot | PASS twice | Same A600 diagnostic and retained-ROM reboot through the independent CPU implementation |
| JTFRAME A500 and A500 Plus system profiles | PASS | Integrated generic boot; Plus adds DDR/cache, TAS on both byte lanes and execution of a function written to FastRAM |
| JTFRAME A500 Plus with long DDR stalls | PASS | 24000-clock read latency and write backpressure; watchdog fallback on both reads and writes, with no premature DTACK or phase-counter overflow |
| JTFRAME A600 system profile with reboot | PASS twice | Full memory/IDE diagnostic repeated without ROM upload; chip phase checks qualified for the resetting reference |
| `tools/classic/test_build_tools.py` | PASS | Nine synthetic timing-acceptance regressions, including negative slack, missing clocks/corners, incomplete data and non-finite values; no actual synthesis |
| Quartus analysis and synthesis | First attempts failed; fixes prepared | Quartus 17.0.2 Build 602 reached RTL parsing after correcting Python 3.5 staging; explicit generate blocks address the next errors |
| Quartus fitter and static timing | NOT REACHED | No resource or slack result yet; no RBF accepted |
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

## Plus, A600 and reset follow-up

The extended profiles request 2 MiB Chip and 8 MiB Fast through actual HPS
status commands. All three final runs (FX68K Plus, FX68K A600 and Nuked A600)
passed guest-written memory comparisons and observed seven DDR read commands
and fifteen write beats per execution. Plus selected neither native IDE nor
Gayle; each A600 execution observed 1120 IDE and 20 Gayle selected cycles.
The ATA test consumes IDENTIFY generated from mounted image metadata; it does
not perform full-system disk block or filesystem I/O.

Both A600 CPUs also completed the whole diagnostic again after the public
RESET input, with no second ROM upload, status command or image mount. Cold
boot completed at 581.934/581.935 ms and reboot at 662.119 ms simulated time.
The directed host test first failed against the original RTL, which cleared
`rom_loaded` and retained the CPU on reset. It passes with ROM validity and
post-configuration release retained, including interrupted-upload handling.

The IDE checks exposed a Verilator 5.032 interpretation of initialized local
registers in `userio`: the inherited BLKANDNBLK waiver left IDE configuration
constant. A minimal Icarus/Verilator reproduction established the difference.
Moving `ide_cfg` and `cpu_cfg` to module scope preserves their initialization
and logic and makes actual A600 configuration visible. No new waiver or
hardware IDE failure is claimed.

These final local system runs precede the subsequent syntax-only change to
explicit generate blocks in `classic_frontend.sv` and `classic_adf.sv`. Source
manifests record that distinction; the updated frontend passed full-core
elaboration and the ADF change passed the codec, bridge and real-Paula suites.
CI now runs all three profiles for each integrated CPU, reusing one compiled
simulator, and adds the retained-ROM reboot to A600.

## JTFRAME integration follow-up

The upstream direct-connection counterexample remains reproducible. The new
Classic boundary adapter stops recovery as AS rises, discards debt and waits
for the next expected nominal phase. Only the dedicated FastRAM backend uses
recovery; chip/peripheral cycles retain nominal phases and bridge DTACK.
After 1024 system clocks in one FastRAM cycle, a watchdog resumes nominal
wait states with acknowledgement from the actual backend. The vendor CPU,
microcode and JTFRAME files remain unchanged.

Ten directed real-CPU/bridge scenarios passed, including artificial latencies
across four phase offsets and two cases with 5000-clock TAS half-cycles. The
integrated Plus diagnostic also passed with 24000 DDR clocks of read latency
and write backpressure: ten read cycles and five write cycles used fallback,
with a maximum recovery debt of 510. It verified TAS, cache eviction/reread
and a guest-written FastRAM function. The ordinary-DDR run used no fallback.

The A600 diagnostic passed cold boot and public RESET without reupload at
581.999 and 662.184 ms. Each execution observed twelve DDR reads and twenty-two
write beats, plus IDE/Gayle access. During external RESET, the inherited
`amiga_clk` reference resets before the delayed CPU reset. The passive monitor
therefore suspends only equality to that reference during `reset || reset_d`;
alternation, spacing and DTACK checks remain active. One reference transition
was observed and the second complete boot passed. No adapter RTL change was
needed for that qualification.

The richer TAS/FastRAM-code ROM was added after the recorded FX68K/Nuked
seven-read/fifteen-write runs above; those counts describe their exact earlier
diagnostic, not the extended JTFRAME ROM. The test source and configuration
manifests retain this distinction. See the
[adapter evidence and limits](rtl/classic/jotego/experimental/README.md).

## First Quartus attempts

The branch is published. The
[initial full workflow](https://github.com/MiSTer-LLAPI/Minimig-AGA_MiSTer/actions/runs/47545338415)
passed functional and both A500 system jobs, then stopped at Python 3.5's
`shutil` rejection of Path objects. Commit `cdd62ed` converts those paths to
strings. The
[next full workflow](https://github.com/MiSTer-LLAPI/Minimig-AGA_MiSTer/actions/runs/47546446793)
again passed all simulation jobs and reached Quartus analysis. Both CPUs
reported the same inline `genvar`/implicit generate parsing errors. Commit
`1d759d3` retains the loops and their labels while spelling the declarations
and generate blocks explicitly. Neither attempt reached fitting or timing.

Quartus also reported ten unrecognized `async_reg` attributes per target.
The physical synchronizer implementation remains to be inspected after fit;
those warnings are not evidence of completed CDC or external-interface timing.

## Limits and remaining gates

Verilator warnings remain in inherited RTL. The simulation waivers handle
known Quartus constructs and coarse combinational-bus diagnostics. They
are not timing exceptions and do not establish that the FPGA can meet its
clock constraints. Simulation models are used only for simulation; the
original synthesised SDRAM RTL is unchanged.

Complete-system tests cover the default A500 OCS and the specific Plus/A600
maximum-memory profiles above. Separate configuration, IDE and input suites
cover their listed cases. These checks do not establish complete model or
software compatibility. Fast RAM still requires extensive software and DDR
stress testing on hardware.

The Jotego direct-connection counterexample explains why the explicit Classic
adapter is required. Its passing digital tests establish the listed contract,
not a performance improvement, FPGA timing or software compatibility result.
xM68K integration remains externally blocked on public source and applicable
licensing; it has no local implementation or passing test.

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
