# Amiga Classic: PAL and NTSC timing analysis

## Status and decision

Read-only design review of source commit
`eafc4621620e4a794720e8098b3d3a8a0ec25cba`, dated 2026-12-05.
This document adds no constraints, changes no acceptance criteria and reports
no new Quartus result. The current build checks the fitted **static PAL PLL**.
Its result must remain labelled that way even if every reported slack passes.

The same fitted design can be subjected to separate PAL and NTSC timing
scenarios. A second placement and routing run is not inherently necessary to
ask whether the existing routes meet the NTSC clock requirements. However,
changing generated-clock constraints alone does not demonstrate that the
timing model represents the reconfigured fractional PLL, its uncertainty or
the transition between modes. The first step is to inspect the actual PAL
fit and reports; implementation of an NTSC scenario remains a follow-up.

## Clock configuration in the source

The relevant files are:

- [`../../Minimig.sv`](../../Minimig.sv): core PLL instance and the
  `CLK_50M`-clocked PAL/NTSC reconfiguration sequencer.
- [`../../rtl/pll/pll_0002.v`](../../rtl/pll/pll_0002.v): synthesised
  Altera PLL configuration, generated for Quartus 17.0.
- [`../../sys/pll_cfg/altera_pll_reconfig_core.v`](../../sys/pll_cfg/altera_pll_reconfig_core.v):
  management-register decoding and DSM update.
- [`../../rtl/amiga_clk.v`](../../rtl/amiga_clk.v): chipset clock enables.

The PLL reference is 50 MHz. Its integer feedback divider is `M=5+4=9`,
the `N` divider is bypassed, and the fractional carry width is 32 bits.
The output counters are `C0=2+2=4` and `C1=8+8=16`. Both outputs have
programmed phase `0 ps` and duty cycle 50%. The active generated-module
parameters and counter settings determine those phases; comments containing
old GUI values in the wrapper are not alternative active configurations.

The runtime sequencer writes management register 0 with 0 (waitrequest mode),
register 7 with the selected DSM value, and register 2 to start the operation.
It does not rewrite the M, N or C counters, dynamic-phase register, charge pump
or loop-filter settings. Register 7 selects:

| Mode | DSM fractional value K |
| --- | ---: |
| PAL | 343817200 |
| NTSC | 702807747 |

Using the fractional-divider formula in Altera AN 661 [1], the nominal output
frequency for a counter C is:

```text
f_out = 50,000,000 Hz × (9 + K / 2^32) / C
```

The following values are calculated from the actual integers in the source,
not measurements of a board:

| Signal or logical rate | PAL | NTSC |
| --- | ---: | ---: |
| `clk_114`, C0 | 113.500639749691 MHz | 114.545439751237 MHz |
| `clk_114` period | 8.810523026173 ns | 8.730159857710 ns |
| `clk_sys`, C1 | 28.375159937423 MHz | 28.636359937809 MHz |
| `clk_sys` period | 35.242092104691 ns | 34.920639430840 ns |
| Chipset/68000 7 MHz logical rate, `clk_sys/4` | 7.093789984356 MHz | 7.159089984452 MHz |
| E-clock logical rate, `clk_sys/40` | 0.709378998436 MHz | 0.715908998445 MHz |

NTSC increases both PLL output frequencies by approximately **0.920523447%**.
The ratio `clk_114 : clk_sys` remains exactly **4:1**. The common frequency
before the C counters is 454.002558998764 MHz for PAL and
458.181759004947 MHz for NTSC. These are the frequencies after the PLL's VCO
post-divider, consistent with `pll_vco_div(2)` and the generated
`pll_output_clk_frequency` parameter; they should not be confused with the
undivided physical oscillator frequency [1].

`amiga_clk` implements the lower rates as register values and clock enables
within `clk_sys`. Its `c1` and `c3` phases are separated by one `clk_sys`
period, or 90 degrees of the logical 7 MHz cycle. They do not justify adding
independent 7 MHz FPGA clocks or new multicycle exceptions. The FX68K path
uses the existing clock enables; the Nuked path uses `clk_114` and sampled
7 MHz clock levels. The source also assigns `CLK_VIDEO = clk_114`.

