# SPDX-License-Identifier: GPL-3.0-or-later
# Read-only fitted-netlist evidence for the MiSTer platform clock diagnostics.
# Source from quartus_sta 17.0, after update_timing_netlist AND after writing
# clock-checks.rpt, then call classic_platform_clock_inventory $report_dir.
# This does not create clocks, apply exceptions, or change the timing netlist.
# A successful inventory is evidence for review, not external-I/O timing signoff.
# A missing/ambiguous node, unexpected atom, or unproved clock route throws an
# error. Partial TSVs are retained; platform-clock-complete.tsv is absent.
#
# Quartus Prime 17.0 primary API documentation (all under the same prefix):
# https://resources.altera.com/quartushelp/17.0/tafs/tafs/
#   tcl_pkg_sta_ver_1.0_cmd_get_node_info.htm       (-cell, -clock_edges)
#   tcl_pkg_sta_ver_1.0_cmd_get_cell_info.htm       (-wysiwyg_type, -buried_regs)
#   tcl_pkg_sta_ver_1.0_cmd_get_pin_info.htm        (-suffix, -is_clock_pin)
#   tcl_pkg_sta_ver_1.0_cmd_get_edge_info.htm       (-src, -dst)
#   tcl_pkg_sta_ver_1.0_cmd_get_clock_info.htm      (-targets)
#   tcl_pkg_sta_ver_1.0_cmd_use_timequest_style_escaping.htm (default escaping)
#   tcl_pkg_sta_ver_1.0_cmd_report_clock_transfers.htm
#   tcl_pkg_sta_ver_1.0_cmd_report_sdc.htm
#   tcl_pkg_sta_ver_1.0_cmd_write_sdc.htm
#   tcl_pkg_sdc_ext_ver_1.0_cmd_get_fanins.htm      (-clock, -stop_at_clocks, -through)
#   tcl_pkg_sdc_ext_ver_1.0_cmd_get_fanouts.htm
#   tcl_pkg_sdc_ext_ver_1.0_cmd_get_registers.htm
#   tcl_pkg_sdc_ver_1.5_cmd_get_cells.htm           (-hierarchical)
#   tcl_pkg_sdc_ver_1.5_cmd_get_pins.htm            (-compatibility_mode)
# No get_clocks -of_objects or get_register_info -clock is available in 17.0.

namespace eval ::classic_platform_clocks {
    variable streams {}
    variable cell_cache {}
    variable target_clocks {}
    variable failures {}
}

proc ::classic_platform_clocks::row {stream fields} {
    variable streams
    foreach field $fields {
        if {[regexp {[\t\r\n]} $field]} { error "Non-TSV field in platform inventory" }
    }
    puts [dict get $streams $stream] [join $fields "\t"]
}

proc ::classic_platform_clocks::open_report {directory name header} {
    variable streams
    set channel [open [file join $directory "platform-clock-$name.tsv"] w]
    dict set streams $name $channel
    row $name $header
}

proc ::classic_platform_clocks::close_reports {} {
    variable streams
    dict for {name channel} $streams { close $channel }
    set streams {}
}

# check_timing prints entity:instance hierarchy; the query APIs can print only
# instance hierarchy. Strip that presentation prefix, never suffix-match names.
# An index collision remains an error; this must identify exactly one object.
proc ::classic_platform_clocks::canonical {name} {
    set result {}
    foreach component [split $name |] {
        if {[regexp {^[^:]+:([^:]+)$} $component -> instance]} {
            set component $instance
        }
        lappend result $component
    }
    return [join $result |]
}

