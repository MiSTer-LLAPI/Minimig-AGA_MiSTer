# Native inputs through generic MiSTer HPS I/O

`classic_input_bridge.sv` translates generic `hps_io` PS/2 event outputs
into the existing Minimig CIA/userio event interface. It does not depend on
Main's special recognition of a core named `Minimig`.

The protocol and key positions were checked against
[`Main_MiSTer` at `6e943e565776eef92f198bf2d60fae41c66c1cf7`](https://github.com/MiSTer-devel/Main_MiSTer/tree/6e943e565776eef92f198bf2d60fae41c66c1cf7):

- `input.cpp`: `ev2ps2` and `ev2amiga` key-position tables.
- `support/minimig/minimig.cpp`: minimum ten milliseconds between keyboard
  events, Caps Lock's alternating make/break behaviour, and queueing.
- `user_io.cpp`: generic PS/2 mouse packet layout and Y inversion, compared
  with the special Minimig mouse path's signed deltas.

## Integration contract

All inputs and outputs use the `clk` domain, which must be the same domain
as `hps_io` and the Minimig CIA/userio instances. `ps2_key[10]` and
`ps2_mouse[24]` are event toggles, not pulses. A keyboard event uses bit 9 for
press/release and bit 8 for the extended Set 2 prefix.

The bridge emits data plus type (`0` X, `1` Y, `2` keyboard) and toggles
`kbd_mouse_level` once for each delivered event. It holds the type and data
for at least eight system clocks so CIA A can observe the toggle on
`clk7n_en` and capture the data on `clk7_en`.

The CIA interface has no host-side ready/acknowledge signal. The bridge
therefore reproduces the upstream ten-millisecond keyboard pacing in FPGA
logic, with a 32-byte FIFO instead of Main's 16-entry queue. `CLK_HZ` is a
clock-frequency upper bound; the default 29 MHz covers the existing PAL
and NTSC settings and gives at least ten milliseconds. Tests override
`KEY_PERIOD_CYCLES` to shorten simulation.

Connect `reset` to the input subsystem's startup/system reset. Keep it
independent of the CPU warm-reset chord so held-key tracking survives until
the physical keys are released. `reset_combo` is asserted while either PC
Control key and both GUI/Amiga keys are held; the caller must route it through
the core's normal warm-reset/stretcher logic.

`caps_lock` exposes the latched Caps Lock state for an optional host keyboard
LED. Physical Caps Lock release and repeated make codes do not generate
extra events. The two PC Control keys share one native Amiga Control state.
`queue_overflow` is a sticky diagnostic for a full keyboard queue; it clears
on subsystem reset. There is no backpressure channel to the host, so traffic
beyond the bounded FIFO can be dropped, as in the original host driver.

## Native keyboard and mouse scope

The table covers native keys, modifiers, arrows, numeric keypad and Help
(PC F11). F12 remains a host OSD key. GUI keys map to the two Amiga keys;
Page Up/Down supply the native keypad parentheses. The default backslash
position is the US mapping; the ISO extra key is also mapped. Generic PS/2
events cannot distinguish Linux `KEY_BACKSLASH` from the host's `KEY_F24`
international alias because Main encodes both as Set 2 `5D`. No claim of
complete international-layout equivalence is made for this initial bridge.

Mouse X and Y use the PS/2 packet's separate sign bits. Y is reversed back
to the direction expected by Minimig, and each incoming axis delta is
saturated to -127..127, matching Main's special Minimig path. Pending motion
is accumulated and drained as X/Y pairs, including when keyboard traffic is
queued. Three native mouse buttons are passed separately. Wheel and extra
button extensions in `ps2_mouse_ext` are ignored.

## Verification

```sh
bash tests/classic/input_bridge.sh
```

The test exercises actual CIA A SDR capture, not just output waveforms. It
also checks key mapping, make/break order, extended-vs-keypad distinction,
queued bursts, the minimum event and keyboard intervals, duplicate-make
suppression, Caps Lock, the reset chord, simultaneous keyboard/mouse traffic,
mouse sign/Y conversion, delta saturation, motion accumulation and native
buttons. These simulations do not substitute for USB keyboard/mouse tests
on the FPGA hardware.

## Runtime USER controller selection

`classic_controllers.sv` owns the USER output pins and offers four modes:

| Mode | USER connection | Logical controller assignment |
| --- | --- | --- |
| 0 | Released | USB P1 and P2 |
| 1 | Existing LLAPI 2P engine | LLAPI P1/P2, with the existing USB fallback |
| 2 | Native Amiga DB9 joystick | Native joystick as P1; USB P1 as P2 |
| 3 | Native Amiga DB9 mouse | Native mouse fixed to Amiga port 0; USB P1 on the other port |

The caller passes the same `joy_swap` setting to this selector and the
Minimig userio configuration. The selector leaves normal controller swapping
to userio. It uses `joy_swap` only to route the native mouse quadrature to
the input that reaches Amiga port 0. Native mouse buttons travel through
`mousebuttons`, so clicking cannot select userio's automatic joystick mode.
USB mouse buttons remain available and are ORed with native mouse buttons.

The native pin mapping matches the existing Amiga DB9 input assignment:

| USER input | Active-high controller bit | Native use |
| --- | --- | --- |
| 3 | 0 | Right / quadrature |
| 5 | 1 | Left / quadrature |
| 0 | 2 | Down / quadrature |
| 1 | 3 | Up / quadrature |
| 2 | 4 | Fire / left mouse button |
| 6 | 5 | Second fire / right mouse button |
| 4 | None | Unused by this native profile |

Only the two documented native SNAC mouse button lines are consumed. The
third USB mouse button is preserved. Native joystick and mouse modes leave
all USER outputs released. No MT32-pi or physical-floppy USER ownership is
present in this selector.

The request crosses into 50 MHz through two sampling stages. Each changed
request restarts a 7,500-cycle guard with every USER output released. A mode
is enabled only after that 150-microsecond interval; changing the request
again restarts the whole interval. The result is synchronized back to
`clk_sys` before its controller mapping is selected. Native USER inputs
also pass through two sampling stages.

The LLAPI engine receives released inputs and a forced inhibit whenever
LLAPI is inactive. The inhibit reaches the engine's `ENABLE`, clearing its
old decoded state, while the independent output mux prevents it from
driving USER. This reuses the repository's existing LLAPI implementation;
it does not claim support for a newer protocol version or rumble.

The OSD suppresses guest buttons and gamepad directions. Native mouse
quadrature holds its previous phase during OSD activity, avoiding a forced
phase change simply from opening the menu.

```sh
bash tests/classic/controllers.sh
```

This test checks the default guard's full 150-microsecond duration, rapid
mode changes, USER isolation, all native input pins, USB fallback, raw
quadrature on the correct Amiga port with either swap setting, button
routing, OSD behaviour, LLAPI decoded packet selection and inactive-engine
clearing. It injects decoded LLAPI packets for mapping tests; it does not
claim an end-to-end wire-protocol or physical-adapter test.

```sh
bash tests/classic/quadrature.sh
```

This regression connects the selector to the real `rtl/userio.v`, writes
its configuration and `JOYTEST` registers, and reads the real `JOY0DAT`
counter. It checks 384 native quadrature transitions across both axes,
both directions and both swap settings, with physical input changes at
varying asynchronous phases relative to the system and 7 MHz enable.
It also checks the CIA fire line, both POT input button lines and that
native mouse clicks do not enable automatic joystick selection.

The Classic userio edge-history registers advance on the same `clk7_en`
as the mouse counters. A negative-control run with the previous system-
clock sampling fails on the fourth transition, so the test detects the
edge-loss regression it is intended to prevent. The simulation covers
logical sampling and routing; it cannot measure physical adapter signal
quality or metastability on hardware.