## Programmed phase and runtime behaviour

The nominal steady-state model retains the two zero-phase outputs and their
4:1 relationship. Reconfiguration changes the fractional feedback value, not
the output counter phases. This describes the programmed configuration; it
does not establish measured phase alignment during or after a live switch.

AN 661 explicitly treats changes to the fractional feedback value as loop
changes which can require relocking. It recommends suppressing clock outputs
during such changes and resynchronising the PLL when output-clock phase
relationships matter [2]. The present core has PLL self-reset enabled and
derives its logic reset from loss of `locked`; the top-level PLL `rst` input
is not explicitly driven by the reconfiguration sequencer. That inherited
arrangement should be evaluated on hardware before claiming that every
transition maintains usable clocks and phase alignment. This review does not
establish a failure or propose changing that sequence before the first fit.

An ordinary static timing analysis represents a steady-state clock waveform.
It cannot establish the absence of over-frequency transients, runt pulses,
lock interruptions or mode-switch state corruption.

## Proposed same-fit NTSC scenario

This is a proposal, not an installed or validated script.

1. Retain the completed fitted database and the exact source identity. Run
   PAL and NTSC in separate fresh timing netlists or separate `quartus_sta`
   invocations against that database. Each scenario must retain its own
   complete reports.
2. Load the project's existing SDC. For the PAL baseline, export the actual
   clock definitions and constraints with `write_sdc -expand` after updating
   the timing netlist [3]. Record the two core PLL clock names, source pins,
   targets, master clocks, waveform, phase and active register counts.
3. In the NTSC scenario, replace only those two generated-clock definitions.
   Preserve their existing names, source/target pins and master relationships.
   Quartus 17 documents replacement when `create_generated_clock` uses the
   same name and target [4]. Do not alter the real 50 MHz reference, redefine
   the management clock, or change the HDMI/audio PLLs.
4. Preserve the existing clock groups and path exceptions. Confirm with
   `report_clock_transfers` that fast-to-system and system-to-fast transfers
   remain analysed and that the existing unrelated-domain cuts are unchanged
   [5]. Do not declare the two core outputs asynchronous or add multicycles.
5. Request clock-uncertainty derivation for the scenario, update the timing
   netlist and retain the generated uncertainty evidence. Resolve the model
   limitation discussed below before describing the scenario as NTSC timing
   closure. Do not silently reuse or suppress uncertainty assignments.
6. Analyse all available device corners for setup, hold, recovery, removal
   and minimum pulse width, retaining the current coverage reports. Check
   both modes: a faster nominal clock is not a substitute for checking all
   edge relationships and hold conditions in the other mode.

One convenient nominal constraint representation is 114.545440 MHz and
28.636360 MHz. Relative to the unchanged 50 MHz source, these use common
`-multiply_by 715909` and respective `-divide_by 312500` and
`-divide_by 1250000`, with phase 0 and duty cycle 50%. The integer ratios
preserve the exact 4:1 relationship. The rounded fast-clock frequency is
approximately 0.249 Hz above the calculated hardware frequency. This tiny
rounding is only a representation of nominal frequency, not an allowance for
PLL jitter or a proof that every timing check is conservative. Actual Quartus
clock reports must confirm the resulting periods and relationships before
these constraints are used.

Use the fitted names and pins from the expanded SDC instead of assuming
hierarchical names from RTL. There should be one active clock per core PLL
output in each scenario, rather than simultaneous PAL and NTSC clocks on
every register.

## Why `pll_cross_check` will differ

Quartus 17 defines `pll_cross_check` as a comparison between clock assignments
and PLL settings in design files [6]. The fitted PLL's initial parameters are
PAL. An NTSC generated-clock override deliberately differs from those static
parameters, so a discrepancy concerning those outputs is expected even if
the nominal NTSC constraint is correct.

That expected discrepancy is **not a passing result under the current gate**.
Keep the report and the current PAL zero-issue rule. Do not drop
`pll_cross_check` globally, rewrite its result to zero, or accept every warning
because a dynamic PLL exists. A future mode-aware assessment would need to
identify and verify the exact two clock differences against the runtime
register values, still reject all other inconsistencies, and state what
remains unverified. Such an assessment has not been implemented here.

