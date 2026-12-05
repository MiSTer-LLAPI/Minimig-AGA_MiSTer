# JTFRAME phase-fence experiment

**Status: experimental JTFRAME target integrated and validated in digital
simulation. Quartus timing and hardware validation remain pending.** The
parent directory's unmodified upstream characterization still reproduces
the original direct-connection phase-boundary counterexample.

This experiment adds a boundary policy around the **unmodified**
`jtframe_68kdtack_cen` and uses the **unmodified** `jtframe_m68k`/FX68K CPU.
It does not rename the reference path or reset the guest CPU at boundaries.
No vendor files are changed.

## Policy

`classic_jtframe_phase_fence.sv` receives the original nominal Phi1/Phi2
pulses and the CPU bus pins. It classifies only the dedicated FastRAM backend
as an artificial implementation delay:

1. Chip RAM, ROM, CIA and custom-register transactions use the original
   nominal CPU phases and the real bridge's DTACK without recovery.
2. A FastRAM bus cycle begins on a nominal Phi1. While AS remains low, the
   JTFRAME generator can hold the S4 sampling phase and recover withheld
   phases after the backend supplies valid data/acknowledgement.
3. As soon as AS becomes high, combinational masking stops further recovered
   phases. The generator is reset, discarding any outstanding phase debt.
4. The CPU resumes at the next nominal phase matching its expected next
   half-cycle, with at least two system-clock periods since the last pulse.
   The chip bus is idle during this alignment interval.
5. Every following bus cycle therefore begins from the fixed phase schedule.
   Recovery cannot execute the idle interval that launches the next chip
   transaction.

Discarding outstanding debt is deliberate. The experiment may add an entry
or boundary delay, and it cannot repay all artificial latency across a run
of transactions. No speed improvement or cycle-identical software timing
is claimed. It preserves the reference phase relationship *during actual
chip/peripheral bus cycles* under the tested contract.

This policy avoids needing to predict the next address before AS: it fences
every completed artificial cycle, even if the next one will also access
FastRAM. `fast_select` must remain stable throughout an active AS cycle;
TAS keeps that classification across its read/write strobe gap.

## Long-stall fallback

A watchdog counts system clocks in each FastRAM AS cycle. The default
budget is 1024 clocks; supported parameters are 8 through 2048. With this
fixed 1/4 divider, the vendor can charge at most one missing half-cycle
per two system clocks. The watchdog therefore trips well before its
11-bit recovery counter can wrap.

At expiry, the adapter resets only the phase generator, discards debt and
switches to `FALLBACK`. The guest CPU remains in its current bus cycle.
The next *expected* nominal phase resumes it after the same minimum spacing,
and subsequent phases stay nominal. DTACK in this state comes from the
real backend readiness, with AS/DS and a strobe-settle guard. An arbitrarily
long backend wait becomes ordinary CPU wait states rather than a growing
recovery count. The fallback lasts until AS rises, including both halves
of a TAS operation.

This path never acknowledges busy memory or resets/rewinds the CPU. The
chipset path is unchanged, and the next bus cycle starts from fixed phases.

## Test and evidence

```sh
bash tests/classic/jotego_phase_test.sh
```

Dependencies are Verilator 5.032 or later, a C++ compiler, Make and Bash.
The same `BLKANDNBLK` compatibility waiver used by the existing FX68K
simulation is required for its inherited decoded-structure assignments.
Other inherited warnings remain in the build log.

The fixture instantiates the real FX68K, JTFRAME wrapper, Amiga clock divider
and Minimig 68000 bridge. Separate memory arrays model the chip-side memory
and the artificial-latency FastRAM backend. No CPU registers, bus
acknowledgements or success result are forced. The original test program
executes word/byte operations, TAS, compare/conditional branches, RESET,
STOP, a level-2 autovector interrupt and RTE. Each iteration verifies fresh,
different FastRAM data before storing its result on the chip bus.

The default runner first performs eight ordinary-latency cases: program fetches on the chip bus or
in FastRAM, each with a backend delay offset of 0, 1, 2 or 3 system clocks.
Base latencies rotate through 0, 1, 2, 3, 7, 15, 31 and 64 clocks. The real
bridge also receives recurring DMA ownership and a peripheral wait qualified
by ECLK. Assertions require:

- Every phase during a chip/peripheral cycle equals the nominal reference.
- Chip DTACK is the bridge's real acknowledgement.
- Every new chip access begins on a nominal Phi1.
- CPU phases alternate, and resumed nominal phases respect minimum spacing.
- All four external chipset phases occur at fenced FastRAM boundaries.
- Recovery actually occurs, including boundaries with odd outstanding debt.
- Data results and RESET/IRQ/RTE completion are correct.

All eight cases passed locally. Each chip-code case completed 48 FastRAM
reads and 64 writes; each FastRAM-code case completed 671 reads and 64
writes. Depending on the offset, the chip-code cases recovered 162–182
half-cycle events and the FastRAM-code cases recovered 552–1039. Every case
covered all four boundary phases and multiple odd-debt boundaries.
These counters describe the fixture, not a measured performance advantage.

Two further cases hold each half of a TAS operation for 5000 system
clocks, beyond the original counter capacity. They exercise both chip-side
and FastRAM instruction fetch. The FastRAM-code case passed with 9014
clocks in fallback and a maximum recovery debt of 510. The tests require
both long transactions, actual fallback, no acknowledgement while busy,
phase alternation/spacing and correct completion of the full program.
Normal cases explicitly require zero fallback activity. The runner requires
the fixture's final PASS line as well as a zero simulator exit code, since
the upstream overflow guard itself uses `$finish`.

