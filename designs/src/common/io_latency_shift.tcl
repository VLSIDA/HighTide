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
# Fix. Each input moves to io_delay + L_in(port) and each output to
# io_delay - L_out(port): the ports are timed against a virtual clock with
# latency L, as a parent block clocked by the same tree would see them (a
# real chip would cancel the insertion delay with a deskewing PLL).
# L_in(port) is the latest clock arrival at the registers that port feeds
# (keeps every input hold-safe); L_out(port) is the earliest at the
# registers driving that output (keeps outputs hold-safe). The setup cost
# is the latency spread within one port's registers.
#
# Per port, not one value for the design (2026-12-05): partition_p-gt2n's
# interfaces see 425, 1525, 1980 and 2104 ps of latency (spread within any
# one port <= 26 ps). A single design-wide maximum (2058 ps) pushed the
# 425 ps interfaces 1.7 ns late and failed setup by 534 ps.
#
# Mechanics. Wraps clock_tree_synthesis; right after the real tree is
# built it propagates the clock, estimates placement parasitics, measures
# each port's latency from its worst hold paths (up to 200 per port: the
# latest capturing and earliest launching registers), and sets
# the delays before CTS repair, so repair and every later stage see them
# (they land in 4_cts.sdc). Ports with no timed register path keep the
# base delay. Synthesis and placement keep the ideal-clock SDC. The log
# prints an IO_LATENCY_SHIFT summary (range over ports) and one
# IO_LATENCY_PORT line per port; record the summary in the design's
# DECISIONS.md, since other flows that read only constraint.sdc need the
# values (4_cts.sdc has them per port) to reproduce the constraint.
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

# Clock latency at the registers owning the given path endpoints or
# startpoints (ports are skipped). arrival_min_rise, not arrival_max_rise:
# on gated clock branches (NVDLA) a register's clock pin also carries the
# tag of the next edge, so its max arrival is latency + one period
# (partition_p-gt2n: 2123 vs 446 ps on the same flop).
proc io_latency_shift_clock_latencies {pins} {
  set l {}
  foreach p $pins {
    if {[get_property $p is_port]} { continue }
    if {[catch {get_cells -of_objects $p} inst] || $inst eq ""} { continue }
    foreach c [get_pins -of_objects $inst -filter "is_clock==1"] {
      set a [get_property $c arrival_min_rise]
      if {$a ne "" && $a > -1e20 && $a < 1e20} { lappend l $a }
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

  # Measure everything first: changing a delay re-times the design.
  set in_set {}
  foreach p $ins {
    set eps {}
    foreach pe [find_timing_paths -path_delay min -from $p \
                  -group_path_count 200 -endpoint_path_count 1] {
      lappend eps [get_property $pe endpoint]
    }
    set l [io_latency_shift_clock_latencies $eps]
    if {[llength $l]} { lappend in_set [list $p [lindex $l end]] }
  }
  set out_set {}
  foreach p [all_outputs] {
    set sps {}
    foreach pe [find_timing_paths -path_delay min -to $p -unique_paths_to_endpoint \
                  -group_path_count 200 -endpoint_path_count 200] {
      lappend sps [get_property $pe startpoint]
    }
    set l [io_latency_shift_clock_latencies $sps]
    if {[llength $l]} { lappend out_set [list $p [lindex $l 0]] }
  }

  foreach {name lst} [list in $in_set out $out_set] {
    set v [lsort -real [lmap e $lst {lindex $e 1}]]
    set summ($name) [expr {[llength $v]
      ? [format "%d ports, %.4g..%.4g" [llength $v] [lindex $v 0] [lindex $v end]]
      : "0 ports"}]
  }
  puts [format "IO_LATENCY_SHIFT clock %s base %.4g: input capture %s; output launch %s" \
          $clock $io_delay $summ(in) $summ(out)]

  foreach e $in_set {
    lassign $e p l
    puts [format "IO_LATENCY_PORT in  %s %.4g" [get_full_name $p] $l]
    set_input_delay [expr {$io_delay + $l}] -clock $clock $p
  }
  foreach e $out_set {
    lassign $e p l
    puts [format "IO_LATENCY_PORT out %s %.4g" [get_full_name $p] $l]
    set_output_delay [expr {$io_delay - $l}] -clock $clock $p
  }
}
