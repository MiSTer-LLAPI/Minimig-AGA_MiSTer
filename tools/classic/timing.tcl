# SPDX-License-Identifier: GPL-3.0-or-later
# Quartus Prime 17.0.2 Lite TimeQuest flow. Run only on a fitted project:
#   quartus_sta -t tools/classic/timing.tcl AmigaClassic output_files/classic-audit
# Machine-readable values come from the timing engine, not a grep of Fmax.
package require ::quartus::project
package require ::quartus::sta

# Retain the actual generated clocks and uncertainty assignments for review
# of a future runtime-PLL scenario. Export only; do not alter constraints.
proc save_clock_evidence {report_dir prefix} {
    write_sdc -expand [file join $report_dir "$prefix-expanded.sdc"]
    foreach {origin label} {. root output_files output} {
        foreach source [glob -nocomplain -directory $origin PLLJ_PLLSPE_INFO*.txt] {
            file copy -force $source [file join $report_dir "$prefix-$label-[file tail $source]"]
        }
    }
}

# Read-only SDRAM output audit, called after timing has been updated. The SDC
# lookup alone cannot prove which propagated clock reaches each register.
# get_path_info -to_clock supplies that evidence; the independent clock checks
# must also reject any additional clock on these non-video endpoints.
proc classic_sdram_node_identity {node} {
    set type [get_node_info -type $node]
    set name [get_node_info -name $node]
    set cell ""
    set cell_name ""
    set cell_type ""
    if {$type ne "port"} {
        if {$type eq "pin"} { set cell [get_pin_info -parent_cell $node] } \
        else { set cell [get_node_info -cell $node] }
        set cell_name [get_cell_info -name $cell]
        set cell_type [get_cell_info -wysiwyg_type $cell]
    }
    set signature [list $type $name $cell_name $cell_type]
    set fields [list $node $type $name $cell $cell_name $cell_type]
    foreach kind {clock synch asynch fanout} {
        set edges [lsort [get_node_info -${kind}_edges $node]]
        lappend signature $edges
        lappend fields [join $edges {;}]
    }
    foreach field $fields {
        if {[regexp {[\t\r\n]} $field]} { error "Invalid SDRAM identity TSV field" }
    }
    return [dict create key [list $type $name] signature $signature fields $fields]
}

# Path clocks and get_clocks collections use different ID spellings in real
# 17.0.2 (clock_N and clk_N). Join only through the properties returned by the
# API, including the actual target nodes. Selected clock names must still be
# unique; no ID prefix is rewritten and no constraint is applied here.
proc classic_sdram_clock_identity {clock context clocks_file targets_file} {
    set properties {}
    foreach property {name period waveform master_clock multiply_by divide_by} {
        lappend properties [get_clock_info -$property $clock]
    }
    set targets {}
    foreach_in_collection target [get_clock_info -targets $clock] {
        lappend targets $target
    }
    set fields [concat $context [list $clock] $properties [list [llength $targets]]]
    foreach field $fields {
        if {[regexp {[\t\r\n]} $field]} { error "Invalid SDRAM clock TSV field" }
    }
    # Keep the clock properties even if target identity or a later comparison
    # fails. Each target is likewise exported before checking its uniqueness.
    puts $clocks_file [join $fields "\t"]
    set target_identities {}
    foreach target $targets {
        set identity [classic_sdram_node_identity $target]
        puts $targets_file [join [concat $context [list $clock] \
            [dict get $identity fields]] "\t"]
        set key [dict get $identity key]
        if {[dict exists $target_identities $key]} {
            error "Ambiguous SDRAM clock target identity: $key"
        }
        dict set target_identities $key [dict get $identity signature]
    }
    if {[dict size $target_identities] == 0} {
        error "SDRAM clock has no physical target: $clock"
    }
    set signatures {}
    foreach key [lsort [dict keys $target_identities]] {
        lappend signatures [dict get $target_identities $key]
    }
    return [dict create name [lindex $properties 0] \
        signature [concat $properties [list $signatures]]]
}

