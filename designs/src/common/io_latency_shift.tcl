# Opt-in helper: shift a design's IO delays by its measured clock-tree
# latency, at CTS time (2026-12-05).
#
# Problem. constraint.sdc times the ports against an ideal clock, but after
# CTS the clock reaches the registers L later. On a large die (floonoc,
# ternip on gt2n: L ~0.8-2 ns) every input->register path then fails hold
# by about L and every register->output path loses about L of setup; hold
# repair cannot fix it (floonoc-gt2n: 42 h without converging; ternip-gt2n:
# 85K hold buffers). Diagnose it before opting in: the hold/setup
# violators are IO paths and the violation is about the clock latency.
#
# Fix. Inputs move to io_delay + L_in and outputs to io_delay - L_out: the
# ports are timed against a virtual clock with latency L, as a parent
# block clocked by the same tree would see them (a real chip would cancel
# the insertion delay with a deskewing PLL). L_in is the latest clock
# arrival at registers capturing inputs (keeps every input hold-safe);
# L_out is the earliest at registers driving outputs (keeps outputs
# hold-safe). The setup cost is the latency spread across those registers.
#
# Mechanics. Wraps clock_tree_synthesis; right after the real tree is
# built it propagates the clock, estimates placement parasitics, measures
# L from the 3000 worst input-hold and output-setup paths, and sets the
# delays before CTS repair, so repair and every later stage see them (they
# land in 4_cts.sdc). Synthesis and placement keep the ideal-clock SDC.
# The log prints an IO_LATENCY_SHIFT line with the measured values; record
# them in the design's DECISIONS.md, since other flows that read only
# constraint.sdc need them to reproduce the constraint.
#
# Use (two lines in the design's pre_cts.tcl, plus
#   stage_data = {"cts": ["//designs/src/common:io_latency_shift.tcl"]}
# in its BUILD; merge with any existing stage_data entries):
#
#   source designs/src/common/io_latency_shift.tcl
#   io_latency_shift clk 10 {rst_ni}
#
# Arguments: clock name, base IO delay in the SDC's time unit (the delay
# constraint.sdc applies to both inputs and outputs), and input ports to
# leave out (e.g. a false-pathed reset). The clock port is always excluded.

proc io_latency_shift {clock io_delay {exclude_inputs {}}} {
  set ::io_latency_shift_args [list $clock $io_delay $exclude_inputs]
  rename ::clock_tree_synthesis ::io_latency_shift_cts_orig
  proc ::clock_tree_synthesis {args} {
    ::io_latency_shift_cts_orig {*}$args
    rename ::clock_tree_synthesis {}
    rename ::io_latency_shift_cts_orig ::clock_tree_synthesis
    ::io_latency_shift_apply {*}$::io_latency_shift_args
  }
}

proc io_latency_shift_clock_latencies {pins} {
  set l {}
  foreach p $pins {
    if {[catch {get_cells -of_objects $p} inst] || $inst eq ""} { continue }
    foreach c [get_pins -of_objects $inst -filter "is_clock==1"] {
      set a [get_property $c arrival_max_rise]
      if {$a ne ""} { lappend l $a }
    }
  }
  return [lsort -real $l]
}

proc io_latency_shift_apply {clock io_delay exclude_inputs} {
  set_propagated_clock [all_clocks]
  estimate_parasitics -placement
  set ins [all_inputs -no_clocks]
  foreach x $exclude_inputs {
    set ins [lsearch -inline -all -not -exact $ins [get_ports $x]]
  }

  set cap {}
  foreach pe [find_timing_paths -path_delay min -from $ins \
                -group_path_count 3000 -endpoint_path_count 1] {
    lappend cap [get_property $pe endpoint]
  }
  set launch {}
  foreach pe [find_timing_paths -path_delay max -to [all_outputs] \
                -group_path_count 3000 -endpoint_path_count 1] {
    lappend launch [get_property $pe startpoint]
  }
  set cap    [io_latency_shift_clock_latencies $cap]
  set launch [io_latency_shift_clock_latencies $launch]
  set in_latency  [expr {[llength $cap]    ? [lindex $cap end]  : 0.0}]
  set out_latency [expr {[llength $launch] ? [lindex $launch 0] : 0.0}]
  puts [format "IO_LATENCY_SHIFT clock %s base %.4g: input capture %d regs, max %.4g; output launch %d regs, min %.4g" \
          $clock $io_delay [llength $cap] $in_latency [llength $launch] $out_latency]

  set_input_delay  [expr {$io_delay + $in_latency}]  -clock $clock $ins
  set_output_delay [expr {$io_delay - $out_latency}] -clock $clock [all_outputs]
}
