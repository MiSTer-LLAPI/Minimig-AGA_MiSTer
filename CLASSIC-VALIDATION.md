# Amiga Classic validation record

Date: **2026-12-05**. Base revision:
`e170c35441b9efc5df87723a86ef287e35e2e785`.
The commands below were run locally and in the linked GitHub Actions jobs.
Local simulation uses **Icarus Verilog 12.0** and **Verilator 5.032**; the
first completed FPGA fits used **Quartus 17.0.2 Build 602 Lite**.

## Results

| Check | Result | What it establishes |
| --- | --- | --- |
| `tests/classic/baseline_test.sh` | PASS | Classic configuration clamps; 24-bit wrapper/Autoconfig policy using a CPU fixture; real Gayle one-channel CS1/CS2 and 16-bit behaviour |
| `tests/classic/host_test.sh` | PASS | 256 model/RAM cases; real userio/68000 bridge framing; complete 256/512 KiB ROM maps; in-flight FIFO bytes, final acknowledgement, invalid input, retained-ROM reset and interrupted-upload recovery |
| `tests/classic/floppy_test.sh` | PASS | Independent MFM vectors, checksums, block backpressure, ADF read/write and routing; actual Paula/FIFO register-started DMA, word sync and completed sector writes |
| `tests/classic/blitter_address_test.sh` | PASS | Real Agnus arbitration and blitter: 1,434 consumed DMA addresses match the original mux, 821 CPU register writes and 5,374 control/bank/read-path comparisons; all seven DMA-consuming states and stalls/resets covered |
| `tests/classic/sdram_phase_test.sh` | PASS | Real clock generator/controller: four clock starts, 1,152 reset cases and 46,588 checked output captures; early-capture, phase-bypass and incorrect-data negative controls fail |
| `tests/classic/ide_test.sh` | PASS | Real `ide.v`: IDENTIFY, CHS/LBA, multi-sector reads/writes, master/slave, read-only media, bounds, MULTIPLE, flush response, reset and timeout; mount-time geometry checked against 199,893 independent division results |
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
| Quartus analysis, synthesis and fitting | Completed for FX68K, JTFRAME and Nuked | The first fits use 48%, 48% and 53% of the device's ALMs respectively; see the measured results below |
| Quartus static timing acceptance | REJECTED for all three first fits | A shared combinational IDE divider violates setup timing at both slow corners; platform clock diagnostics also require structural review. No RBF accepted |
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

## CI simulation and first completed fits

The subsequent Actions simulation jobs passed all three machine profiles,
including A600 external-reset reboot, on their published source revisions:

