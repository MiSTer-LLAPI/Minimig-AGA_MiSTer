# Amiga Classic full-system simulation

Run from the repository root with Verilator 5.032 or a compatible version,
Python 3, Make and a C++ compiler installed:

```sh
tests/classic/system_test.sh fx68k /tmp/classic-system-fx68k
tests/classic/system_test.sh nuked /tmp/classic-system-nuked
tests/classic/system_test.sh fx68k /tmp/classic-model-fx68k-plus a500plus
tests/classic/system_test.sh fx68k /tmp/classic-model-fx68k-a600 a600
SYSTEM_REBOOT=1 tests/classic/system_test.sh fx68k /tmp/classic-model-a600-reboot a600
SYSTEM_REBOOT=1 tests/classic/system_test.sh jtframe /tmp/classic-jtframe-a600 a600
CLASSIC_DDR_LAT=24000 CLASSIC_DDR_WRITE_GAP=24000 \
  tests/classic/system_test.sh jtframe /tmp/classic-jtframe-stalled a500plus
```

The optional third argument selects `a500`, `a500plus` or `a600`; the default
remains A500 OCS. `JOBS` controls compiler parallelism (default 4).
`SYSTEM_TRACE=1` prints the first 250 chip-bus reads after the ROM transfer and
each extended-test stage. This passive trace precedes the CPU wrapper's
Autoconfig data substitution and does not show Fast RAM cycles.
Each build directory retains
`build.log`, `simulation.log`, `source.sha256`, the generated ROM and simulator.

## What the test exercises

The bench instantiates the real `emu` top in `Minimig.sv`, its independent
Classic frontend, the selected CPU, memory controllers, bus bridge, CIAs and
OCS/ECS chipset. It drives the generic HPS file-download protocol through
`hps_io`, including `IOCTL_WAIT` backpressure, to transfer all 262,144 ROM bytes.
The ROM is not injected directly into a memory array. The CPU starts through
the actual reset/overlay path after the frontend has completed the upload.

The original, CC0 diagnostic program in `system_rom.py`:

1. Reads its stack/reset vectors from the ROM overlay.
2. Configures and reads CIAA DDRA/PRA, then removes the overlay.
3. Writes and reads a long word in ChipRAM.
4. Writes one byte and verifies the other byte in that word is preserved.
5. Writes DMACON and verifies DMACONR.
6. Writes COLOR00 and checks the OCS DENISEID selected by the default A500 profile.
7. Branches to a failure signature if any comparison fails; otherwise it writes
   `0x600d0001` to an unmapped mailbox address observed by the bench.

A successful run requires that explicit CPU-written signature, the COLOR00
write, `rom_loaded=1`, and no ROM-loader error. The testbench does not force the
CPU PC, registers, bus acknowledgements or completion state.

## Extended model and memory profiles

The Plus and A600 runs use the same top, CPU and HPS download path. They send
the 128-bit status command through real `hps_io`, requesting 2 MiB Chip RAM
and 8 MiB Fast RAM. The original default A500 ROM remains byte-for-byte
unchanged. Extended ROMs perform these additional checks:

| Check | A500 Plus | A600 |
| --- | --- | --- |
| ECS DENISEID | Required | Required |
| Distinct contents in all four 512 KiB Chip RAM banks and the top word | Required | Required |
| Zorro II Autoconfig size/type and assignment to `$200000` | 8 MiB Fast | 8 MiB Fast |
| Fast RAM words/longwords, a 64-bit DDR boundary, both byte lanes and `$9FFFFF` | Required | Required |
| TAS on both byte lanes, cache eviction/reread and JSR/RTS to a function written in FastRAM | Required | Required |
| Chip RAM contents preserved after Fast RAM accesses | Required | Required |
| Native Gayle/IDE register selection | Must remain absent | Must be present |
| Gayle ID sequence and configuration register readback | Unmapped accesses only | Required |
| ATA IDENTIFY, CS1/CS2 status and IRQ acknowledgement | Not exposed | Required |
| Native CS2 software reset and ATA reset signature | Not exposed | Required |

