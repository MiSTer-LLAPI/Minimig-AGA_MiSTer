# SPDX-License-Identifier: GPL-3.0-or-later
# Quartus Prime Standard 17.0 TimeQuest API. Run only on a fitted project:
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

if {[llength $quartus(args)] != 2} {
    error "Usage: timing.tcl project report-directory"
}
set project [lindex $quartus(args) 0]
set report_dir [file normalize [lindex $quartus(args) 1]]
file mkdir $report_dir
file delete -force [file join $report_dir complete.tsv]
project_open $project -revision $project
create_timing_netlist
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

# Collect physical-cell and clock-route evidence after saving all corner
# results. Unknown objects or API differences fail closed, while preserving
# the slack reports needed to diagnose an independent timing failure.
source tools/classic/platform_clock_inventory.tcl
classic_platform_clock_inventory $report_dir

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