proc ::classic_platform_clocks::literal_pattern {name} {
    # Character classes avoid backslash rewriting by the default TimeQuest
    # escaping mode. Refuse an escaped HDL identifier rather than changing
    # that global mode or guessing its interpretation.
    if {[string first "\\" $name] >= 0} { error "Escaped identifier needs explicit review: $name" }
    return [string map [list {*} {[*]} {?} {[?]} {[} {[[]}] $name]
}

proc ::classic_platform_clocks::unproved {name reason} {
    variable failures
    lappend failures [list $name $reason]
    row unresolved [list $name $reason]
}

# Export the constraints currently loaded in the timing engine. Expansion is
# documented for derive_* macros; it does NOT guarantee that every get_clocks
# pattern is replaced with explicit names. Transfers prove applied cuts, but
# cannot distinguish clock groups from clock-to-clock set_false_path commands.
# Review the loaded set_clock_groups together with the measured clock targets.
# Do not use report_exceptions -report_clock_groups: the 17.0 documentation
# restricts that feature to TimeQuest Pro (this project uses Standard).
proc ::classic_platform_clocks::export_loaded_constraints {directory} {
    set commands [list \
        [list write_sdc -expand [file join $directory platform-clock-loaded-expanded.sdc]] \
        [list report_sdc -file [file join $directory platform-clock-loaded-sdc.rpt]]]
    foreach analysis {setup hold recovery removal} {
        lappend commands [list report_clock_transfers -$analysis \
            -file [file join $directory "platform-clock-transfers-$analysis.rpt"]]
    }
    foreach command $commands {
        # Preserve the remaining evidence even if one diagnostic is unsupported.
        # unproved prevents the completion marker, so this is not a waiver.
        if {[catch {uplevel #0 $command} message]} {
            unproved [lindex $command 0] "Loaded-constraint export failed: $message"
        }
    }
}

proc ::classic_platform_clocks::parse_checks {path} {
    set channel [open $path r]
    set contents [read $channel]
    close $channel
    set summary {}
    set issues [dict create no_clock {} multiple_clock {}]
    set seen {}
    foreach line [split $contents "\n"] {
        if {[regexp {^;\s*(no_clock|multiple_clock|generated_clock|loops|pll_cross_check|uncertainty)\s*;\s*([0-9]+)\s*;$} $line -> check count]} {
            if {[dict exists $summary $check]} { error "Duplicate check_timing summary: $check" }
            dict set summary $check $count
        } elseif {[regexp {^;\s*(.*?)\s*;\s*(No clock feeds this register's clock port\.|More than one clock feeds this register's clock port\.)\s*;$} $line -> name reason]} {
            set name [string trim $name]
            set check [expr {[string match "No clock*" $reason] ? "no_clock" : "multiple_clock"}]
            if {[dict exists $seen $name]} { error "Duplicate clock issue: $name" }
            dict set seen $name 1
            dict lappend issues $check $name
        }
    }
    foreach check {no_clock multiple_clock generated_clock loops pll_cross_check uncertainty} {
        if {![dict exists $summary $check]} { error "Missing check_timing summary: $check" }
        row totals [list $check [dict get $summary $check]]
    }
    foreach check {no_clock multiple_clock} {
        if {[llength [dict get $issues $check]] != [dict get $summary $check]} {
            error "Truncated/unrecognised $check details in $path"
        }
    }
    return $issues
}

proc ::classic_platform_clocks::cell_data {cell} {
    variable cell_cache
    if {![dict exists $cell_cache $cell]} {
        set buried {}
        foreach_in_collection reg [get_cell_info -buried_regs $cell] {
            dict set buried $reg 1
        }
        set data [dict create name [get_cell_info -name $cell] \
            type [get_cell_info -wysiwyg_type $cell] \
            location [get_cell_info -location $cell] buried $buried]
        dict set cell_cache $cell $data
        row cells [list [dict get $data name] [dict get $data type] \
            [dict get $data location] [dict size $buried]]
    }
    return [dict get $cell_cache $cell]
}

proc ::classic_platform_clocks::pins {cell} {
    set data [cell_data $cell]
    foreach_in_collection pin [get_cell_info -pins $cell] {
        row pins [list [dict get $data name] [get_pin_info -name $pin] \
            [get_pin_info -suffix $pin] [get_pin_info -is_in_pin $pin] \
            [get_pin_info -is_out_pin $pin] [get_pin_info -is_clock_pin $pin]]
    }
}

# Record the actual clock edge source, even for an unclassified HPS outlier.
proc ::classic_platform_clocks::clock_edges {node node_name} {
    set edges [get_node_info -clock_edges $node]
    foreach edge $edges {
        set src [get_edge_info -src $edge]
        set dst [get_edge_info -dst $edge]
        if {$dst ne $node} { error "Clock edge does not terminate at $node_name" }
        row edges [list $node_name $edge [get_node_info -name $src] \
            [get_node_info -type $src] [get_node_info -name $dst]]
    }
    return [llength $edges]
}

# Query a singleton by its full name, then verify the result by object ID.
# A pattern/escaping mismatch cannot silently widen the traversal.
proc ::classic_platform_clocks::singleton {kind node name} {
    set pattern [list [literal_pattern $name]]
    if {$kind eq "reg"} {
        set collection [get_registers -no_duplicates -nowarn $pattern]
    } elseif {$kind eq "pin"} {
        set collection [get_pins -compatibility_mode -no_duplicates -nowarn $pattern]
    } else { error "Unsupported singleton kind: $kind" }
    set ids {}
    foreach_in_collection member $collection { lappend ids $member }
    if {[llength $ids] != 1 || [lindex $ids 0] ne $node} {
        error "Full-name $kind query did not identify exactly $name (ID $node): $ids"
    }
    return $collection
}

# Root clocks are identified by their actual target node IDs, not name guesses.
# Non-clock fanins are written with an empty clock_name and make proof fail.
proc ::classic_platform_clocks::clock_roots {owner route collection {through ""}} {
    variable target_clocks
    if {$through eq ""} {
        set roots [get_fanins -clock -stop_at_clocks $collection]
    } else {
        set roots [get_fanins -clock -stop_at_clocks \
            -through [list [literal_pattern $through]] $collection]
    }
    set names {}
    set root_ids {}
    set unmapped 0
    foreach_in_collection root $roots {
        lappend root_ids $root
        set root_name [get_node_info -name $root]
        set root_type [get_node_info -type $root]
        if {[dict exists $target_clocks $root]} {
            foreach clock [dict get $target_clocks $root] {
                lappend names $clock
                row roots [list $owner $route $root_name $root_type $clock]
            }
        } else {
            incr unmapped
            row roots [list $owner $route $root_name $root_type ""]
        }
    }
    return [dict create names [lsort -unique $names] ids [lsort -unique $root_ids] \
        unmapped $unmapped]
}

proc ::classic_platform_clocks::video_mux_for {name} {
    if {[regexp {^(d|hdmi_dv_data|hdmi_out_d)\[([0-9]+)\]$} $name -> base bit] && $bit < 24} {
        return hdmi_clk_sw
    }
    if {[lsearch -exact {hs vs de hdmi_dv_hs hdmi_dv_vs hdmi_dv_de hdmi_out_hs hdmi_out_vs hdmi_out_de hdmi_out_vs~_Duplicate_1} $name] >= 0} {
        return hdmi_clk_sw
    }
    if {[regexp {^(hdmiclk_ddr|vgaclk_ddr)\|auto_generated\|ddio_outa\[0\]~DFF(HI0|LO)$} $name -> base edge]} {
        return [expr {$base eq "hdmiclk_ddr" ? "hdmi_clk_sw" : "vga_clk_sw"}]
    }
    return ""
}

proc ::classic_platform_clocks::collect {directory} {
    variable target_clocks
    variable failures
    open_report $directory totals {check raw_count}
    open_report $directory cells {cell_name wysiwyg_type location buried_registers}
    open_report $directory pins {cell_name pin_name suffix is_input is_output is_clock_pin}
    open_report $directory targets {clock_name target_name target_type}
    open_report $directory nodes {check report_name node_name node_type cell_name wysiwyg_type location is_buried clock_edges role known_hps_extra}
    open_report $directory edges {node_name edge_id source_name source_type destination_name}
    open_report $directory roots {node_name route root_name root_type clock_name}
    open_report $directory muxes {mux_name wysiwyg_type output_pin fanout_registers}
    open_report $directory routes {node_name mux_name fanout_member direct_clock_count via_clock_count unmapped_roots root_sets_equal}
    open_report $directory unresolved {node_name reason}
    export_loaded_constraints $directory
    set issues [parse_checks [file join $directory clock-checks.rpt]]

    set reg_index {}
    foreach_in_collection reg [get_registers *] {
        dict lappend reg_index [canonical [get_node_info -name $reg]] $reg
    }
    foreach_in_collection clock [get_clocks *] {
        set clock_name [get_clock_info -name $clock]
        foreach_in_collection target [get_clock_info -targets $clock] {
            dict lappend target_clocks $target $clock_name
            row targets [list $clock_name [get_node_info -name $target] [get_node_info -type $target]]
        }
    }
    set expected_clocks [lsort {
        emu|pll|pll_inst|altera_pll_i|cyclonev_pll|counter[0].output_counter|divclk
        pll_hdmi|pll_hdmi_inst|altera_pll_i|cyclonev_pll|counter[0].output_counter|divclk
    }]
    set hps_types [dict create \
        h2f_gp cyclonev_hps_interface_mpu_general_purpose \
        hdmi_i2c cyclonev_hps_interface_peripheral_i2c \
        spi cyclonev_hps_interface_peripheral_spi_master \
        uart cyclonev_hps_interface_peripheral_uart \
        sysmem|fpga_interfaces|clocks_resets cyclonev_hps_interface_clocks_resets \
        sysmem|fpga_interfaces|f2sdram cyclonev_hps_interface_fpga2sdram]
    set hps_extras [dict create spi {3456 3876 3881 4399} uart {3456 3876} \
        sysmem|fpga_interfaces|clocks_resets {3346 4365} \
        sysmem|fpga_interfaces|f2sdram {4494 4495 4505}]
    set pin_cells {}
    set mux_index {}
    foreach_in_collection cell [get_cells -hierarchical *] {
        set name [canonical [get_cell_info -name $cell]]
        if {$name eq "hdmi_clk_sw" || $name eq "vga_clk_sw"} {
            dict lappend mux_index $name $cell
        }
    }
    set mux_data {}
    foreach mux {hdmi_clk_sw vga_clk_sw} {
        if {![dict exists $mux_index $mux] || [llength [dict get $mux_index $mux]] != 1} {
            unproved $mux "Expected exactly one fitted clock mux cell"
            continue
        }
        set cell [lindex [dict get $mux_index $mux] 0]
        set data [cell_data $cell]
        pins $cell
        dict set pin_cells $cell 1
        set outputs {}
        foreach_in_collection pin [get_cell_info -out_pins $cell] {
            if {[get_pin_info -suffix $pin] eq "outclk"} { lappend outputs $pin }
        }
        if {[dict get $data type] ne "cyclonev_clkselect" || [llength $outputs] != 1} {
            unproved $mux "Expected cyclonev_clkselect with one outclk output; inspect cells/pins TSVs"
            continue
        }
        set out [lindex $outputs 0]
        set out_name [get_pin_info -name $out]
        set out_collection [singleton pin $out $out_name]
        set fanout_regs {}
        foreach_in_collection node [get_fanouts $out_collection] {
            if {[get_node_info -type $node] eq "reg"} { dict set fanout_regs $node 1 }
        }
        dict set mux_data $mux [dict create output $out_name fanout $fanout_regs]
        row muxes [list [dict get $data name] [dict get $data type] $out_name [dict size $fanout_regs]]
    }

    dict for {check names} $issues {
        foreach report_name $names {
            set name [canonical $report_name]
            if {![dict exists $reg_index $name] || [llength [dict get $reg_index $name]] != 1} {
                unproved $report_name "Raw diagnostic does not identify exactly one fitted register"
                continue
            }
            set node [lindex [dict get $reg_index $name] 0]
            set node_name [get_node_info -name $node]
            set node_type [get_node_info -type $node]
            set cell [get_node_info -cell $node]
            set data [cell_data $cell]
            set cell_name [canonical [dict get $data name]]
            set buried [dict exists [dict get $data buried] $node]
            set edge_count [clock_edges $node $node_name]
            set role "unproved"
            set extra 0
            if {$check eq "no_clock"} {
                if {![dict exists $pin_cells $cell]} {
                    pins $cell
                    dict set pin_cells $cell 1
                }
                set hps_name ""
                set suffix ""
                regexp {^(.*)~FF_([0-9]+)$} $name -> hps_name suffix
                if {[dict exists $hps_extras $hps_name] && \
                    [lsearch -exact [dict get $hps_extras $hps_name] $suffix] >= 0} { set extra 1 }
                if {$node_type eq "reg" && $buried && $edge_count == 0 && \
                    $hps_name eq $cell_name && [dict exists $hps_types $cell_name] && \
                    [dict get $data type] eq [dict get $hps_types $cell_name]} {
                    set role hps_buried_without_clock_edge
                } else {
                    unproved $node_name "No-clock issue lacks known HPS atom/buried-register/zero-clock-edge proof"
                }
            } else {
                set mux [video_mux_for $name]
                if {$mux eq "" || ![dict exists $mux_data $mux]} {
                    unproved $node_name "Multiple-clock issue is not a recognised endpoint of a proved mux cell"
                } else {
                    set reg_collection [singleton reg $node $node_name]
                    set direct [clock_roots $node_name direct $reg_collection]
                    set via [clock_roots $node_name $mux $reg_collection [dict get $mux_data $mux output]]
                    set member [dict exists [dict get $mux_data $mux fanout] $node]
                    set same [expr {[dict get $direct ids] eq [dict get $via ids]}]
                    set unmapped [expr {[dict get $direct unmapped] + [dict get $via unmapped]}]
                    row routes [list $node_name $mux $member [llength [dict get $direct names]] \
                        [llength [dict get $via names]] $unmapped $same]
                    if {$node_type eq "reg" && $member && $same && $unmapped == 0 && \
                        [dict get $direct names] eq $expected_clocks && [dict get $via names] eq $expected_clocks} {
                        set role video_mux_two_clock_roots
                    } else {
                        unproved $node_name "Clock roots/fanout/through-mux traversal do not prove the expected two-clock route"
                    }
                }
            }
            row nodes [list $check $report_name $node_name $node_type [dict get $data name] \
                [dict get $data type] [dict get $data location] $buried $edge_count $role $extra]
        }
    }
    if {[llength $failures]} { error "Platform clock evidence incomplete: [llength $failures] unresolved objects; inspect platform-clock-unresolved.tsv" }
}

proc classic_platform_clock_inventory {report_dir} {
    set directory [file normalize $report_dir]
    set marker [file join $directory platform-clock-complete.tsv]
    file delete -force $marker
    set ::classic_platform_clocks::streams {}
    set ::classic_platform_clocks::cell_cache {}
    set ::classic_platform_clocks::target_clocks {}
    set ::classic_platform_clocks::failures {}
    set failed [catch {::classic_platform_clocks::collect $directory} result options]
    ::classic_platform_clocks::close_reports
    if {$failed} { return -options $options $result }
    set channel [open $marker w]
    puts $channel "schema\t1"
    puts $channel "status\tcomplete"
    puts $channel "source\tupdated_fitted_timequest_netlist"
    puts $channel "scope\thps_buried_nodes_and_video_mux_clock_routes"
    puts $channel "clock_groups_source\tplatform-clock-loaded-expanded.sdc"
    puts $channel "clock_transfers\tsetup,hold,recovery,removal"
    puts $channel "unresolved\t0"
    close $channel
}