| Target | Source | Passing system job |
| --- | --- | --- |
| FX68K | `cc65d93` | [A500, Plus, A600 and reboot](https://github.com/MiSTer-LLAPI/Minimig-AGA_MiSTer/actions/runs/47547722606/job/145760161010) |
| Nuked | `cc65d93` | [A500, Plus, A600 and reboot](https://github.com/MiSTer-LLAPI/Minimig-AGA_MiSTer/actions/runs/47547722606/job/145760160948) |
| JTFRAME | `c227369` | [Ten directed phase cases, A500, Plus, A600 and reboot](https://github.com/MiSTer-LLAPI/Minimig-AGA_MiSTer/actions/runs/47548297956/job/145761874836) |

The functional suite jobs also passed in both workflows. The JTFRAME system
job compiled once for A500, then reused that simulator for Plus and A600;
its monitor reported `FastRAM profile=0` for A500 and `1` for the extended
profiles, confirming that the phase checks survived binary reuse.
These are simulation-job results; the full workflows also require their
separate Quartus jobs to pass. Those first Quartus jobs completed fitting but
failed the acceptance gate, so none of these workflows produced an accepted RBF.

### Measured resource use and timing failure

The following results are from the actual fitted Cyclone V `5CSEBA6U23I7`
projects. All three builds used Quartus 17.0.2 Build 602 Lite.

| Target | Source / fit job | ALMs / 41,910 | Registers | RAM bits | M10K / 553 | DSP / 112 | Worst setup slack |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| FX68K | [`cc65d93`](https://github.com/MiSTer-LLAPI/Minimig-AGA_MiSTer/actions/runs/47547722606/job/145760160781) | 20,131 (48%) | 27,818 | 1,198,860 | 187 | 62 | -17.473 ns |
| JTFRAME | [`c227369`](https://github.com/MiSTer-LLAPI/Minimig-AGA_MiSTer/actions/runs/47548297956/job/145761874800) | 20,230 (48%) | 27,805 | 1,198,860 | 187 | 62 | -17.134 ns |
| Nuked | [`cc65d93`](https://github.com/MiSTer-LLAPI/Minimig-AGA_MiSTer/actions/runs/47547722606/job/145760161014) | 22,034 (53%) | 29,225 | 1,244,268 | 195 | 62 | -18.460 ns |

All three use three of the six PLLs. Setup fails at both slow corners; hold,
recovery, removal and minimum-pulse-width checks are positive at all four
available corners. The ten worst setup paths in each slow corner end in
`hardfiles|ide_writedata[0]_OTERM1`: the combinational IDENTIFY cylinder division
has 22 logic levels and approximately 52-53 ns data delay against a 35.234 ns
clock relationship. Positive results for other checks do not cancel that failure.

The correction computes exact `floor(sectors / 1008)` at image mount over 32
clocks, independently for each drive, and registers the saturated/minimum
cylinder result. IDENTIFY waits for that result before publishing words. The
new directed tests cover 199,893 values, every quotient boundary to saturation,
all 33 remount/preemption positions, simultaneous mounts and reset during the
calculation. The real IDE suite passes; removing only the readiness guard in a
negative-control copy produces stale geometry and fails. Full-core FX68K
Verilator elaboration also passes. The second FX68K/Nuked fits below remove this
divider from the critical path but still fail on a different SDRAM path.

### Follow-up simulation after the IDE correction

Revision `cf8cdac` was published and rebuilt in
[workflow 47551580066](https://github.com/MiSTer-LLAPI/Minimig-AGA_MiSTer/actions/runs/47551580066).
Its functional job and all three system jobs passed:

| Target | Passing system job | A600 cold boot / reboot, simulated ms |
| --- | --- | --- |
| FX68K | [145772570600](https://github.com/MiSTer-LLAPI/Minimig-AGA_MiSTer/actions/runs/47551580066/job/145772570600) | 581.993 / 662.178 |
| Nuked | [145772570627](https://github.com/MiSTer-LLAPI/Minimig-AGA_MiSTer/actions/runs/47551580066/job/145772570627) | 581.995 / 662.178 |
| JTFRAME | [145772570750](https://github.com/MiSTer-LLAPI/Minimig-AGA_MiSTer/actions/runs/47551580066/job/145772570750) | 581.999 / 662.184 |

Each CPU passed A500, Plus and A600. The common extended diagnostic now covers
TAS, cache eviction/reread and execution from FastRAM for all three variants.
Each Plus/A600 execution observed 12 DDR reads and 22 write beats. Plus observed
no native IDE/Gayle cycles; A600 observed 1120 IDE and 20 Gayle selected cycles
both before and after the external reset. The JTFRAME job also passed its ten
directed phase/fallback scenarios. These are digital simulation results with
an original diagnostic ROM; the fit/timing results remain separate.

### Second FX68K, JTFRAME and Nuked fits

All three `cf8cdac` fits completed successfully and retained source/database
checkpoints with verified SHA-256 values. Their measured setup slacks are:

| Target | ALMs | Registers | Slow 100 C setup | Slow -40 C setup | Fast-corner setup |
| --- | ---: | ---: | ---: | ---: | --- |
| FX68K | 20,026 (48%) | 28,322 | -4.516 ns | -4.035 ns | +1.662 / +2.723 ns |
| JTFRAME | 20,163 (48%) | 28,430 | -5.065 ns | -4.638 ns | +1.526 / +2.541 ns |
| Nuked | 21,683 (52%) | 28,968 | -5.719 ns | -5.442 ns | +1.107 / +2.164 ns |

Hold, recovery, removal and minimum-pulse-width remain positive at all four
corners. The critical setup path is now from the 28 MHz chipset domain,
through Copper/Agnus/Blitter address selection, into the 114 MHz SDRAM
address registers. The reported relationship is 8.808 ns; the worst data
delays are 13.442 ns (FX68K), 13.980 ns (JTFRAME) and 14.670 ns (Nuked).
JTFRAME's worst path begins in bitplane/beam state and ends at `sd_addr[7]`.
This requires a separate
review of address logic and the SDRAM capture schedule. Timing is still rejected.

The added inventory also exposed an actual tool-version difference:
Quartus 17.0.2 Lite rejects `get_fanins -stop_at_clocks`. The collector now
uses the supported queries, records their actual fanins without assuming an
intermediate stopping point, and exports the installed command's help. The
corner reports were saved before that failure; it did not hide the negative
slacks. The JTFRAME job completed with the same collector error; all three
reports and fitted checkpoints were downloaded and their hashes verified.

### Blitter address path and SDRAM capture follow-up

The Classic blitter now gives its DMA address bus a separate read port selected
by `ptrsel`. The existing custom-register write/read-modify-write mux and pointer
arithmetic are unchanged. Agnus consumes this bus only on `ack_blt`, which in
all seven DMA-consuming states implies `enaptr`; therefore the selected pointer
is the same as the original expression on every consumed cycle. This removes
the redundant custom-register decode/arbitration dependence without adding a
clock or bus cycle. The upstream non-Classic branch remains unchanged.

A regression compares two actual Agnus/blitter instances, with the original
address expression as the reference. It passed 1,434 consumed DMA addresses,
821 CPU writes and 5,374 control/bank/read-path comparisons. The 1,582 differences
on unconsumed addresses are expected for the separate read port. Every DMA
state includes stalls and reset, with fifteen channel masks, sixteen line-mode
configurations and pointer writes during real BLS pauses. Negative-control
copies with a wrong pointer or broken `enaptr` implication fail the regression.
The test is now included in the functional runner. These are digital-equivalence
observations; a new fit is required to measure their timing effect.

The SDRAM review separately established that the live row is captured by
`ram1.sd_addr`/`sd_ba` at the second fast edge after a system-clock launch.
The proposed constraint is restricted to those outputs, with setup end 2 and
hold end 1; feedback from fast-domain registers keeps its normal requirement.
`p_addr`, `p_ba` and all control endpoints retain single-cycle timing. The
[capture argument and its limits](tools/classic/SDRAM-TIMING.md) require real
TimeQuest readback and a new fit before acceptance. The initial passive trace
observed 4,151,799 capture opportunities and 288 reset alignment/duration pairs;
this evidence does not establish external SDRAM or runtime-PLL timing.

The investigation is now reproducible through the committed passive monitor
and lightweight reset sweep. Icarus passed four initial clock alignments with
288 reset pairs each (1,152 cases and 46,588 captures); all three deliberate
faults failed for their expected reason. The same directed bench passed in
Verilator, and the complete FX68K system elaborated with the monitor. Every
CPU/profile system run now includes it, without disabling checks during reset.
The new full-system execution and fitted constraint readback remain separate
gates for the next revision.

### System-runner clock initialization correction

The first CI system runs of `1e42ddb` stopped at the new monitor's 4:1 clock
ratio assertion; the functional suites, including the directed SDRAM test,
passed. A trace using the same compiled full-system model reproduced the
cause: the runner drove both clocks high before its first `eval()`, whose
PLL-model initial assignments drove them low again. The next system rising
edge therefore followed only three fast edges. This was an incomplete first
simulation period, before ROM upload, rather than a guest-program result.

The runner now evaluates the model once with clocks low before generating its
first edge. The monitor is byte-identical and no assertion is disabled. Local
FX68K A600 and A500 Plus each completed boot and reboot without reupload:
4,697,253 and 4,691,559 row captures respectively passed, including both resets.
Each of the four boots performed 12 DDR reads and 22 write beats; A600 exposed
IDE/Gayle and Plus did not. The 1,152-case directed sweep and all three negative
controls remained valid. Nuked and JTFRAME still require the corrected CI run.
Only the C++ test driver and its documentation changed; the fitted RTL and SDC
from `1e42ddb` are unaffected. A later recheck can use explicitly identified
passing simulations of the current commit while retaining the original fit's
identity and the unchanged synthesis-input checks.

### Platform clock diagnostics

Each first fit also reports 3,713 `no_clock` and 86 `multiple_clock` diagnostics.
The former names belong to six HPS hard-IP instances; the latter names belong
to video pipelines behind the HDMI/VGA clock selectors. Names and counts alone
do not establish an acceptable exception. The next audit collects actual
physical cell types, buried-register membership, clock edges and mux-to-register
routes, retaining partial evidence and failing on any unresolved object. The
acceptance gate has not yet been relaxed. Generated-clock, loop, PLL cross-check
and uncertainty diagnostic counts were zero in all three first fits.

Hard-IP membership and absent clock edges alone do not prove the FPGA-facing
F2SDRAM clocks. The follow-up investigation separately checks its eleven clock
pins against the expected video-buffer, Amiga DDR and audio domains, and the
synchronous/asynchronous/fanout edges of the unclocked model nodes. An active
data endpoint without a proved clock remains unresolved. HPS-internal and
external-memory-PHY timing are outside the fabric timing scope.

Expanded SDC and Quartus PLL uncertainty exports are now retained for review.
CI also archives each source/database checkpoint, with hashes and provenance,
without programming files. These allow later TimeQuest investigation to reuse
the actual fit; they do not imply timing or hardware acceptance.

Both real second-fit archives passed structural and complete source-hash
verification. Quartus rewrote two QSF lines: its own Standard/Lite version
annotation and the redundant `TIMEQUEST_MULTICORNER_ANALYSIS OFF`, already
overridden by the final `ON`. The restorer accepts only the byte-identical
staged QSF or this exact observed transformation for the recorded tool version,
preserves the fitted QSF and records source/staged/fitted hashes separately.
The source identity and all effective timing assignments remain checked.

The first real [TimeQuest recheck, run 47555468756](https://github.com/MiSTer-LLAPI/Minimig-AGA_MiSTer/actions/runs/47555468756),
successfully restored and relocated the FX68K fitted database, then recalculated
all four corners in 17 seconds. Its provenance preserves fit `cf8cdac` separately
from auditor `d86e493`. No mapping, fitting, assembler or RBF packaging ran.
The new collector stopped when a full-name query could not resolve a fitted
DDIO register; its HPS exports also showed that unbounded fanin traversal passes
through PLL targets to the reference inputs. These are collector issues to fix,
not evidence that the measured negative setup slack has disappeared.

### Build provenance across the JTFRAME addition

The first FX68K and Nuked fits used `cc65d93`; JTFRAME used
`c227369`. Expanding the effective QSF/QIP assignments under Tcl 8.6.16 found
1700 identical assignments per baseline target, with the same ordered lists
of 120 FX68K or 119 Nuked synthesis sources. Verilator 5.032 preprocessing
with the project macros, `SYNTHESIS=1` and identical `BUILD_DATE` produced
byte-identical active Verilog across those two commits:

| Target | Verilog/SV files | Preprocessed SHA-256 |
| --- | ---: | --- |
| FX68K | 117 | `21e37c5aff7cd24a9aff810715b6483cc93fb72ec450f0dcd72f6f5657158eb7` |
| Nuked | 116 | `20d7826435e372fbe0071bdfe5666cdc9b70b751f46fa936628e297b7d1ddebe` |

The three VHDL sources per target, constraints, other includes and microcode
also matched. The new wrapper/menu/QIP branches are excluded from both
baseline targets. This establishes unchanged active synthesis inputs, not
formal netlist equivalence or identical RBF bytes from independent builds.
Those artifacts retain their actual `cc65d93` source identity and the failed
timing results above. This comparison does not apply to the subsequent IDE RTL
correction, which requires new fits for all three targets.

### Earlier tool-compatibility failures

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

Before a release, resolve the measured timing failures and obtain accepted
results from the supplied Quartus flow. The static PLL's nominal
frequency is only one operating condition: runtime NTSC PLL reconfiguration
also requires a valid timing analysis. Then validate real official Main
menu rendering, configuration persistence, ROM loading, disks, video/audio
and both controller interfaces on DE10-Nano. Software comparisons need
identical ROM, model, RAM and disk settings across CPU variants.

This source snapshot is a reviewable experimental implementation. It is not
a published release or a claim that the full Amiga compatibility matrix has
passed.