proc classic_sdram_output_evidence {report_dir} {
    set completion [file join $report_dir sdram-output-complete.tsv]
    file delete -force $completion
    set legacy_sha 085808550eb33cb19aa15600443a478659399f49f795340b549cffb9b3143190
    set digest [lindex [exec sha256sum -- AmigaClassic.sdc] 0]
    if {![regexp {^[0-9a-f]{64}$} $digest]} { error "Invalid SDRAM SDC SHA256" }
    if {[info exists ::classic_sdram_timing_contract]} {
        if {$::classic_sdram_timing_contract ne {version 1 setup_end 2 hold_end 1}} {
            error "Unknown SDRAM timing contract"
        }
        set mode row_output_multicycle_v1
        set expected_setup 2
        set expected_hold 1
    } elseif {$digest eq $legacy_sha} {
        set mode legacy_single_cycle
        set expected_setup 1
        set expected_hold 0
    } else {
        error "SDRAM timing contract missing from an unknown SDC"
    }

    set slow_name {emu|pll|pll_inst|altera_pll_i|cyclonev_pll|counter[1].output_counter|divclk}
    set fast_name {emu|pll|pll_inst|altera_pll_i|cyclonev_pll|counter[0].output_counter|divclk}
    set slow_clocks [get_clocks $slow_name]
    set fast_clocks [get_clocks $fast_name]
    set outputs [get_registers -nowarn {*|sd_addr[*] *|sd_ba[*]}]
    set endpoints {}
    set identities {}
    set identity_index {}
    set address_bits {}
    set bank_bits {}
    foreach_in_collection node $outputs {
        set parts {}
        foreach part [split [get_register_info -name $node] |] {
            if {[regexp {^[^:]+:([^:]+)$} $part -> instance]} { set part $instance }
            lappend parts $part
        }
        set name [join $parts |]
        if {![regexp {^emu\|ram1\|sd_(addr|ba)\[([0-9]+)\]$} $name -> bus bit] ||
            [dict exists $endpoints $node]} {
            error "Unexpected or duplicate SDRAM endpoint $name"
        }
        if {$bus eq "addr"} {
            if {$bit > 12 || [lsearch -exact $address_bits $bit] >= 0} {
                error "Invalid SDRAM address bit $name"
            }
            lappend address_bits $bit
        } else {
            if {$bit > 1 || [lsearch -exact $bank_bits $bit] >= 0} {
                error "Invalid SDRAM bank bit $name"
            }
            lappend bank_bits $bit
        }
        dict set endpoints $node $name
        set identity [classic_sdram_node_identity $node]
        set key [dict get $identity key]
        if {[lindex $key 0] ne "reg" || [dict exists $identity_index $key]} {
            error "Non-register or ambiguous SDRAM endpoint identity: $key"
        }
        dict set identities $node $identity
        dict set identity_index $key $node
    }
    if {[lsort -integer $address_bits] ne {0 1 2 3 4 5 6 7 8 9 10 11 12}} {
        error "SDRAM audit lacks the thirteen address output bits"
    }
    set limit [dict size $endpoints]
    set identity_header "node_id\tnode_type\tnode_name\tcell_id\tcell_name\twysiwyg_type\tclock_edges\tsynch_edges\tasynch_edges\tfanout_edges"
    set endpoints_file [open [file join $report_dir sdram-output-endpoints.tsv] w]
    puts $endpoints_file $identity_header
    dict for {node identity} $identities {
        puts $endpoints_file [join [dict get $identity fields] "\t"]
    }
    close $endpoints_file
    set aliases_file [open [file join $report_dir sdram-output-path-identities.tsv] w]
    puts $aliases_file "query\tcheck\tselected_register_id\t$identity_header"
    set paths_file [open [file join $report_dir sdram-output-paths.tsv] w]
    puts $paths_file "query\tcheck\tendpoint_id\tendpoint_name\tselected_register_id\tsource_clock_id\tsource_clock_name\tdestination_clock_id\tdestination_clock_name\tsource_inverted\tdestination_inverted\tsetup_start\tsetup_end\thold_start\thold_end\tclock_relationship\tlaunch_time\tlatch_time\tslack_ns"
    set missing_file [open [file join $report_dir sdram-output-absent.tsv] w]
    puts $missing_file "query\tcheck\tendpoint_id\tendpoint_name\treason"
    set clocks_file [open [file join $report_dir sdram-output-clocks.tsv] w]
    puts $clocks_file "query\tcheck\tendpoint_id\trole\tselected_clock_id\tclock_id\tclock_name\tperiod_ns\twaveform\tmaster_clock\tmultiply_by\tdivide_by\ttarget_count"
    set targets_file [open [file join $report_dir sdram-output-clock-targets.tsv] w]
    puts $targets_file "query\tcheck\tendpoint_id\trole\tselected_clock_id\tclock_id\t$identity_header"
    set observations {}
    set failed [catch {
        set clock_ids {}
        set clock_identities {}
        foreach role {slow fast} {
            set count 0
            foreach_in_collection clock [set ${role}_clocks] {
                set identity [classic_sdram_clock_identity $clock \
                    [list selected {} {} $role $clock] $clocks_file $targets_file]
                if {[dict get $identity name] ne [set ${role}_name]} {
                    error "Unexpected SDRAM $role clock object"
                }
                dict set clock_ids $role $clock
                dict set clock_identities $role $identity
                incr count
            }
            if {$count != 1} { error "SDRAM audit needs one $role clock" }
        }
        foreach query {all slow} {
            foreach check {setup hold} {
                if {$query eq "all"} {
                    set paths [get_timing_paths -$check -to $outputs -npaths $limit -nworst 1]
                } else {
                    set paths [get_timing_paths -$check -from_clock $slow_clocks -to $outputs -npaths $limit -nworst 1]
                }
                set seen {}
                foreach_in_collection path $paths {
                    set node [get_path_info -to $path]
                    # get_path_info returns node_N in real 17.0.2 while
                    # get_registers returns reg_N. Compare API identities,
                    # never infer identity by editing the ID's prefix.
                    set identity [classic_sdram_node_identity $node]
                    set key [dict get $identity key]
                    set selected ""
                    if {[dict exists $identity_index $key]} {
                        set selected [dict get $identity_index $key]
                    }
                    puts $aliases_file [join [concat [list $query $check $selected] \
                        [dict get $identity fields]] "\t"]
                    set from [get_path_info -from_clock $path]
                    set to [get_path_info -to_clock $path]
                    set from_name ""
                    set to_name ""
                    if {$from ne ""} { set from_name [get_clock_info -name $from] }
                    if {$to ne ""} { set to_name [get_clock_info -name $to] }
                    set from_inverted [get_path_info -from_clock_is_inverted $path]
                    set to_inverted [get_path_info -to_clock_is_inverted $path]
                    set ss [get_path_info -setup_start_multicycle $path]
                    set se [get_path_info -setup_end_multicycle $path]
                    set hs [get_path_info -hold_start_multicycle $path]
                    set he [get_path_info -hold_end_multicycle $path]
                    set fields [list $query $check $node [lindex $key 1] $selected \
                        $from $from_name $to $to_name $from_inverted $to_inverted $ss $se $hs $he \
                        [get_path_info -clock_relationship $path] [get_path_info -launch_time $path] \
                        [get_path_info -latch_time $path] [get_path_info -slack $path]]
                    foreach field $fields {
                        if {[regexp {[\t\r\n]} $field]} { error "Invalid SDRAM TSV field" }
                    }
                    puts $paths_file [join $fields "\t"]
                    set from_identity {}
                    set to_identity {}
                    if {$from ne ""} {
                        set selected_from {}
                        if {$query eq "slow"} { set selected_from [dict get $clock_ids slow] }
                        set from_identity [classic_sdram_clock_identity $from \
                            [list $query $check $node source $selected_from] \
                            $clocks_file $targets_file]
                    }
                    if {$to ne ""} {
                        set to_identity [classic_sdram_clock_identity $to \
                            [list $query $check $node destination [dict get $clock_ids fast]] \
                            $clocks_file $targets_file]
                    }
                    # Record the observed fields before rejecting a future
                    # object/API mismatch, so the failure remains diagnosable.
                    if {$selected eq "" || [dict exists $seen $selected] ||
                        [dict get $identity signature] ne [dict get $identities $selected signature]} {
                        error "Unexpected, repeated or inconsistent SDRAM path identity $node: $key"
                    }
                    dict set seen $selected 1
                    if {$to_identity eq {} || $to_inverted != 0 ||
                        [dict get $to_identity signature] ne [dict get $clock_identities fast signature]} {
                        error "SDRAM output is not driven by the positive fast clock"
                    }
                    if {$query eq "slow" && ($from_identity eq {} ||
                        [dict get $from_identity signature] ne [dict get $clock_identities slow signature] ||
                        $from_inverted != 0 || $ss != 1 || $hs != 0 ||
                        $se != $expected_setup || $he != $expected_hold)} {
                        error "SDRAM slow-path multicycle readback disagrees with $mode"
                    }
                }
                dict for {node name} $endpoints {
                    if {![dict exists $seen $node]} {
                        puts $missing_file [join [list $query $check $node $name no_timed_path_in_query] "\t"]
                    }
                }
                dict set observations $query $check [lsort [dict keys $seen]]
                if {$query eq "all" && [dict size $seen] != $limit} {
                    error "Not every SDRAM output has a timed $check path"
                }
                if {$query eq "slow" && [dict size $seen] == 0} {
                    error "No real clk_sys-to-SDRAM $check paths were read back"
                }
            }
        }
        if {[dict get $observations slow setup] ne [dict get $observations slow hold]} {
            error "SDRAM slow-path setup and hold endpoint coverage differs"
        }
    } message]
    close $paths_file
    close $aliases_file
    close $missing_file
    close $clocks_file
    close $targets_file
    if {$failed} { error $message }
    set channel [open $completion w]
    puts $channel "schema\t1"
    puts $channel "status\tcomplete"
    puts $channel "mode\t$mode"
    puts $channel "sdc_sha256\t$digest"
    puts $channel "endpoints\t$limit"
    puts $channel "slow_endpoints\t[llength [dict get $observations slow setup]]"
    puts $channel "expected_setup_end\t$expected_setup"
    puts $channel "expected_hold_end\t$expected_hold"
    puts $channel "scope\tstatic_pal_internal_output_register_paths"
    close $channel
}

