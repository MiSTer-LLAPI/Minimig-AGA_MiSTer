# SPDX-License-Identifier: GPL-3.0-or-later
# Read-only fitted-netlist evidence for the MiSTer platform clock diagnostics.
# Source from quartus_sta 17.0, after update_timing_netlist AND after writing
# clock-checks.rpt, then call classic_platform_clock_inventory $report_dir.
# This does not create clocks, apply exceptions, or change the timing netlist.
# A successful inventory is evidence for review, not external-I/O timing signoff.
# HPS pin roots and internal-node arcs are topology exports only. They do not
# automatically justify any no_clock waiver or validate HPS internal timing.
# A missing/ambiguous node, unexpected atom, or unproved clock route throws an
# error. Partial TSVs are retained; platform-clock-complete.tsv is absent.
#
# Quartus Prime 17.0 primary API documentation (all under the same prefix):
# https://resources.altera.com/quartushelp/17.0/tafs/tafs/
#   tcl_pkg_sta_ver_1.0_cmd_get_node_info.htm       (-cell, all four edge lists)
#   tcl_pkg_sta_ver_1.0_cmd_get_cell_info.htm       (-wysiwyg_type, -buried_regs)
#   tcl_pkg_sta_ver_1.0_cmd_get_pin_info.htm        (-suffix, -is_clock_pin)
#   tcl_pkg_sta_ver_1.0_cmd_get_edge_info.htm       (-src, -dst)
#   tcl_pkg_sta_ver_1.0_cmd_get_clock_info.htm      (-targets)
#   tcl_pkg_sta_ver_1.0_cmd_use_timequest_style_escaping.htm (default escaping)
#   tcl_pkg_sta_ver_1.0_cmd_report_clock_transfers.htm
#   tcl_pkg_sta_ver_1.0_cmd_report_sdc.htm
#   tcl_pkg_sta_ver_1.0_cmd_write_sdc.htm
#   tcl_pkg_sdc_ext_ver_1.0_cmd_get_fanins.htm      (-clock, -through)
#   tcl_pkg_sdc_ext_ver_1.0_cmd_get_fanouts.htm
#   tcl_pkg_sdc_ext_ver_1.0_cmd_get_registers.htm
#   tcl_pkg_sdc_ver_1.5_cmd_get_cells.htm           (-hierarchical)
#   tcl_pkg_sdc_ver_1.5_cmd_get_pins.htm            (-compatibility_mode)
#   tcl_pkg_misc_ver_1.0_cmd_escape_brackets.htm    (natural bus names)
#   tcl_pkg_misc_ver_1.0_cmd_enable_natural_bus_naming.htm
# No get_clocks -of_objects or get_register_info -clock is available in 17.0.
# The web 17.0 help also describes -stop_at_clocks, but the installed 17.0.2
# Lite executable rejects it. Only its observed supported options are used.
# Unbounded fanins are NOT assumed to stop at generated-clock target nodes.
# Clock-route walks below use the documented node/edge IDs directly. They
# stop at measured clock targets and retain all other terminal nodes as
# unresolved evidence, including clock-mux control registers.

namespace eval ::classic_platform_clocks {
    variable streams {}
    variable cell_cache {}
    variable target_clocks {}
    variable target_keys {}
    variable identity_cache {}
    variable identity_ids {}
    variable failures {}
    variable endpoint_cache {}
    variable hps_edge_nodes {}
    variable hps_edge_total 0
    variable hps_edge_counted 0
    variable hps_isolated 0
    variable hps_extras_counted 0
    variable hps_common_connected 0
    variable hps_detail_limit 100000
}

proc ::classic_platform_clocks::row {stream fields} {
    variable streams
    foreach field $fields {
        if {[regexp {[\t\r\n]} $field]} { error "Non-TSV field in platform inventory" }
    }
    puts [dict get $streams $stream] [join $fields "\t"]
}

