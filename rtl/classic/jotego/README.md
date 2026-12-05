# JTFRAME timing variant

**Status: experimental Classic integration passed digital simulation, including
real DDR/cache controllers and A600 external-reset reboot. Quartus timing
and physical hardware validation remain pending.**

JTFRAME's default `jtframe_m68k` instantiates FX68K. This directory supplies
the Jotego timing variant of the same CPU implementation. The guarded
`jtframe` target adds an explicit Classic phase-boundary adapter; it is not
a second independent 68000 implementation. The menu identifies it as
`JTFRAME / FX68K (experimental)`.

## Source and licence

The four Verilog files are unmodified copies from
[`jotego/jtcores` at `e379464c72b4d42536eb25f0c2051fa77fdf6a12`](https://github.com/jotego/jtcores/tree/e379464c72b4d42536eb25f0c2051fa77fdf6a12),
under **GPL-3.0-or-later**, with their SPDX copyright notices retained.
The original repository paths and Git blob IDs are:

| File in this directory | Original path below `modules/jtframe/hdl/` | Git blob SHA-1 |
| --- | --- | --- |
| `jtframe_m68k.v` | `cpu/jtframe_m68k.v` | `49294fe25a43e148503ebfd06691c3666f4293e2` |
| `jtframe_68kdtack_cen.v` | `cpu/jtframe_68kdtack_cen.v` | `eb26b6bbea2efc8e59099774adc0aa3bc4848ba7` |
| `jtframe_freqinfo.v` | `clocking/jtframe_freqinfo.v` | `ec744fc8d0a15a97ec3887fdbb51855baa14a5e7` |
| `jtframe_bcd_cnt.v` | `jtframe_bcd_cnt.v` | `83c8ddabbcc4be22cad8bde0f69b72d6a0fc148a` |

The DTACK module's last change at this pin is
[`a179f91ead02645713a39f3fbdf4856351538494`](https://github.com/jotego/jtcores/commit/a179f91ead02645713a39f3fbdf4856351538494).
The frequency counter and BCD counter are its two support modules.
No additional FX68K copy is included here; the integration uses the same
pinned FX68K as the Classic reference build.

## The useful difference

`jtframe_68kdtack_cen` distinguishes an artificial memory delay from a real
board wait. At an artificial delay it suppresses the FX68K phase that would
sample DTACK, keeps the memory request alive and records the phases withheld.
When memory becomes ready, it can replay those phases. With `bus_legit`,
`bus_ack`, or active `BGACKn`, it delivers nominal phases and does not create
or repay that debt. Its `waitn` input describes additional whole CPU clocks
required by the emulated board.

In Classic, only CPU requests routed to the dedicated FastRAM DDR port
use artificial-delay recovery through the phase-fence adapter. The following **must not** be classified this
way: Agnus/DMA chip-bus contention, Blitter arbitration, CIA E-clock waits,
ROM/chipset accesses through `minimig_m68k_bridge`, or modelled expansion
board wait states. The existing bridge's `chip_dtack` therefore remains the
authority for every access through that bridge.

## Why a direct connection is insufficient

The existing Minimig CPU enables are phase-related to `c1`, `clk7_en` and
`clk7n_en`. The bridge latches bus controls and schedules acknowledgement
against those chipset phases. JTFRAME instead maintains its own divider and
alternating-phase state. Its legitimate-wait protection preserves the
**frequency** of the CPU phases; it does not promise that Phi1 remains on the
same external chipset phase after recovery has been interrupted.

The characterization test reproduces this case without changing the
upstream generator:

1. A read waits on an artificial memory delay.
2. The read completes through its S4/S6/S7 phase sequence and releases AS.
3. There are eleven suppressed half-cycle events still to repay.
4. The integration marks the following interval legitimate, as a direct
   `bus_legit = !ramsel` mapping would do outside FastRAM.
5. No recovery events leak into that interval, but Phi1 and Phi2 are inverted
   relative to the nominal phase reference in ten observed slots.

This is an integration counterexample, not a defect claim against JTFRAME's
arcade uses. It demonstrates that a direct connection is insufficient to
claim phase-exact Amiga behaviour. The harness models bus transitions; it
does not boot an Amiga or replace a full FX68K/chipset simulation.

## Implemented phase-boundary policy

`experimental/classic_jtframe_phase_fence.sv` fences **every** completed
FastRAM AS cycle. It stops recovered phases as soon as AS rises, discards
remaining phase debt and waits for the next expected nominal half-cycle.
The next bus transfer therefore starts on the fixed chipset phase. This
avoids having to predict the next address before AS; `fast_select` must
remain stable throughout each active AS cycle, including a TAS strobe gap.

Only FastRAM uses the JTFRAME generator. Chip RAM, ROM, CIA and custom
registers keep the original phases and bridge DTACK. A 1024-system-clock
watchdog prevents the finite vendor recovery counter from overflowing.
On expiry it discards debt and resumes nominal phases in the same active
CPU cycle, waiting for the real DDR/cache acknowledgement. It never resets
the CPU to escape a stall. Neither vendor RTL nor FX68K is modified.

The adapter deliberately gives up some recovery at boundaries and may add
entry/alignment delays. No performance gain or cycle-identical software
timing is claimed. See [the adapter documentation](experimental/README.md)
for the contract, ten directed phase tests, integrated DDR/TAS/FastRAM-code
proofs and reset qualification.

## Reproduce the characterization

From the repository root with Icarus Verilog installed:

```sh
bash tests/classic/jotego_characterization.sh
```

The test checks phase alternation, preservation of every nominal phase
during a legitimate wait, held phases during artificial latency, exact
repayment of the twelve events withheld in its recovery scenario, and the
phase-boundary counterexample above. Expected output includes:

```text
PASS: legitimate device/DMA waits retain every nominal phase
PASS: artificial latency holds phases and repays 12 withheld events
OBSERVED_UNRESOLVED: 10 nominal slots have inverted Phi1/Phi2 after a transfer with 11 phases still owed
PASS: characterization completed; Amiga integration remains gated on phase alignment
```

The final characterization messages describe the **direct upstream-generator
connection** tested by that historical fixture. Its counterexample remains
reproducible; the separate adapter and full-system suites test the solution.
The characterization alone does not establish integration. No Kickstart/
AmigaOS compatibility, synthesis, timing-closure or physical hardware result
is claimed by these simulation tests.