if {[llength $quartus(args)] != 2} {
    error "Usage: timing.tcl project report-directory"
}
set project [lindex $quartus(args) 0]
set report_dir [file normalize [lindex $quartus(args) 1]]
file mkdir $report_dir
file delete -force [file join $report_dir complete.tsv]
project_open $project -revision $project
create_timing_netlist
unset -nocomplain ::classic_sdram_timing_contract
read_sdc
update_timing_netlist
save_clock_evidence $report_dir initial

set clocks_file [open [file join $report_dir clocks.tsv] w]
puts $clocks_file "name\tperiod_ns\tpositive_registers\tnegative_registers\tmaster"
foreach_in_collection clk [get_clocks *] {
    puts $clocks_file [join [list [get_clock_info -name $clk] \
        [get_clock_info -period $clk] [get_clock_info -nreg_pos $clk] \
        [get_clock_info -nreg_neg $clk] [get_clock_info -master_clock $clk]] "\t"]
}
close $clocks_file
report_clocks -file [file join $report_dir clocks.rpt]

# Every required count must appear and be zero in the acceptance parser.
# No default check list is assumed (17.0 has no default check_timing checks).
check_timing -include {no_clock multiple_clock generated_clock loops pll_cross_check uncertainty} \
    -file [file join $report_dir clock-checks.rpt]
