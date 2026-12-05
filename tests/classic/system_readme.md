# Amiga Classic full-system simulation

Run from the repository root with Verilator 5.032 or a compatible version,
Python 3, Make and a C++ compiler installed:

```sh
tests/classic/system_test.sh fx68k /tmp/classic-system-fx68k
tests/classic/system_test.sh nuked /tmp/classic-system-nuked
```

`JOBS` controls compiler parallelism (default 4). `SYSTEM_TRACE=1` prints the
first 100 CPU reads after the ROM transfer. Each build directory retains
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

## Simulation models and limits

The existing system-test SDRAM/DDR models provide memory-device behaviour.
The PLL model supplies the original 4:1 system-clock relationship from the C++
driver. `prepare_sim.py` generates the documented equivalent registered SDRAM
pad driver for Verilator; Quartus still consumes the original source. The
Altera RAM simulation model replaces the vendor primitive.

This test establishes integration under these digital models. It is not a
Quartus synthesis/timing result, physical DE10-Nano test, Kickstart/AmigaOS
compatibility result, or validation of an entire software library. The default
profile is A500 OCS. Separate directed suites cover the model configuration,
controllers, IDE and ADF read/write paths.
