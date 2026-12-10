# Opt-in add-on to io_latency_shift.tcl: shift feedthrough outputs too
# (2026-12-10).
#
# Problem. io_latency_shift moves each input by the latency of the
# registers it feeds and each output by the latency of the registers that
# launch it. An output driven only by a combinational path from inputs has
# no launching register, so it keeps the base delay while its inputs move
# by L: every input -> output feedthrough then loses L of setup.
# bp_quad-asap7 (2026-12-09): my_did_i[0] -> mem_rev_data_o[10] failed by
# 3683 ps (input delay 667 + 3787 ps, output 667 ps), and period_min
# (7016 ps) was that path, not reg2reg.
#
# Fix. After io_latency_shift has set its delays, each output with no
# register startpoint but with shifted input startpoints moves by the
# largest latency among those inputs, so the shifts cancel on the
# feedthrough (as they do for a parent block clocked by the same tree).
# Outputs with register startpoints keep io_latency_shift's value.
#
# Separate file so the designs already timed with io_latency_shift.tcl keep
# their cached CTS results; fold it into io_latency_shift.tcl at the next
# suite-wide rerun.
#
# Use: source it right after io_latency_shift.tcl, before the
# io_latency_shift call, and add
# "//designs/src/common:io_latency_shift_ft.tcl" to the cts stage_data.

rename io_latency_shift_apply io_latency_shift_apply_base
proc io_latency_shift_apply {clock io_delay exclude_inputs} {
  io_latency_shift_apply_base $clock $io_delay $exclude_inputs
  set ins [all_inputs -no_clocks]
  foreach x $exclude_inputs {
    set ins [lsearch -inline -all -not -exact $ins [get_ports $x]]
  }
  set in_lat [dict create]
  set n 0
  set shifts {}
  foreach p [all_outputs] {
    set regs {}
    foreach pe [find_timing_paths -path_delay min -to $p -unique_paths_to_endpoint \
                  -group_path_count 200 -endpoint_path_count 200] {
      lappend regs [get_property $pe startpoint]
    }
    if {[llength [io_latency_shift_clock_latencies $regs]]} { continue }
    # Every input port in the output's combinational fanin (get_fanin
    # returns port pins; map them to the port objects all_inputs returns).
    set in_ports {}
    foreach x [get_fanin -to $p -startpoints_only -flat] {
      if {[get_property $x is_port]} {
        lappend in_ports [get_ports [get_full_name $x]]
      }
    }
    set best ""
    foreach ip [lsort -unique $in_ports] {
      if {[lsearch -exact $ins $ip] < 0} { continue }
      if {![dict exists $in_lat $ip]} {
        set eps {}
        foreach pe [find_timing_paths -path_delay min -from $ip \
                      -group_path_count 200 -endpoint_path_count 1] {
          lappend eps [get_property $pe endpoint]
        }
        set l [io_latency_shift_clock_latencies $eps]
        dict set in_lat $ip [expr {[llength $l] ? [lindex $l end] : ""}]
      }
      set l [dict get $in_lat $ip]
      if {$l ne "" && ($best eq "" || $l > $best)} { set best $l }
    }
    if {$best eq ""} { continue }
    puts [format "IO_LATENCY_PORT ft  %s %.4g" [get_full_name $p] $best]
    set_output_delay [expr {$io_delay - $best}] -clock $clock $p
    lappend shifts $best
    incr n
  }
  set shifts [lsort -real $shifts]
  puts [format "IO_LATENCY_SHIFT feedthrough outputs: %s" [expr {$n
    ? [format "%d ports, %.4g..%.4g" $n [lindex $shifts 0] [lindex $shifts end]]
    : "0 ports"}]]
}
