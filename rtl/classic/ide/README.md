# Native A600 ATA host using generic MiSTer image I/O

`classic_ide_host.sv` serves the management interface of the existing
`rtl/ide.v`. It replaces the ATA command processing normally performed by
Minimig-specific code in MiSTer Main. The guest still accesses Gayle and the
same ATA task-file/data registers.

The host uses the official `hps_io` virtual-image protocol: 512-byte blocks,
`WIDE=0`, one request at a time on the native master/slave ATA channel. No custom
MiSTer Main or Minimig-specific host command is required by this module.

## Connection

Use the chipset's 28 MHz clock for `clk`; all signals share that clock domain.
`reset` is active high. Image metadata is retained through reset and can arrive
while reset is asserted.

- Connect `ide_request` to `ide_c_req[2:0]`. Management address bit 4 is always
  zero; the removed second ATA channel is not used.
- Connect `ide_address`, `ide_write`, `ide_writedata`, `ide_read` and
  `ide_readdata` directly to the native Gayle management interface.
- Map local virtual devices 0 and 1 to `hps_io` image slots 4 and 5, after the
  four ADF slots. Set both corresponding `sd_blk_cnt` values to zero.
- Route `img_mounted[5:4]`, shared `img_size` and `img_readonly` into the host.
  The shared metadata is sampled only for a set mount bit. A zero-sized mount
  removes the device.
- The HPS byte buffer is shared with the floppy host. This module owns incoming
  bytes only during its acknowledged image transfer. Its two byte-output array
  elements point to the same 512-byte buffer because ATA serializes transfers.

The drive presence flags are written into `ide.v` through management register
6. Gayle enable/model selection remains the responsibility of the core's
configuration logic. Register 6 disables HOB/LBA48 and the optional CPU wait
extension; the guest uses normal ATA busy/DRQ polling and interrupts.

## Implemented command behavior

| ATA command | Behavior |
| --- | --- |
| `EC` IDENTIFY DEVICE | 256 words; 16-bit PIO, LBA28, actual mounted capacity, no DMA, LBA48 or write cache |
| `20/21` READ SECTORS | One or more sectors, one DRQ block per sector |
| `30/31` WRITE SECTORS | One or more sectors; completion follows the HPS write handshake |
| `C4/C5` READ/WRITE MULTIPLE | One-sector blocks, as advertised by IDENTIFY; requires enabling with `C6` |
| `C6` SET MULTIPLE MODE | Accepts 0 (disabled) or 1; larger values return ABRT |
| `40/41` READ VERIFY | Reads the requested sectors without a guest data phase |
| `91` INITIALIZE DEVICE PARAMETERS | Updates CHS heads and sectors per track |
| `90` EXECUTE DEVICE DIAGNOSTIC | Reports diagnostic result 01 |
| `10–1F` RECALIBRATE | Completes with cylinder zero |
| `70` SEEK | Completes as an image-backed no-data command |
| `E0/E1/E2/E3/E6` power-state commands | Complete without a physical drive power transition |
| `E7` FLUSH CACHE | Completes after previous writes; there is no local write cache |
| `EF` SET FEATURES | Accepts PIO mode selection and disabling the already absent write cache |
| Other commands | Return ABRT; no undocumented successful fallback |

Count zero means 256 sectors. LBA28 addresses and every complete requested range
are checked against image capacity before storage I/O. CHS starts with 16 heads
and 63 sectors per track and supports a changed geometry through command `91`.
Software SRST aborts the ATA command, drains an acknowledged transport transfer,
and restores the ATA reset signature. The transport wait states have a bounded
timeout (default approximately 9.5 seconds per wait stage at 28 MHz).

The data path preserves raw image byte order: the first image byte becomes
the low byte of an ATA word. Existing Gayle logic performs the Amiga-side byte
mapping. Read-only images reject write commands before exposing a data phase.

## Image format and limits

The image is a **raw whole disk**, addressed in 512-byte sectors. An existing RDB
or partition table remains ordinary image data. This module does not synthesize
an RDB, apply partition offsets, parse VHD/CHD containers, or attach a bare
filesystem image as a fabricated partitioned disk. The reported capacity is the
whole-sector part of the image, capped at the LBA28 limit of 268,435,456 sectors.

There is no ATAPI/CD-ROM support, DMA, 32-bit PIO, LBA48 or write caching. The
generic HPS block protocol provides completion acknowledgements but no separate
filesystem `fsync` operation or per-request I/O error code. Consequently, FLUSH
does not add an OS-level durability guarantee, and transport acknowledgement
cannot expose an underlying host read/write error that Main does not report.

Changing or removing an image during a guest transfer is not a transactional
hot-swap facility. Mount images while the Amiga is reset or inactive.

## IDENTIFY geometry and timing

Word 1 preserves the original exact calculation: `floor(sectors / 1008)`,
limited to 65,535 cylinders and raised to 1 for a nonempty image whose quotient
is zero. An empty image has zero cylinders. The capacity words 60/61 still
report the mounted whole-sector capacity, independently of this CHS limit.

Each device calculates and stores its IDENTIFY geometry when mount metadata
arrives. The calculation takes 32 clocks after the last mount strobe and uses
one 11-bit comparison/subtraction per step. IDENTIFY only reads the registered
result; it no longer places a complete combinational divider before the
management-data register. No clock constraint or timing exception is used to
hide that arithmetic path.

A new mount restarts only that device's calculation, including a replacement
on the final calculation clock. The other device proceeds independently.
Amiga reset retains both the metadata and the calculation. If IDENTIFY reaches
a pending result, it keeps ATA busy and emits no new FIFO word until the
geometry is ready; DRQ/data publication otherwise follows the existing
management protocol. This does not add transactional hot-swap semantics.

## Verification

Run `tests/classic/ide_test.sh`. It uses the actual `rtl/ide.v`, the existing
dual-port RAM simulation model, an ATA guest driver, and an independent HPS
byte-buffer/image fixture. It checks IDENTIFY, read/write byte order, multi-sector
LBA transfers, master/slave isolation, CHS and head carry, read-only behavior,
range errors, zero-count semantics, MULTIPLE negotiation, unsupported commands,
FLUSH, software reset and transport timeout.

The same suite also compares the mount-time calculator with an independent
division reference at every unsaturated quotient boundary and the saturation
boundary, sweeps all remainders in selected ranges, checks 32-bit extremes,
and replaces mounts at every calculation phase. The actual ATA fixture checks
word 1 and capacity through master/slave mounts, a remount before word 1,
and reset during calculation, without requesting image blocks for IDENTIFY.

This test verifies the FPGA management/data protocol. Integration with the full
RBF, official Main, Kickstart/scsi.device and physical hardware remains required.

## Primary implementation references

- [MiSTer Main `ide.cpp`, pinned revision](https://github.com/MiSTer-devel/Main_MiSTer/blob/6e943e565776eef92f198bf2d60fae41c66c1cf7/ide.cpp):
  task-file management protocol, command/status meanings and register packing.
- [MiSTer Main `ide.h`, same revision](https://github.com/MiSTer-devel/Main_MiSTer/blob/6e943e565776eef92f198bf2d60fae41c66c1cf7/ide.h):
  ATA status/error constants and host command state definitions.
- The local `rtl/ide.v`, `rtl/gayle.v`, `rtl/bram.vhd` and `sys/hps_io.sv`:
  management strobes/FIFO behavior, Amiga byte mapping and virtual-image I/O.

The host is a new RTL implementation. It does not import the Main process or
copy a filesystem/RDB translation layer into the FPGA.