# Preserve IO coverage diagnostics without representing upstream MiSTer IO
# exceptions/absent external delays as a complete external timing proof.
check_timing -include {no_input_delay no_output_delay partial_input_delay partial_output_delay} \
    -file [file join $report_dir io-checks.rpt]
report_ucp -file [file join $report_dir unconstrained-paths.rpt]

set corner_file [open [file join $report_dir corners.tsv] w]
puts $corner_file "id\tname\tmodel\ttemperature_c\tvoltage"
set slack_file [open [file join $report_dir slack.tsv] w]
puts $slack_file "corner\tcheck\tpaths\tworst_slack_ns"
set corner_id 0
foreach_in_collection op [get_available_operating_conditions] {
    set id "corner$corner_id"
    puts $corner_file [join [list $id [get_operating_conditions_info -display_name $op] \
        [get_operating_conditions_info -model $op] [get_operating_conditions_info -temperature $op] \
        [get_operating_conditions_info -voltage $op]] "\t"]
    set_operating_conditions $op
    update_timing_netlist
    save_clock_evidence $report_dir $id
    foreach check {setup hold recovery removal} {
        set count 0
        set worst ""
        foreach_in_collection path [get_timing_paths -$check -npaths 1] {
            incr count
            set worst [get_path_info -slack $path]
        }
        puts $slack_file [join [list $id $check $count $worst] "\t"]
        report_timing -$check -npaths 10 -detail full_path \
            -file [file join $report_dir "$id-$check.rpt"]
    }
    set pulse [get_min_pulse_width -nworst 1]
    set pulse_slack ""
    if {[llength $pulse] > 0} {
        set pulse_slack [lindex [lindex $pulse 0] 0]
    }
    puts $slack_file [join [list $id minimum_pulse_width [llength $pulse] $pulse_slack] "\t"]
    report_min_pulse_width -nworst 10 -file [file join $report_dir "$id-minimum_pulse_width.rpt"]
    incr corner_id
}
close $slack_file
close $corner_file

# Preserve all corner reports even if a targeted evidence query fails.
set evidence_errors {}
if {[catch {classic_sdram_output_evidence $report_dir} message]} {
    lappend evidence_errors "SDRAM output evidence: $message"
    puts "CLASSIC_EVIDENCE_ERROR SDRAM output evidence: $message"
}

# Collect physical-cell and clock-route evidence after saving all corner
# results. Unknown objects or API differences fail closed, while preserving
# the slack reports and independent evidence needed to diagnose each failure.
if {[catch {
    source tools/classic/platform_clock_inventory.tcl
    classic_platform_clock_inventory $report_dir
} message]} {
    lappend evidence_errors "Platform clock evidence: $message"
    puts "CLASSIC_EVIDENCE_ERROR Platform clock evidence: $message"
}
if {[llength $evidence_errors]} {
    error [join $evidence_errors "\n"]
}

# An absent/truncated completion record always rejects packaging, including a
# tool error after some otherwise-positive corner reports were written.
set complete [open [file join $report_dir complete.tsv] w]
puts $complete "schema\t1"
puts $complete "project\t$project"
puts $complete "cpu\t$::env(AMIGA_CLASSIC_CPU)"
puts $complete "corners\t$corner_id"
puts $complete "constraint_mode\tstatic_pal_pll"
close $complete
delete_timing_netlist
project_close
