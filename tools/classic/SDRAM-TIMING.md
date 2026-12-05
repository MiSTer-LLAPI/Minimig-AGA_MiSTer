# SDRAM address output capture timing

## Scope and status

The exception in `AmigaClassic.sdc` applies only from the core's `clk_sys`
clock to the `ram1.sd_addr` and `ram1.sd_ba` output registers. It models their
existing capture schedule with the **static PAL PLL**, whose fast and system
outputs have a 4:1 ratio and aligned rising edges. It does not assert that a
fit passes, validate external SDRAM timing, or cover live PLL reconfiguration,
relocking or NTSC. The normal clock, uncertainty and corner checks still apply.

## Why these outputs have two fast cycles

The relevant source is [`../../rtl/amiga_clk.v`](../../rtl/amiga_clk.v),
[`../../rtl/sdram_ctrl.v`](../../rtl/sdram_ctrl.v), and the `amiga_clk`/`ram1`
connections in [`../../Minimig.sv`](../../Minimig.sv). The active PLL parameters
are in [`../../rtl/pll/pll_0002.v`](../../rtl/pll/pll_0002.v).

`c1` is a register in the `clk_sys` domain. In `sdram_ctrl`, the first fast edge
after a `c1` rise detects `!old_7m && c_7m`, sets the state to zero and sets
`p_act` when initialisation allows it. The two output buses always receive
`row`, whose live chip/CPU address branches are selected only by `p_act`.

| Edge relative to a system rising edge | Relevant action |
| --- | --- |
| 0 | System registers launch the address and `c1`; the coincident fast edge uses their previous values. |
| First fast edge | The controller recognises the new `c1`; `p_act` becomes active after this edge. The output registers still sample the fast-domain feedback branch. |
| Second fast edge | With state zero and `p_act` active, the output registers sample the live row address. |
| Other fast edges | The output registers sample the registered `p_addr`/`p_ba` feedback. |

Consequently, a `clk_sys` launch that can affect the live row has two fast
periods before its relevant output capture. With no active request, `row`
continues to select the feedback branch. Fast-domain launches through that
branch, the write buffer or cache retain their ordinary timing requirements.

`p_addr` and `p_ba` are deliberately excluded. In particular, `p_addr` also has
initialisation and CAS assignments selected by `next_state`, including a
direct `c1` fanout. The live-row capture observation does not establish a
multicycle requirement for that separate control cone. `p_act`, `old_7m`, the
state registers and all command outputs also remain outside the exception.

## Evidence and constraint meaning

The passive full-system helper in `/tmp/classic-sdram-phase-evidence/`
(`phase_main.cpp`, `captures.csv`, `run.log`) observed the original controller
without changing its RTL or preloading memory. The A500 Plus synthetic ROM
completed its ChipRAM and DDR tests. Every observed `p_act` capture had state
zero and occurred two fast periods after the latest system rising edge:
4,151,799 capture opportunities, including 430,228 live chip captures. The
same assertion covered 288 external RESET alignment/duration combinations.
These are simulation observations supporting the source-level argument, not
an exhaustive analogue or hardware proof. The helper is an investigation
artifact. The persistent observer is
[`../../tests/classic/sdram_phase_monitor.sv`](../../tests/classic/sdram_phase_monitor.sv),
also connected to the full-system bench for all CPU targets and model
profiles. It checks the source/fast ratio, the capture phase/state, the
registered output value and the feedback branch outside `p_act`, including
reset and the final pending capture.

Run [`../../tests/classic/sdram_phase_test.sh`](../../tests/classic/sdram_phase_test.sh)
for the directed test using the real `amiga_clk` and SDRAM controller. Four
startup phases with 288 reset cases each covered 1,152 cases and 46,588
registered captures. Three disposable mutations were rejected: an early
capture, a live-address bypass of `p_act`, and corrupted registered data.

The SDC uses `-setup -end 2` and `-hold -end 1`. `-end` measures the adjustment
in destination-clock periods. The hold assignment compensates the setup
shift and retains the original hold relationship; no path is false-pathed.
This syntax is documented in the [Quartus 17 command reference][1] and the
same pair appears in the actual 17.0.2 Lite `initial-expanded.sdc` exported by
fit `cf8cdac` (the existing OSD exception). The new exception itself still
requires its own real-tool readback and timing reports.

The lookup requires the exact two core PLL clock names, their common master,
the expected output dividers and aligned waveforms. It requires all thirteen
address bits and rejects unexpected hierarchy, duplicate registers and
indices outside the two output buses. The `cf8cdac` FX68K and Nuked map reports
show both BA bits merged/eliminated as GND, so an absent bank-register
collection is expected; surviving BA bits may only be indices 0 and 1.

After loading the SDC in the fitted timing engine, inspect the expanded
constraints and both setup/hold reports. The intended setup relationship for
these slow-to-fast output paths is two fast periods, with the original hold
relationship. No claim about the result follows merely from adding the SDC.

## Readback contract

After saving all corner reports, `tools/classic/timing.tcl` queries actual
setup and hold path objects with `get_timing_paths`, limiting each query to
one path per endpoint. Every selected output must have a path whose
`get_path_info -to_clock` is the exact fast clock and whose destination clock
is not inverted. The independent `multiple_clock` check must also reject any
additional clock at these outputs; a single sampled path alone would not
prove uniqueness.

Separate queries restricted by `-from_clock clk_sys` read the four actual
setup/hold start/end multipliers. General queries may select fast-domain
feedback paths, which correctly retain their original multipliers. An output
without a slow path is explicitly listed; all outputs must still be covered
by the general queries, and at least one real slow path must exist. Slow-path
setup and hold endpoint coverage must agree.

The new SDC declares `classic_sdram_timing_contract` version 1, requiring
setup start/end 1/2 and hold start/end 0/1 on those slow paths. Removing the
multicycle calls while retaining the marker fails the readback. Without the
marker, the auditor accepts only SHA256
`085808550eb33cb19aa15600443a478659399f49f795340b549cffb9b3143190`, the exact
pre-exception SDC in `cf8cdac`; that mode explicitly requires the original
setup start/end 1/1 and hold start/end 0/0. Any other unmarked SDC fails. This
lets the new auditor examine an unchanged old fit without retroactively
claiming that the fit contains the new exception.

The evidence files are `sdram-output-paths.tsv`, `sdram-output-absent.tsv`,
`sdram-output-endpoints.tsv`, `sdram-output-path-identities.tsv` and
`sdram-output-complete.tsv`. The real 17.0.2 tool returns `node_...` IDs for
path endpoints and `reg_...` IDs for register collections. The auditor joins
these by exact API type/name, containing cell name/type, and all four edge
list signatures. It never substitutes ID prefixes. Both identities and the
path fields are written before rejecting an inconsistency.

A failed query or contract check leaves the partial data but no completion
marker and stops the audit before acceptance. The independent platform
collector still runs so that one API mismatch does not hide its evidence.
The path API and its clock/multicycle fields are documented in the Quartus 17
[`get_timing_paths`][2] and [`get_path_info`][3] references. The initial local
checks use synthetic API responses; real Quartus execution remains required.

[1]: https://resources.altera.com/quartushelp/17.0/tafs/tafs/tcl_pkg_sdc_ver_1.5_cmd_set_multicycle_path.htm
[2]: https://resources.altera.com/quartushelp/17.0/tafs/tafs/tcl_pkg_sta_ver_1.0_cmd_get_timing_paths.htm
[3]: https://resources.altera.com/quartushelp/17.0/tafs/tafs/tcl_pkg_sta_ver_1.0_cmd_get_path_info.htm