The same applies to the other checks: an NTSC scenario must not hide missing
clocks, additional clocks at registers, generated-clock errors, loops or
missing/insufficient uncertainty.

## Clock uncertainty is a separate question

The Quartus 17 help says `derive_clock_uncertainty` calculates uncertainties
from characterised timing models and applies them at timing-netlist update.
It also describes PLL jitter/static-phase-error information output [7]. It
does not say that replacing a generated-clock waveform also changes the
physical fractional PLL parameters in the fitted model.

Consequently, a passing NTSC waveform analysis with the PAL fitted PLL does
not by itself prove that NTSC PLL jitter and phase error were represented.
Before promoting that analysis to a timing gate, inspect the actual
uncertainty assignments and PLL model information and establish which
configuration they describe. A supported characterisation of both PLL
profiles, or a documented conservative bound applied to the original fit,
is needed if the model remains tied to the initial settings. Do not invent a
margin or set uncertainty to zero to make the scenario pass.

A separate static NTSC compilation may help characterise the second PLL
configuration, but a successful second placement and routing result proves
the timing of that second fit. It does not retroactively prove the original
PAL fit running after reconfiguration. Any useful uncertainty information
from another build still has to be applied correctly when analysing the
actual deliverable's fitted routes.

This review found no basis for requiring a separate user-facing NTSC RBF
solely to perform the proposed timing analysis. It also found no basis for
marking `runtime_pll_modes_validated` true from a generated-clock override
alone. Hardware transition checks and external SDRAM, video and USER-port
timing remain separate from this steady-state internal timing question.

## Next action after the first fit

Inspect the real PAL clock, coverage and corner reports first. If that fit
passes its current gate, retain its database and export its expanded SDC and
uncertainty information. Those observed results can then guide a narrowly
scoped NTSC scenario and determine whether additional PLL characterisation is
necessary. No build, acceptance-parser or RTL change is made by this note.

## Primary references

1. Altera AN 661, [Fractional PLL Dynamic Reconfiguration Registers and Settings](https://docs.altera.com/r/docs/683640/current/an-661-implementing-fractional-pll-reconfiguration-with-altera-pll-and-altera-pll-reconfig-ip-cores/fractional-pll-dynamic-reconfiguration-registers-and-settings),
   covering Cyclone V/Arria V/Stratix V fractional dividers and VCO post-division.
2. Altera AN 661, [Design Considerations](https://docs.altera.com/r/docs/683640/current/an-661-implementing-fractional-pll-reconfiguration-with-altera-pll-and-altera-pll-reconfig-ip-cores/design-considerations),
   covering feedback changes, relocking, phase resynchronisation and waitrequest.
3. Quartus 17.0, [`write_sdc`](https://resources.altera.com/quartushelp/17.0/tafs/tafs/tcl_pkg_sta_ver_1.0_cmd_write_sdc.htm).
4. Quartus 17.0, [`create_generated_clock`](https://resources.altera.com/quartushelp/17.0/tafs/tafs/tcl_pkg_sdc_ver_1.5_cmd_create_generated_clock.htm)
   and [`get_clock_info`](https://resources.altera.com/quartushelp/17.0/tafs/tafs/tcl_pkg_sta_ver_1.0_cmd_get_clock_info.htm).
5. Quartus 17.0, [`report_clock_transfers`](https://resources.altera.com/quartushelp/17.0/tafs/tafs/tcl_pkg_sta_ver_1.0_cmd_report_clock_transfers.htm).
6. Quartus 17.0, [`check_timing`](https://resources.altera.com/quartushelp/17.0/tafs/tafs/tcl_pkg_sta_ver_1.0_cmd_check_timing.htm).
7. Quartus 17.0, [`derive_clock_uncertainty`](https://resources.altera.com/quartushelp/17.0/tafs/tafs/tcl_pkg_sdc_ext_ver_1.0_cmd_derive_clock_uncertainty.htm).