proc ::classic_platform_clocks::open_report {directory name header {prefix platform-clock}} {
    variable streams
    set channel [open [file join $directory "$prefix-$name.tsv"] w]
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

proc ::classic_platform_clocks::exact_pin_pattern {name} {
    # Natural bus naming is enabled by default in Quartus 17. A numeric
    # index is already literal there; changing [5] to Tcl's [[]5] is wrong.
    # Do not change global escaping settings after loading constraints.
    # Restrict this helper to the exact names observed in this fitted design,
    # and still verify that the query returns precisely the intended ID.
    if {$name eq "" || [regexp {[\\*?{}$;"\s]} $name]} {
        error "Unsupported metacharacter in exact pin name: $name"
    }
    regsub -all {\[[0-9]+\]} $name {} without_indices
    if {[regexp {[][]} $without_indices]} { error "Non-numeric bus index in exact pin name: $name" }
    return $name
}

proc ::classic_platform_clocks::unproved {name reason} {
    variable failures
    lappend failures [list $name $reason]
    row unresolved [list $name $reason]
}

proc ::classic_platform_clocks::export_fanin_help {directory} {
    set channel [open [file join $directory platform-clock-get-fanins-help.txt] w]
    puts $channel "Command: get_fanins -long_help"
    puts $channel "The command's returned text is recorded below. Any direct console output"
    puts $channel "is also preserved in timing.log between CLASSIC_GET_FANINS_HELP markers."
    puts "CLASSIC_GET_FANINS_HELP_BEGIN"
    set failed [catch {get_fanins -long_help} result]
    puts $channel "Return code: $failed"
    puts $channel $result
    if {$result ne ""} { puts $result }
    puts "CLASSIC_GET_FANINS_HELP_END"
    close $channel
    if {$failed} { unproved get_fanins "Could not export installed get_fanins help" }
}

proc ::classic_platform_clocks::export_node_help {directory} {
    set channel [open [file join $directory platform-clock-node-api-help.txt] w]
    foreach command {get_node_info get_edge_info get_registers get_pins get_fanouts get_clock_info escape_brackets enable_natural_bus_naming} {
        puts $channel "Command: $command -long_help"
        puts "CLASSIC_NODE_API_HELP_BEGIN $command"
        set failed [catch {uplevel #0 [list $command -long_help]} result]
        puts $channel "Return code: $failed"
        puts $channel $result
        if {$result ne ""} { puts $result }
        puts "CLASSIC_NODE_API_HELP_END $command"
        if {$failed} { unproved $command "Could not export installed node API help" }
    }
    close $channel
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

# Parse the flat write_sdc -expand representation as DATA, never Tcl code.
# This deliberately supports only the seven command families observed in the
# real 17.0.2 export. Other commands, nested expressions and changed escaping
# require review. In particular, do not source/eval/subst this exported file.
proc ::classic_platform_clocks::group_outside_literals {command} {
    set outside ""
    set depth 0
    set length [string length $command]
    for {set at 0} {$at < $length} {incr at} {
        set char [string index $command $at]
        if {$char eq "\\"} { error "Unsupported escaped SDC literal" }
        if {$char eq "\{"} {
            if {$depth == 0 && $at > 0 && ![string is space [string index $command [expr {$at-1}]]]} {
                error "Concatenated SDC literal is unsupported"
            }
            incr depth
        } elseif {$char eq "\}"} {
            incr depth -1
            if {$depth < 0} { error "Unbalanced SDC literal" }
            if {$depth == 0} {
                if {$at+1 < $length && ![string is space [string index $command [expr {$at+1}]]] &&
                    [string index $command [expr {$at+1}]] ne "\]"} {
                    error "Concatenated SDC literal is unsupported"
                }
                append outside " "
            }
        } elseif {$depth == 0} {
            append outside $char
        }
    }
    if {$depth} { error "Unbalanced SDC literal" }
    return $outside
}

proc ::classic_platform_clocks::group_commands {contents} {
    set allowed {create_clock create_generated_clock set_clock_groups \
        set_clock_uncertainty set_false_path set_multicycle_path set_time_format}
    set commands {}
    set pending ""
    set start 0
    set line_number 0
    set grouping_started 0
    foreach line [split $contents "\n"] {
        incr line_number
        set line [string trimright $line "\r"]
        if {$pending eq "" && ([string trim $line] eq "" ||
            [string index [string trimleft $line] 0] eq "#")} {
            if {[regexp {\\$} $line]} { error "Unsupported continued SDC comment" }
            continue
        }
        if {$pending eq ""} { set start $line_number }
        append pending $line
        if {[regexp {\\$} $line]} { append pending "\n"; continue }
        set original $pending
        set pending ""
        regsub -all {\\\r?\n[ \t]*} $original { } command
        set command [string trim $command]
        if {![info complete $command] || [regexp {[\r\n]} $command]} {
            error "Unsupported multiline/unbalanced SDC command at line $start"
        }
        if {![regexp {^([a-z_]+)(?:[ \t]|$)} $command -> operation] ||
            [lsearch -exact $allowed $operation] < 0} {
            error "Unsupported command in loaded SDC at line $start"
        }
        # Remove braced literal words, then permit only non-nested
        # collection-query substitutions. No remaining Tcl action can hide
        # in a non-group command which this collector otherwise skips.
        set outside [group_outside_literals $command]
        if {[regexp {[{}\\"$;]} $outside]} {
            error "Dynamic/escaped loaded SDC argument at line $start"
        }
        regsub -all {\[(get_clocks|get_keepers|get_ports|get_pins|get_registers|get_cells|get_nets)([ \t][^][]*)?\]} $outside {} outside
        if {[regexp {[\[\]]} $outside]} {
            error "Unsupported loaded SDC substitution at line $start"
        }
        if {$operation eq "create_clock" || $operation eq "create_generated_clock"} {
            if {$grouping_started} { error "Clock definition after exported clock groups" }
        }
        if {$operation ne "set_clock_groups"} { continue }
        set grouping_started 1
        set rest [string trim [string range $command [string length $operation] end]]
        set mode ""
        set groups {}
        while {$rest ne ""} {
            if {[regexp {^-(exclusive|logically_exclusive|physically_exclusive|asynchronous)([ \t]+|$)} $rest token relationship]} {
                if {$mode ne ""} { error "Repeated clock-group relationship" }
                set mode -$relationship
            } elseif {[regexp {^-group[ \t]+\[get_clocks[ \t]+(-nowarn[ \t]+)?\{([^{}\\]*)\}[ \t]*\]([ \t]+|$)} $rest token nowarn patterns]} {
                # lrange parses a Tcl LIST; it performs no substitutions.
                # The actual get_clocks call below receives the original
                # literal list, so matching remains the tool's responsibility.
                if {[regexp {[$;\\{}"]} $patterns]} { error "Unsupported literal clock patterns" }
                set items [lrange $patterns 0 end]
                if {![llength $items]} { error "Empty literal clock-group query" }
                foreach pattern $items {
                    if {$pattern eq "" || [string index $pattern 0] eq "-"} {
                        error "Invalid clock-group pattern"
                    }
                }
                lappend groups [dict create patterns $patterns nowarn [expr {$nowarn ne ""}]]
            } else {
                error "Unsupported clock-group grammar at line $start"
            }
            set rest [string trimleft [string range $rest [string length $token] end]]
        }
        if {$mode eq "" || [llength $groups] < 2} {
            error "Clock-group evidence requires a mode and at least two explicit groups"
        }
        lappend commands [dict create first_line $start last_line $line_number \
            original $original mode $mode groups $groups]
    }
    if {$pending ne ""} { error "Truncated continued SDC command" }
    if {![llength $commands]} { error "No clock-group commands in loaded SDC" }
    return $commands
}

proc ::classic_platform_clocks::group_hex {value} {
    binary scan [encoding convertto utf-8 $value] H* result
    return $result
}

# Resolve ONLY get_clocks queries from the current exported constraints in
# this same timing netlist. Export the original command and patterns, all
# actual clock IDs/names and complete memberships for independent checking.
# Exclusivity is not inferred from names, report_clock_transfers, or a match
# performed by a replacement glob implementation outside TimeQuest.
proc ::classic_platform_clocks::export_clock_groups {directory} {
    set completion [file join $directory platform-clock-groups-complete.tsv]
    file delete -force $completion
    set snapshot [file join $directory platform-clock-loaded-expanded.sdc]
    set channel [open $snapshot r]
    set contents [read $channel]
    close $channel
    set commands [group_commands $contents]
    set digest [lindex [exec sha256sum -- $snapshot] 0]
    if {![regexp {^[0-9a-f]{64}$} $digest]} { error "Invalid loaded SDC SHA256" }
    open_report $directory group-commands {command_id first_line last_line mode group_count command_utf8_hex}
    open_report $directory group-queries {command_id group_index query_nowarn patterns_utf8_hex clock_count}
    open_report $directory group-members {command_id group_index clock_id clock_name}
    open_report $directory group-catalog {clock_id clock_name}
    set catalog {}
    set catalog_names {}
    foreach_in_collection clock [get_clocks *] {
        set name [get_clock_info -name $clock]
        if {$name eq "" || [dict exists $catalog $clock] || [dict exists $catalog_names $name]} {
            error "Duplicate/empty clock in group-resolution catalog"
        }
        dict set catalog $clock $name
        dict set catalog_names $name $clock
        row group-catalog [list $clock $name]
    }
    if {![dict size $catalog]} { error "No measured clocks for group resolution" }
    set command_id 0
    set query_count 0
    set member_count 0
    foreach command $commands {
        incr command_id
        set groups [dict get $command groups]
        row group-commands [list $command_id [dict get $command first_line] \
            [dict get $command last_line] [dict get $command mode] [llength $groups] \
            [group_hex [dict get $command original]]]
        set group_index 0
        set membership {}
        foreach group $groups {
            incr group_index
            incr query_count
            set patterns [dict get $group patterns]
            set nowarn [dict get $group nowarn]
            if {$nowarn} { set clocks [get_clocks -nowarn $patterns] } \
            else { set clocks [get_clocks $patterns] }
            set count 0
            foreach_in_collection clock $clocks {
                set name [get_clock_info -name $clock]
                if {![dict exists $catalog $clock] || [dict get $catalog $clock] ne $name} {
                    error "Clock-group query returned an unknown clock ID/name"
                }
                if {[dict exists $membership $clock]} {
                    error "Clock appears more than once in exported grouping $command_id"
                }
                dict set membership $clock $group_index
                incr count
                incr member_count
                row group-members [list $command_id $group_index $clock $name]
            }
            row group-queries [list $command_id $group_index $nowarn [group_hex $patterns] $count]
            if {!$count} { error "Exported clock group $command_id/$group_index matched no clocks" }
        }
    }
    set channel [open $completion w]
    foreach {key value} [list schema 1 status complete \
        source platform-clock-loaded-expanded.sdc source_sha256 $digest \
        resolution get_clocks_in_same_updated_timing_netlist \
        commands $command_id queries $query_count members $member_count clocks [dict size $catalog] \
        constraints_reexecuted 0] {
        puts $channel "$key\t$value"
    }
    close $channel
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

# A pin-only collection is retained for supplementary get_fanins/no_logic
# diagnostics. Clock-route proof does not depend on re-querying a register's
# printed name: 17.0.2 reports DDIO entity:instance names which get_registers
# does not necessarily match. Node/edge APIs accept the actual IDs directly.
proc ::classic_platform_clocks::singleton_pin {node name} {
    set pattern [list [exact_pin_pattern $name]]
    set collection [get_pins -compatibility_mode -no_duplicates -nowarn $pattern]
    set ids {}
    foreach_in_collection member $collection { lappend ids $member }
    row pin-queries [list $node $name $pattern [llength $ids] [join $ids {;}]]
    if {[llength $ids] != 1 || [lindex $ids 0] ne $node} {
        error "Full-name pin query did not identify exactly $name (ID $node): $ids"
    }
    return $collection
}

# Quartus can return kpr_N from fanin/fanout queries and reg_N/port_N from
# other collections. No string-prefix conversion is valid evidence of their
# identity. Resolve the actual API type and exact full name, retain every ID,
# and require aliases to agree on their containing cell and all edge lists.
proc ::classic_platform_clocks::node_key {node} {
    variable identity_cache
    variable identity_ids
    if {![dict exists $identity_cache $node]} {
        set type [get_node_info -type $node]
        set name [get_node_info -name $node]
        set key [list $type $name]
        set cell ""
        set cell_name ""
        set cell_type ""
        if {$type ne "port"} {
            if {$type eq "pin"} { set cell [get_pin_info -parent_cell $node] } \
            else { set cell [get_node_info -cell $node] }
            set cell_name [get_cell_info -name $cell]
            set cell_type [get_cell_info -wysiwyg_type $cell]
        }
        set signature [list $cell_name $cell_type]
        foreach kind {clock synch asynch fanout} {
            lappend signature [lsort -unique [get_node_info -${kind}_edges $node]]
        }
        if {[dict exists $identity_ids $key] && \
            [dict get $identity_ids $key signature] ne $signature} {
            error "Different fitted objects share exact type/name: $type $name"
        }
        dict set identity_ids $key signature $signature
        dict set identity_cache $node $key
        row identities [list $node $type $name $cell $cell_name $cell_type]
    }
    return [dict get $identity_cache $node]
}

proc ::classic_platform_clocks::target_names {node} {
    variable target_keys
    set key [node_key $node]
    if {[dict exists $target_keys $key]} { return [dict get $target_keys $key] }
    return {}
}

# The 17.0.2 pin walk exposed a repeated incoming edge ID. Do not assume the
# API's category lists are disjoint: retain every observed category, but
# traverse each actual edge once. A duplicate within one list is still an error.
proc ::classic_platform_clocks::incoming_edges {node kinds} {
    set memberships {}
    foreach kind $kinds {
        set seen {}
        foreach edge [get_node_info -${kind}_edges $node] {
            if {[dict exists $seen $edge]} { error "Duplicate edge within $kind list for $node: $edge" }
            dict set seen $edge 1
            dict lappend memberships $edge $kind
        }
    }
    set result {}
    dict for {edge categories} $memberships {
        lappend result [list [join $categories {,}] $edge]
    }
    return $result
}

# Walk only the starting register's CLOCK edges. At intervening non-register
# nodes retain every incoming edge kind: dropping a mux control/data arc by
# its name would hide evidence. Stop at actual generated/base-clock targets,
# other registers/ports, or nodes without incoming edges. All non-target
# terminals remain unmapped. A through-node is identified by its API ID and
# exact type/name, not by a wildcard. Reconvergent paths retain the through
# state separately, so a bypass cannot be mistaken for a through route.
proc ::classic_platform_clocks::clock_roots {owner route start {through ""}} {
    set start_key [node_key $start]
    set through_key ""
    if {$through ne ""} { set through_key [node_key $through] }
    set initial_passed [expr {$through eq "" || $start_key eq $through_key}]
    set queue [list [list $start $initial_passed]]
    set seen {}
    set graph {}
    set terminals {}
    set names {}
    set root_ids {}
    set root_keys {}
    set unmapped 0
    set bypass_terminals 0
    set traversed_edges 0
    set through_seen $initial_passed
    for {set at 0} {$at < [llength $queue]} {incr at} {
        lassign [lindex $queue $at] node passed
        set key [node_key $node]
        if {$through ne "" && $key eq $through_key} { set passed 1; set through_seen 1 }
        set state [list $key $passed]
        if {[dict exists $seen $state]} { continue }
        dict set seen $state 1
        dict set graph $state {}
        if {[dict size $seen] > 4096} { error "Clock walk node limit exceeded for $owner/$route" }
        set clocks [target_names $node]
        set kind [lindex $key 0]
        set edges {}
        set reason ""
        if {[llength $clocks]} {
            set reason clock_target
        } elseif {$key ne $start_key && ($kind eq "reg" || $kind eq "port")} {
            set reason non_clock_keeper
        } else {
            set kinds [expr {$key eq $start_key && $kind eq "reg" ? [list clock] : [list clock synch asynch]}]
            set edges [incoming_edges $node $kinds]
            if {![llength $edges]} { set reason no_incoming_edges }
        }
        if {$reason ne ""} {
            row walk-terminals [list $owner $route $node [lindex $key 1] $kind $passed $reason [join $clocks {;}]]
            if {!$passed} { incr bypass_terminals }
            if {$passed && ![dict exists $terminals $key]} {
                dict set terminals $key 1
                lappend root_ids $node
                lappend root_keys $key
                if {[llength $clocks]} {
                    foreach clock $clocks {
                        lappend names $clock
                        row roots [list $owner $route [lindex $key 1] $kind $clock]
                    }
                } else {
                    incr unmapped
                    row roots [list $owner $route [lindex $key 1] $kind ""]
                }
            }
            continue
        }
        foreach item $edges {
            lassign $item edge_kind edge
            set src [get_edge_info -src $edge]
            set dst [get_edge_info -dst $edge]
            if {[node_key $dst] ne $key} { error "Incoming clock-walk edge has wrong destination: $edge" }
            set src_key [node_key $src]
            set next_passed [expr {$passed || ($through ne "" && $src_key eq $through_key)}]
            set next_state [list $src_key $next_passed]
            dict lappend graph $state $next_state
            lappend queue [list $src $next_passed]
            row walk-edges [concat [list $owner $route $passed $edge_kind $edge] \
                [edge_endpoint $src] [edge_endpoint $dst]]
            incr traversed_edges
            if {$traversed_edges > 8192} { error "Clock walk edge limit exceeded for $owner/$route" }
        }
    }
    # A visited set bounds traversal; it does not prove that the graph is
    # acyclic. Check every visited state, including paths not through the mux.
    set indegrees {}
    dict for {state children} $graph { dict set indegrees $state 0 }
    dict for {state children} $graph {
        foreach child $children {
            if {![dict exists $graph $child]} { error "Incomplete clock-walk graph for $owner/$route" }
            dict incr indegrees $child
        }
    }
    set ready {}
    dict for {state degree} $indegrees { if {$degree == 0} { lappend ready $state } }
    for {set at 0} {$at < [llength $ready]} {incr at} {
        foreach child [dict get $graph [lindex $ready $at]] {
            dict incr indegrees $child -1
            if {[dict get $indegrees $child] == 0} { lappend ready $child }
        }
    }
    if {[llength $ready] != [dict size $graph]} { error "Cycle in clock-walk graph for $owner/$route" }
    row walk-totals [list $owner $route $start $through [dict size $seen] $traversed_edges \
        [llength $root_keys] $unmapped $through_seen $bypass_terminals]
    return [dict create names [lsort -unique $names] ids [lsort -unique $root_ids] \
        keys [lsort -unique $root_keys] unmapped $unmapped through_seen $through_seen \
        bypass_terminals $bypass_terminals]
}

# The two non-stopping traversals are exported separately. Starting at a cell input pin is
# different from starting at a register: there is no final register clock edge
# to traverse. Do not silently substitute one mode for the other.
proc ::classic_platform_clocks::hps_pin_roots {pin name collection mode} {
    if {$mode eq "clock"} {
        set roots [get_fanins -clock $collection]
    } elseif {$mode eq "all"} {
        set roots [get_fanins $collection]
    } elseif {$mode eq "no_logic"} {
        set roots [get_fanins -clock -no_logic $collection]
    } else { error "Unknown HPS pin traversal: $mode" }
    set root_ids {}
    set clock_names {}
    set unmapped 0
    foreach_in_collection root $roots {
        lappend root_ids $root
        set root_name [get_node_info -name $root]
        set root_type [get_node_info -type $root]
        set clocks [target_names $root]
        if {[llength $clocks]} {
            foreach clock $clocks {
                lappend clock_names $clock
                row hps-clock-roots [list $pin $name $mode $root $root_name $root_type $clock]
            }
        } else {
            incr unmapped
            row hps-clock-roots [list $pin $name $mode $root $root_name $root_type ""]
        }
    }
    return [list [llength [lsort -unique $root_ids]] \
        [llength [lsort -unique $clock_names]] $unmapped]
}

proc ::classic_platform_clocks::hps_clock_pins {cells} {
    if {[llength $cells] != 1} {
        unproved f2sdram "Expected exactly one fitted F2SDRAM cell for pin evidence"
        return
    }
    set cell [lindex $cells 0]
    set data [cell_data $cell]
    if {[dict get $data type] ne "cyclonev_hps_interface_fpga2sdram"} {
        unproved [dict get $data name] "Unexpected WYSIWYG type for F2SDRAM pin evidence"
        return
    }
    set index {}
    foreach_in_collection pin [get_cell_info -pins $cell] {
        dict lappend index [get_pin_info -suffix $pin] $pin
    }
    foreach suffix {cmd_port_clk_0 cmd_port_clk_1 cmd_port_clk_2 \
                    rd_clk_0 rd_clk_1 rd_clk_2 rd_clk_3 \
                    wr_clk_0 wr_clk_1 wr_clk_2 wr_clk_3} {
        if {![dict exists $index $suffix] || [llength [dict get $index $suffix]] != 1} {
            unproved [dict get $data name] "Missing/ambiguous F2SDRAM clock pin: $suffix"
            continue
        }
        set pin [lindex [dict get $index $suffix] 0]
        set name [get_pin_info -name $pin]
        set input [get_pin_info -is_in_pin $pin]
        set output [get_pin_info -is_out_pin $pin]
        set clock_pin [get_pin_info -is_clock_pin $pin]
        if {[get_pin_info -parent_cell $pin] ne $cell || !$input || $output} {
            unproved $name "F2SDRAM pin host/direction differs from the expected input"
        }
        set collection [singleton_pin $pin $name]
        set clock_result [hps_pin_roots $pin $name $collection clock]
        set all_result [hps_pin_roots $pin $name $collection all]
        set no_logic_result [hps_pin_roots $pin $name $collection no_logic]
        row hps-clock-pins [concat [list $cell [dict get $data name] [dict get $data type] \
            $pin $name $suffix $input $output $clock_pin] $clock_result $all_result]
        row hps-no-logic [concat [list $pin $name] $no_logic_result]
        set walked [clock_roots $name hps_pin $pin]
        row hps-clock-walks [list $pin $name [llength [dict get $walked keys]] \
            [llength [dict get $walked names]] [dict get $walked unmapped]]
        # Preserve unexpected/empty roots for review. In particular, do not
        # infer an expected root from the HDL name, or accept a port here.
    }
}

# Inspect the three observed clockless rd_data_0 launch models and nearby
# bits without assuming that either the launch clock or hard-IP timing is
# covered. Export all direct incoming sources, not just the known FF names,
# and trace fabric consumers' clock inputs separately from the data paths.
proc ::classic_platform_clocks::hps_read_data_pins {directory cells} {
    open_report $directory hps-read-data-pins {cell_id cell_name pin_id pin_name suffix is_input is_output is_clock_pin incoming_edges direct_sources fanout_endpoints fanout_status} platform
    open_report $directory hps-read-data-sources {pin_id pin_name edge_kinds edge_id source_id source_name source_type source_cell_id source_cell_name source_wysiwyg_type source_pin_suffix destination_id destination_name destination_type destination_cell_id destination_cell_name destination_wysiwyg_type destination_pin_suffix} platform
    open_report $directory hps-read-data-source-clocks {pin_id pin_name source_id source_name source_type clock_edges walk_scope returned_roots clock_count unmapped_roots} platform
    open_report $directory hps-read-data-fanouts {pin_id pin_name endpoint_id endpoint_name endpoint_type endpoint_cell_id endpoint_cell_name endpoint_wysiwyg_type endpoint_pin_suffix clock_edges walk_scope returned_roots clock_count unmapped_roots} platform
    if {[llength $cells] != 1} { error "Expected one F2SDRAM cell for read-data evidence" }
    set cell [lindex $cells 0]
    set data [cell_data $cell]
    if {[dict get $data type] ne "cyclonev_hps_interface_fpga2sdram"} {
        error "Unexpected fitted atom for F2SDRAM read-data evidence"
    }
    set index {}
    foreach_in_collection pin [get_cell_info -pins $cell] {
        dict lappend index [get_pin_info -suffix $pin] $pin
    }
    foreach bit {5 6 7 17 18 19 20} {
        set suffix [format {rd_data_0[%d]} $bit]
        if {![dict exists $index $suffix] || [llength [dict get $index $suffix]] != 1} {
            error "Missing/ambiguous F2SDRAM read-data output: $suffix"
        }
        set pin [lindex [dict get $index $suffix] 0]
        set name [get_pin_info -name $pin]
        set input [get_pin_info -is_in_pin $pin]
        set output [get_pin_info -is_out_pin $pin]
        set clock_pin [get_pin_info -is_clock_pin $pin]
        if {[get_pin_info -parent_cell $pin] ne $cell || $input || !$output} {
            error "F2SDRAM read-data pin has unexpected host/direction: $name"
        }
        set sources {}
        set incoming [incoming_edges $pin {clock synch asynch}]
        foreach item $incoming {
            lassign $item categories edge
            set src [get_edge_info -src $edge]
            set dst [get_edge_info -dst $edge]
            if {[node_key $dst] ne [node_key $pin]} { error "Wrong read-data input-edge destination: $edge" }
            row hps-read-data-sources [concat [list $pin $name $categories $edge] \
                [edge_endpoint $src] [edge_endpoint $dst]]
            dict set sources [node_key $src] $src
        }
        dict for {key source} $sources {
            set source_name [get_node_info -name $source]
            set source_type [get_node_info -type $source]
            set clock_edges [llength [get_node_info -clock_edges $source]]
            set scope [expr {$source_type eq "reg" ? "register_clock_edges" : "incoming_graph"}]
            set walked [clock_roots "$name <- $source_name" hps_read_data_source $source]
            row hps-read-data-source-clocks [list $pin $name $source $source_name $source_type \
                $clock_edges $scope [llength [dict get $walked keys]] \
                [llength [dict get $walked names]] [dict get $walked unmapped]]
        }
        set fanout_status complete
        set endpoint_count -1
        if {[catch {hps_read_data_fanouts $pin $name} result]} {
            set fanout_status error
            unproved $name "HPS read-data fanout export failed: $result"
        } else {
            set endpoint_count $result
        }
        row hps-read-data-pins [list $cell [dict get $data name] $pin $name $suffix \
            $input $output $clock_pin [llength $incoming] [dict size $sources] $endpoint_count $fanout_status]
    }
}

proc ::classic_platform_clocks::hps_read_data_fanouts {pin name} {
    set endpoints {}
    foreach_in_collection endpoint [get_fanouts [singleton_pin $pin $name]] {
        dict set endpoints [node_key $endpoint] $endpoint
    }
    dict for {key endpoint} $endpoints {
        set type [get_node_info -type $endpoint]
        set clock_edges [llength [get_node_info -clock_edges $endpoint]]
        set scope not_a_register
        set root_count 0
        set clock_count 0
        set unmapped 0
        if {$type eq "reg"} {
            set scope register_clock_edges
            set endpoint_name [get_node_info -name $endpoint]
            set walked [clock_roots "$name -> $endpoint_name" hps_read_data_consumer $endpoint]
            set root_count [llength [dict get $walked keys]]
            set clock_count [llength [dict get $walked names]]
            set unmapped [dict get $walked unmapped]
        }
        row hps-read-data-fanouts [concat [list $pin $name] [edge_endpoint $endpoint] \
            [list $clock_edges $scope $root_count $clock_count $unmapped]]
    }
    return [dict size $endpoints]
}

# Count every no_clock node before deciding whether the edge detail is small
# enough to export. This avoids silently truncating a large hard-IP model.
proc ::classic_platform_clocks::hps_node_counts {node name cell data extra clock_count} {
    variable hps_edge_nodes
    variable hps_edge_total
    variable hps_edge_counted
    variable hps_isolated
    variable hps_extras_counted
    variable hps_common_connected
    set counts [dict create clock $clock_count]
    foreach kind {synch asynch fanout} {
        dict set counts $kind [llength [get_node_info -${kind}_edges $node]]
    }
    set total 0
    dict for {kind count} $counts { incr total $count }
    set isolated [expr {$total == 0}]
    row hps-no-clock-counts [list $node $name $cell [dict get $data name] [dict get $data type] \
        $extra $clock_count [dict get $counts synch] [dict get $counts asynch] \
        [dict get $counts fanout] $isolated]
    incr hps_edge_counted
    if {$extra} { incr hps_extras_counted }
    if {$isolated} { incr hps_isolated }
    if {!$isolated && !$extra} { incr hps_common_connected }
    if {$extra || !$isolated} {
        dict set hps_edge_nodes $node [dict create name $name counts $counts]
        incr hps_edge_total $total
    }
}

proc ::classic_platform_clocks::edge_endpoint {node} {
    variable endpoint_cache
    if {![dict exists $endpoint_cache $node]} {
        set name [get_node_info -name $node]
        set type [get_node_info -type $node]
        set suffix ""
        if {$type eq "port"} {
            # A top-level port has no containing fitted atom or pin suffix.
            set cell ""
            set cell_name ""
            set cell_type ""
        } else {
            if {$type eq "pin"} {
                set cell [get_pin_info -parent_cell $node]
                set suffix [get_pin_info -suffix $node]
            } else {
                set cell [get_node_info -cell $node]
            }
            set data [cell_data $cell]
            set cell_name [dict get $data name]
            set cell_type [dict get $data type]
        }
        dict set endpoint_cache $node [list $node $name $type $cell $cell_name $cell_type $suffix]
    }
    return [dict get $endpoint_cache $node]
}

proc ::classic_platform_clocks::hps_node_details {} {
    variable hps_edge_nodes
    variable hps_edge_total
    variable hps_edge_counted
    variable hps_isolated
    variable hps_extras_counted
    variable hps_common_connected
    variable hps_detail_limit
    foreach {key value} [list no_clock_nodes_counted $hps_edge_counted \
        known_extras_counted $hps_extras_counted isolated_nodes $hps_isolated \
        connected_common_nodes $hps_common_connected \
        detail_nodes [dict size $hps_edge_nodes] \
        detail_edges_expected $hps_edge_total detail_edge_limit $hps_detail_limit] {
        row hps-no-clock-volume [list $key $value]
    }
    if {$hps_edge_total > $hps_detail_limit} {
        row hps-no-clock-volume [list detail_edges_written 0]
        row hps-no-clock-volume [list detail_status rejected_volume_limit]
        unproved hps-no-clock-edges "Need $hps_edge_total edge details, exceeding explicit limit $hps_detail_limit; counts retained, detail export refused"
        return
    }
    set written 0
    dict for {node info} $hps_edge_nodes {
        dict for {kind count} [dict get $info counts] {
            set edges [get_node_info -${kind}_edges $node]
            if {[llength $edges] != $count || [llength [lsort -unique $edges]] != $count} {
                error "Changed/duplicate $kind edge list for [dict get $info name]"
            }
            foreach edge $edges {
                set src [get_edge_info -src $edge]
                set dst [get_edge_info -dst $edge]
                if {($kind eq "fanout" && $src ne $node) || ($kind ne "fanout" && $dst ne $node)} {
                    error "Unexpected $kind edge direction for [dict get $info name]"
                }
                row hps-no-clock-edges [concat [list $node [dict get $info name] $kind $edge] \
                    [edge_endpoint $src] [edge_endpoint $dst]]
                incr written
            }
        }
    }
    row hps-no-clock-volume [list detail_edges_written $written]
    row hps-no-clock-volume [list detail_status complete]
    if {$written != $hps_edge_total} { error "HPS edge export count mismatch" }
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
    variable target_keys
    variable failures
    open_report $directory totals {check raw_count}
    open_report $directory cells {cell_name wysiwyg_type location buried_registers}
    open_report $directory pins {cell_name pin_name suffix is_input is_output is_clock_pin}
    open_report $directory pin-queries {expected_id pin_name literal_query matched_count matched_ids}
    open_report $directory targets {clock_name target_name target_type target_id}
    open_report $directory nodes {check report_name node_name node_type cell_name wysiwyg_type location is_buried clock_edges role known_hps_extra}
    open_report $directory edges {node_name edge_id source_name source_type destination_name}
    open_report $directory roots {node_name route root_name root_type clock_name}
    open_report $directory muxes {mux_name wysiwyg_type output_pin fanout_registers}
    open_report $directory routes {node_name mux_name fanout_member direct_clock_count via_clock_count unmapped_roots root_sets_equal}
    open_report $directory unresolved {node_name reason}
    open_report $directory identities {node_id node_type node_name cell_id cell_name wysiwyg_type}
    open_report $directory walk-edges {owner route through_passed edge_kind edge_id source_id source_name source_type source_cell_id source_cell_name source_wysiwyg_type source_pin_suffix destination_id destination_name destination_type destination_cell_id destination_cell_name destination_wysiwyg_type destination_pin_suffix}
    open_report $directory walk-terminals {owner route node_id node_name node_type through_passed reason clock_names}
    open_report $directory walk-totals {owner route start_id through_id visited_states traversed_edges returned_terminals unmapped_terminals through_seen bypass_terminals}
    open_report $directory hps-clock-pins {cell_id cell_name wysiwyg_type pin_id pin_name suffix is_input is_output is_clock_pin clock_root_count clock_clock_count clock_unmapped_roots all_root_count all_clock_count all_unmapped_roots} platform
    open_report $directory hps-clock-roots {pin_id pin_name query_mode root_id root_name root_type clock_name} platform
    open_report $directory hps-no-logic {pin_id pin_name root_count clock_count unmapped_roots} platform
    open_report $directory hps-clock-walks {pin_id pin_name root_count clock_count unmapped_roots} platform
    open_report $directory hps-no-clock-counts {node_id node_name cell_id cell_name wysiwyg_type known_hps_extra clock_edges synch_edges asynch_edges fanout_edges isolated} platform
    open_report $directory hps-no-clock-edges {node_id node_name edge_kind edge_id source_id source_name source_type source_cell_id source_cell_name source_wysiwyg_type source_pin_suffix destination_id destination_name destination_type destination_cell_id destination_cell_name destination_wysiwyg_type destination_pin_suffix} platform
    open_report $directory hps-no-clock-volume {metric value} platform
    export_fanin_help $directory
    export_node_help $directory
    export_loaded_constraints $directory
    if {[catch {export_clock_groups $directory} message]} {
        unproved clock_groups "Loaded clock-group resolution failed: $message"
    }
    set issues [parse_checks [file join $directory clock-checks.rpt]]

    set reg_index {}
    foreach_in_collection reg [get_registers *] {
        dict lappend reg_index [canonical [get_node_info -name $reg]] $reg
    }
    foreach_in_collection clock [get_clocks *] {
        set clock_name [get_clock_info -name $clock]
        foreach_in_collection target [get_clock_info -targets $clock] {
            dict lappend target_clocks $target $clock_name
            dict lappend target_keys [node_key $target] $clock_name
            row targets [list $clock_name [get_node_info -name $target] [get_node_info -type $target] $target]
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
    set f2sdram_cells {}
    foreach_in_collection cell [get_cells -hierarchical *] {
        set name [canonical [get_cell_info -name $cell]]
        if {$name eq "hdmi_clk_sw" || $name eq "vga_clk_sw"} {
            dict lappend mux_index $name $cell
        }
        if {$name eq "sysmem|fpga_interfaces|f2sdram"} { lappend f2sdram_cells $cell }
    }
    # Keep both boundary observations if one encounters an unexpected API
    # result. Either failure still prevents the overall completion marker.
    if {[catch {hps_clock_pins $f2sdram_cells} message]} {
        unproved hps_clock_pins "HPS clock-pin export failed: $message"
    }
    if {[catch {hps_read_data_pins $directory $f2sdram_cells} message]} {
        unproved hps_read_data_pins "HPS read-data export failed: $message"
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
        set out_collection [singleton_pin $out $out_name]
        set fanout_regs {}
        foreach_in_collection node [get_fanouts $out_collection] {
            if {[get_node_info -type $node] eq "reg"} { dict set fanout_regs [node_key $node] 1 }
        }
        dict set mux_data $mux [dict create output $out_name output_id $out fanout $fanout_regs]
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
                hps_node_counts $node $node_name $cell $data $extra $edge_count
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
                    set direct [clock_roots $node_name direct $node]
                    set via [clock_roots $node_name $mux $node [dict get $mux_data $mux output_id]]
                    set member [dict exists [dict get $mux_data $mux fanout] [node_key $node]]
                    set same [expr {[dict get $direct keys] eq [dict get $via keys]}]
                    set unmapped [expr {[dict get $direct unmapped] + [dict get $via unmapped]}]
                    row routes [list $node_name $mux $member [llength [dict get $direct names]] \
                        [llength [dict get $via names]] $unmapped $same]
                    if {$node_type eq "reg" && $member && $same && $unmapped == 0 && \
                        [dict get $via through_seen] && [dict get $via bypass_terminals] == 0 && \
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
        # Preserve HPS boundary details before any later video traversal can
        # fail on an unexpected implementation-specific query result.
        if {$check eq "no_clock"} { hps_node_details }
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
    set ::classic_platform_clocks::target_keys {}
    set ::classic_platform_clocks::identity_cache {}
    set ::classic_platform_clocks::identity_ids {}
    set ::classic_platform_clocks::failures {}
    set ::classic_platform_clocks::endpoint_cache {}
    set ::classic_platform_clocks::hps_edge_nodes {}
    set ::classic_platform_clocks::hps_edge_total 0
    set ::classic_platform_clocks::hps_edge_counted 0
    set ::classic_platform_clocks::hps_isolated 0
    set ::classic_platform_clocks::hps_extras_counted 0
    set ::classic_platform_clocks::hps_common_connected 0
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
    puts $channel "hps_boundary_evidence\tcollected_not_classified"
    puts $channel "fanin_traversal\tmeasured_node_edges_stopped_at_clock_targets"
    puts $channel "fanin_secondary_diagnostics\tterminal_fanins_with_and_without_no_logic"
    puts $channel "node_identity\texact_api_type_and_name_with_matching_cell_and_edges"
    puts $channel "hps_edge_detail_limit\t$::classic_platform_clocks::hps_detail_limit"
    puts $channel "unresolved\t0"
    close $channel
}