Set `JOTEGO_PHASE_BUILD` to retain the simulator and logs in a chosen
location. For a single diagnostic case:

```sh
JOTEGO_PHASE_BUILD=/tmp/classic-jtphase \
  bash tests/classic/jotego_phase_test.sh +FAST_CODE=1 +DELAY=3
```

## Full-system integration evidence

The `AMIGA_CLASSIC_JTFRAME` branch in `cpu_wrapper_classic.v` feeds the
existing `ph1`/`ph2`, `sel_z2ram`, `ramready`, bridge DTACK and CPU bus pins
through this adapter into the unmodified `jtframe_m68k`. Address/data,
Autoconfig, reset and IRQ routing remain those of the Classic wrapper.
`classic.qip` includes this adapter, the pinned JTFRAME files and the same
FX68K QIP only for the `jtframe` variant. `JTFRAME_MCLK=28375160` supplies
the vendor's diagnostic frequency constant; the phase ratio is explicitly
1/4 and the nominal reference remains the existing input phases.

The full-system fixture uses the real `emu`, HPS upload, chipset bridge,
SDRAM controller, DDR controller, cache and write buffer. The synthetic
ROM configures 2 MiB Chip and 8 MiB Fast through the public host/Autoconfig
paths. It checks both byte lanes of TAS, accesses conflicting cache lines
before rereading the modified word, writes a function into FastRAM and
executes it with JSR/RTS. No CPU registers, acknowledgements or memory data
are forced. The memory-device model's latency and write backpressure are
parameters; the production DDR/cache RTL is unchanged.

| Scenario | Observed result |
| --- | --- |
| A500 OCS baseline | Full generic 256 KiB HPS ROM upload and guest PASS |
| A500 Plus, ordinary DDR | Guest PASS; 12 DDR reads, 22 write beats; 32 recovered phases; maximum debt 1; zero fallback |
| A500 Plus, DDR read latency and write gap both 24000 DDR clocks | Guest PASS; 10 DDR reads, 22 write beats; read/write fallback in 10/5 AS cycles; 174126 system clocks in fallback; maximum debt 510 |
| A600, ordinary DDR, cold boot then external RESET without reupload/remount | Two guest PASS signatures; each boot 12 DDR reads, 22 write beats, 1120 IDE and 20 Gayle selected cycles |

The passive JTFRAME monitor also checks phase alternation, minimum spacing,
chip-cycle equality to the nominal phases, direct bridge DTACK and no
fallback acknowledgement while DDR/cache is busy. It requires actual
FastRAM instruction fetch and the TAS-address read/write strobes. Long-DDR
runs must enter fallback on **both** reads and writes; ordinary runs must
never enter it. The A600 ROM additionally verifies Gayle ID/configuration,
all 256 IDENTIFY words with selected fields checked, status/IRQ semantics
and the native CS2 reset signature.

`Minimig.sv` resets `amiga_clk` immediately from the public reset, whereas
CPU reset arrives later through `reset_d` and syscontrol. During that
aborted-cycle interval the external nominal phase reference is itself
resetting. The monitor therefore suspends only comparisons with that
reference while `reset || reset_d` is asserted. Alternation, spacing and
DTACK checks remain active until actual CPU reset. The reboot run observed
one such reference transition and then completed the entire second boot.
No adapter or vendor RTL change was needed for this test qualification.

Reproduce the integrated checks with Verilator 5.032 or later:

```sh
bash tests/classic/system_test.sh jtframe /tmp/classic-jtframe-ocs
bash tests/classic/system_test.sh jtframe /tmp/classic-jtframe-plus a500plus
CLASSIC_DDR_LAT=24000 CLASSIC_DDR_WRITE_GAP=24000 \
  bash tests/classic/system_test.sh jtframe /tmp/classic-jtframe-stalled a500plus
SYSTEM_REBOOT=1 \
  bash tests/classic/system_test.sh jtframe /tmp/classic-jtframe-a600 a600
```

The extended Plus/A600 ROM tests also run with the other CPU variants.
The phase-specific monitor is always compiled for JTFRAME, including the
A500 profile. Its FastRAM/TAS/fetch coverage is enabled by the actual applied
FastRAM status bits, allowing one simulator binary to be reused across
profiles without losing the monitor. `build.config`
records the CPU, model, DDR parameters and reboot option beside the source
hashes and simulation log. DDR defaults remain 16 clocks of read latency
and zero extra write gap.

## Limits

The direct bridge's device/DMA waits remain real waits. This experiment
provides no external CPU-bus-owner contract: BR/BGACK remain inactive as in
the existing Classic 68000 paths. Arbitrarily long artificial memory stalls
fall back to nominal CPU wait states; the bounded vendor counter no longer
has to represent their whole duration. The tested default watchdog is
1024 system clocks, with the supported 8..2048 range bounded by the fixed
1/4 phase generator's maximum charge rate.

These are digital-model integration results, not Quartus synthesis/timing,
physical DE10-Nano, runtime PAL/NTSC PLL reconfiguration or broad software
compatibility results. The reset fixture keeps clocks and PLL lock running;
it does not model analog relock, power loss or FPGA reconfiguration.
No performance benefit is claimed from the recovery or transaction counts.