The bench passively counts accepted DDR read commands and write beats after
the Autoconfig stage begins. Both counts must be nonzero, in addition to all
guest comparisons succeeding; a cached or incorrectly aliased substitute
cannot pass without using the DDR port. It also checks the applied status and
actual IDE configuration (`0` for Plus, `3` for A600 with master mounted).
The latter guards against simulation tools incorrectly treating initialized
local configuration registers as fresh values on every clock.

Both extended profiles receive metadata for a synthetic 1 MiB raw master HDF
through the generic HPS mount commands. The A600 IDENTIFY check reads all
256 words and verifies selected capability/capacity fields; no disk block is
requested or supplied. Mounting the same metadata on Plus proves that media
presence does not accidentally expose native IDE there. These checks cover
controller integration and register decode, not filesystem or block I/O.

Stage numbers printed by the CPU are: `1` Chip RAM, `2` Fast RAM, `3` model
registers, `4` A600 IDENTIFY, and `5` A600 software reset. Any failed guest
comparison writes `0xbad00001`; a stalled device polling loop reaches the
simulator timeout. No unmapped read value is assumed.

The JTFRAME variant also binds a passive phase monitor. Its directed and
integrated timing checks, reset-reference qualification and long-stall
fallback evidence are documented in
[the adapter notes](../../rtl/classic/jotego/experimental/README.md).
`CLASSIC_DDR_LAT` and `CLASSIC_DDR_WRITE_GAP` control only the memory-device
simulation (defaults 16 and 0); production DDR/cache logic is unchanged.
`build.config` records those build-time parameters beside the source hashes.

## SDRAM address capture monitor

Every CPU/profile now includes `sdram_phase_monitor.sv`. It observes the actual
system and fast clocks, the controller's row selection and its registered
address outputs. An active row must be captured in state zero exactly two
fast edges after a system edge. Outside that window, the row must come from
the fast-domain feedback registers. The following edge verifies the actual
registered output, including any pending comparison at the end of simulation.
Reset never disables these checks; the reset counter reports sampled pulses,
so a shorter pulse need not increment it.

Before generating the first clock edge, the C++ runner evaluates the model
with the clocks low. This completes the PLL simulation model's initial
assignments before driving its public clock registers. Driving them before
that initial evaluation would discard the first fast edge and produce a
partial first system-clock period, which the monitor correctly rejects.

`bash tests/classic/sdram_phase_test.sh` runs a separate lightweight regression
using the real Amiga clock generator and SDRAM controller. Four initial clock
alignments each exercise 288 reset timing/duration pairs. The passing run
checked 46,588 captures; three deliberate faults in disposable copies are
rejected for early capture, a phase-gate bypass and incorrect registered data.
The monitor's scheduling was checked in Icarus and Verilator. This is evidence
for the narrow internal output-register relationship described in
[SDRAM-TIMING.md](../../tools/classic/SDRAM-TIMING.md), not external pin timing
or a claim about PLL relock.

## Reset without another upload

`SYSTEM_REBOOT=1` adds a second execution after the first CPU-written PASS.
The driver pulses the public `RESET` input, verifies the guest is held in
reset with its completed ROM still valid, and waits for a new PASS from the
entire diagnostic. It sends no second ROM upload, status command or image
mount. The ROM bytes in SDRAM and image metadata must survive while their
controllers reinitialise. This regression catches a frontend that loses `rom_loaded` on a
platform reset and consequently leaves the guest halted indefinitely.

The mode models a board reset with continuing clocks; the PLL model keeps
`locked` asserted. It does not simulate analog PLL relock, a stopped clock,
power loss or FPGA reconfiguration.

## Simulation models and limits

The existing system-test SDRAM/DDR models provide memory-device behaviour.
The PLL model supplies the original 4:1 system-clock relationship from the C++
driver. `prepare_sim.py` generates the documented equivalent registered SDRAM
pad driver for Verilator; Quartus still consumes the original source. The
Altera RAM simulation model replaces the vendor primitive.

This test establishes integration under these digital models. It is not a
Quartus synthesis/timing result, physical DE10-Nano test, Kickstart/AmigaOS
compatibility result, or validation of an entire software library. These
memory checks sample boundaries and byte lanes rather than exhaustively
testing every memory cell, DMA interaction or CPU instruction. The extended
profiles exercise two specific maximum-memory configurations, not every
menu combination. Separate directed suites cover the model configuration,
controllers, IDE block service and ADF read/write paths.
