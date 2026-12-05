# floonoc IO timing against the real clock-tree delay (2026-12-05).
#
# The SDC times the ports against an ideal clock, but on the restored mesh
# (HighTide#254) the propagated clock tree reaches the registers late. Every
# input->register path then fails hold by about that delay and every
# register->output path fails setup the same way (nangate45 at 7fc1462:
# hold WS -1.96 ns). Shifting the port delays by the tree latency L is the
# same as constraining them to a virtual clock with latency L, as a parent
# block clocked by the same tree would see them (the floonoc-gt2n and
# ternip-gt2n fix).
#
# gt2n hard-codes L from a CTS probe. Here it is measured during the real
# CTS run instead, so it follows the floorplan: clock_tree_synthesis is
# wrapped, and right after the tree is built the shift is sized from it.
# One shift can't be hold-safe on both sides, so inputs shift by the latest
# capture latency of registers fed by inputs (input hold) and outputs by
# the earliest launch latency of registers driving outputs (output hold).
# Applied before CTS repair, so repair and every later stage see it; the
# ideal-clock SDC still drives synthesis and placement.

set floonoc_io_delay [expr {[get_property [get_clocks clk] period] * 0.25}]

proc floonoc_clock_pin_latencies {pins} {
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

rename clock_tree_synthesis floonoc_cts_orig
proc clock_tree_synthesis {args} {
  floonoc_cts_orig {*}$args
  rename clock_tree_synthesis {}
  rename floonoc_cts_orig clock_tree_synthesis

  set_propagated_clock [all_clocks]
  estimate_parasitics -placement
  set ins [lsearch -inline -all -not -exact [all_inputs -no_clocks] [get_ports rst_ni]]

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
  set cap [floonoc_clock_pin_latencies $cap]
  set launch [floonoc_clock_pin_latencies $launch]
  set in_latency  [expr {[llength $cap]    ? [lindex $cap end]  : 0.0}]
  set out_latency [expr {[llength $launch] ? [lindex $launch 0] : 0.0}]
  puts [format "FLOONOC_IO_SHIFT input capture %d regs, max %.4g; output launch %d regs, min %.4g" \
          [llength $cap] $in_latency [llength $launch] $out_latency]

  set_input_delay  [expr {$::floonoc_io_delay + $in_latency}]  -clock clk $ins
  set_output_delay [expr {$::floonoc_io_delay - $out_latency}] -clock clk [all_outputs]
}
