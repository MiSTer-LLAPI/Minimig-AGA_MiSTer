# Amiga Classic uses the platform clock constraints and the CPU's own SDC.
# No blanket cross-domain multicycle exceptions are added.
derive_pll_clocks
derive_clock_uncertainty

# Static PAL, aligned 4:1 PLL outputs only. In sdram_ctrl, a c1 rise launched
# by clk_sys is recognised at fast edge 1; p_act then selects the live row,
# and sd_addr/sd_ba capture it at fast edge 2. At other edges their input is
# the fast-clocked p_addr/p_ba feedback. See tools/classic/SDRAM-TIMING.md.
# Keep p_addr/p_ba, p_act, old_7m, state and every other endpoint single-cycle.
# The matching end hold restores the original hold check; this is not a cut.
proc classic_sdram_output_multicycle {} {
    set slow_name {emu|pll|pll_inst|altera_pll_i|cyclonev_pll|counter[1].output_counter|divclk}
    set fast_name {emu|pll|pll_inst|altera_pll_i|cyclonev_pll|counter[0].output_counter|divclk}
    set slow_clocks [get_clocks $slow_name]
    set fast_clocks [get_clocks $fast_name]
    set slow_count 0
    set fast_count 0
    foreach_in_collection clock $slow_clocks {
        incr slow_count
        set slow $clock
        if {[get_clock_info -name $clock] ne $slow_name} {
            error "Classic SDRAM: unexpected clk_sys object"
        }
    }
    foreach_in_collection clock $fast_clocks {
        incr fast_count
        set fast $clock
        if {[get_clock_info -name $clock] ne $fast_name} {
            error "Classic SDRAM: unexpected clk_114 object"
        }
    }
    if {$slow_count != 1 || $fast_count != 1} {
        error "Classic SDRAM: expected exactly one core PLL clock per output"
    }
    if {[get_clock_info -master_clock $slow] ne [get_clock_info -master_clock $fast] ||
        [get_clock_info -multiply_by $slow] != 1 ||
        [get_clock_info -multiply_by $fast] != 1 ||
        [get_clock_info -divide_by $slow] != 16 ||
        [get_clock_info -divide_by $fast] != 4 ||
        [lindex [get_clock_info -waveform $slow] 0] != 0 ||
        [lindex [get_clock_info -waveform $fast] 0] != 0} {
        error "Classic SDRAM: the aligned 4:1 PLL relationship changed"
    }

    # BA registers are constants and disappear in the current FX/Nuked fits.
    # Suppress only the unmatched-pattern message: the explicit checks below
    # still reject missing address bits, unexpected hierarchy and duplicates.
    set outputs [get_registers -nowarn {*|sd_addr[*] *|sd_ba[*]}]
    set address_bits {}
    set bank_bits {}
    foreach_in_collection reg $outputs {
        set parts {}
        foreach part [split [get_register_info -name $reg] |] {
            if {[regexp {^[^:]+:([^:]+)$} $part -> instance]} { set part $instance }
            lappend parts $part
        }
        set name [join $parts |]
        if {![regexp {^emu\|ram1\|sd_(addr|ba)\[([0-9]+)\]$} $name -> bus bit]} {
            error "Classic SDRAM: unexpected output register $name"
        }
        if {$bus eq "addr"} {
            if {$bit > 12 || [lsearch -exact $address_bits $bit] >= 0} {
                error "Classic SDRAM: invalid or duplicate address bit $name"
            }
            lappend address_bits $bit
        } else {
            if {$bit > 1 || [lsearch -exact $bank_bits $bit] >= 0} {
                error "Classic SDRAM: invalid or duplicate bank bit $name"
            }
            lappend bank_bits $bit
        }
    }
    if {[lsort -integer $address_bits] ne {0 1 2 3 4 5 6 7 8 9 10 11 12}} {
        error "Classic SDRAM: expected all 13 SDRAM address output registers"
    }
    puts "CLASSIC_SDRAM_MULTICYCLE: 13 address bits, [llength $bank_bits] bank bits; setup end 2, hold end 1"
    set_multicycle_path -setup -end -from $slow_clocks -to $outputs 2
    set_multicycle_path -hold -end -from $slow_clocks -to $outputs 1
}
classic_sdram_output_multicycle
rename classic_sdram_output_multicycle {}
# The fitted audit requires the corresponding path-object readback. Without
# this marker it accepts only the exact, known pre-exception SDC SHA256.
set ::classic_sdram_timing_contract {version 1 setup_end 2 hold_end 1}

# First sampling stages only. Second stages remain fully timed.
set_false_path -to {*frontend*controllers*p1_meta[*]}
set_false_path -to {*frontend*controllers*p2_meta[*]}
set_false_path -to {*frontend*controllers*flags_meta[*]}
set_false_path -to {*frontend*controllers*osd_meta}
set_false_path -to {*frontend*controllers*mode_meta[*]}
set_false_path -to {*frontend*controllers*reset_meta}
set_false_path -to {*frontend*controllers*user50_meta[*]}
set_false_path -to {*frontend*controllers*vblank_meta}
set_false_path -to {*frontend*controllers*mode_flags_meta[*]}
set_false_path -to {*frontend*controllers*native_meta[*]}
