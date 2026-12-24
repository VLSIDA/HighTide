# Opt-in helper: time a clock-generating macro's registered outputs against
# the measured clock-tree latency, at CTS time (2026-12-23).
#
# Problem. A macro whose output pin is the clock source (litepci: sys_clk is
# created on pcie_us/user_clk) and whose other outputs are registered on that
# clock (Liberty rising_edge arcs from user_clk) launches its data at the
# root of the tree, with zero latency, while the core registers that capture
# it are clocked L later. Every macro -> register path then fails hold by
# about L. litepci after the pcie_us outputs got their CK->Q arcs (d1bae0ff):
# asap7 CTS found 7975 hold endpoints and inserted 19,842 hold buffers
# (GRT-0116 congestion); nangate45 finished with hold WS -557 ps on
# pcie_us/user_reset -> async-set pins. A real hard IP would clock its output
# registers from the balanced tree (or deskew with a PLL); the placeholder
# macro has no clock input pin for CTS to balance.
#
# Fix. Same idea as io_latency_shift.tcl, applied to the macro boundary: each
# registered output pin is timed as if launched by a register sitting at the
# latest clock arrival among the registers it feeds. After the real tree is
# built, per pin: measure the Liberty CK->Q arrival (min and max over rise
# and fall, with the placement parasitics) and the latest capture latency L
# of its register endpoints (up to 200, from the worst hold paths through
# the pin); then false-path the macro's own launches
# (set_false_path -from <macro clock pin>) and set
#   set_input_delay -max (CK->Q max + L) / -min (CK->Q min + L)
# on the pin. An input delay on an internal pin adds a second launch at the
# pin but does not replace the arc's (min analysis would keep the early arc
# arrival), so the arc launch has to go. Not set_disable_timing on the
# macro (first version, f7270215): with its arcs disabled OpenSTA computes
# no delays downstream of the pins (every buffer on the net times at 0 ps;
# litepci-nangate45 hold repair stacked zero-delay buffers and ended at
# -351 ps). With the arcs kept, the drive and slew still come from them. A pin that only reaches ports gets L = 0 (its arc timing,
# unchanged). The values land in 4_cts.sdc, so CTS repair and every later
# stage see them. The log prints a MACRO_LATENCY_SHIFT summary and one
# MACRO_LATENCY_PIN line per pin; record the summary in the design's
# DECISIONS.md. Max-capacitance checks on the pins stay (they are pin
# properties), so repair_design still buffers high-fanout outputs.
#
# Use (in the design's pre_cts.tcl, plus
#   "//designs/src/common:macro_latency_shift.tcl"
# in its cts stage_data):
#
#   source designs/src/common/macro_latency_shift.tcl
#   macro_latency_shift <clock> <macro instance>
#
# If io_latency_shift is used too, call macro_latency_shift after
# io_latency_shift: it then runs right after the IO shift (same graph,
# parasitics). Otherwise it wraps clock_tree_synthesis itself.

proc macro_latency_shift {clock inst} {
  set ::macro_latency_shift_args [list $clock $inst]
  if {[llength [info procs ::io_latency_shift_apply]]} {
    rename ::io_latency_shift_apply ::macro_latency_shift_io_apply
    proc ::io_latency_shift_apply {args} {
      ::macro_latency_shift_io_apply {*}$args
      ::macro_latency_shift_apply {*}$::macro_latency_shift_args
    }
    return
  }
  rename ::clock_tree_synthesis ::macro_latency_shift_cts_orig
  proc ::clock_tree_synthesis {args} {
    ::macro_latency_shift_cts_orig {*}$args
    rename ::clock_tree_synthesis {}
    rename ::macro_latency_shift_cts_orig ::clock_tree_synthesis
    set_propagated_clock [all_clocks]
    estimate_parasitics -placement
    # Clock on an instance pin: rebuild the graph so the new tree is
    # clocked (see io_latency_shift_ft.tcl).
    sta::network_changed_non_sdc
    ::macro_latency_shift_apply {*}$::macro_latency_shift_args
  }
}

# Latest-capture helper, same as io_latency_shift_clock_latencies (copied so
# the file also works without io_latency_shift.tcl): clock-pin
# arrival_min_rise of the registers owning the given pins, sorted.
proc macro_latency_shift_clock_latencies {pins} {
  set l {}
  foreach p $pins {
    if {[get_property $p is_port]} { continue }
    if {[catch {get_cells -of_objects $p} inst] || $inst eq ""} { continue }
    foreach c [get_pins -of_objects $inst -filter "is_clock==1"] {
      set a [get_property $c arrival_min_rise]
      if {[macro_latency_shift_finite $a]} { lappend l $a }
    }
  }
  return [lsort -real $l]
}

proc macro_latency_shift_finite {v} {
  return [expr {$v ne "" && $v > -1e20 && $v < 1e20}]
}

proc macro_latency_shift_apply {clock inst} {
  set cell [get_cells $inst]
  # Measure everything first: changing a delay re-times the design.
  set pin_set {}
  set nreg 0
  foreach p [get_pins -of_objects $cell -filter "direction==output"] {
    if {[get_property $p is_clock]} { continue }
    set ar {}
    foreach k {arrival_max_rise arrival_max_fall arrival_min_rise arrival_min_fall} {
      set ar [linsert $ar end [get_property $p $k]]
    }
    lassign $ar xr xf nr nf
    set amax [lindex [lsort -real [lmap v [list $xr $xf] {
      expr {[macro_latency_shift_finite $v] ? $v : -1e30}}]] end]
    set amin [lindex [lsort -real [lmap v [list $nr $nf] {
      expr {[macro_latency_shift_finite $v] ? $v : 1e30}}]] 0]
    # No CK->Q arrival: unconnected or untimed pin, nothing to time.
    if {$amax < -1e20 || $amin > 1e20} { continue }
    set eps {}
    foreach pe [find_timing_paths -path_delay min -through $p \
                  -group_path_count 200 -endpoint_path_count 1] {
      lappend eps [get_property $pe endpoint]
    }
    set l [macro_latency_shift_clock_latencies $eps]
    if {[llength $l]} {
      set lat [lindex $l end]
      incr nreg
    } else {
      set lat 0
    }
    lappend pin_set [list $p $amin $amax $lat]
  }

  set v [lsort -real [lmap e $pin_set {lindex $e 3}]]
  puts [format "MACRO_LATENCY_SHIFT clock %s instance %s: %d pins (%d with register loads), latency %s" \
          $clock $inst [llength $pin_set] $nreg [expr {[llength $v]
            ? [format "%.4g..%.4g" [lindex $v 0] [lindex $v end]] : "-"}]]
  if {![llength $pin_set]} { return }

  foreach ck [get_pins -of_objects $cell -filter "is_clock==1"] {
    set_false_path -from $ck
  }
  foreach e $pin_set {
    lassign $e p amin amax lat
    puts [format "MACRO_LATENCY_PIN %s ckq %.4g..%.4g latency %.4g" \
            [get_full_name $p] $amin $amax $lat]
    set_input_delay -max [expr {$amax + $lat}] -clock $clock $p
    set_input_delay -min [expr {$amin + $lat}] -clock $clock $p
  }
  # Check: the worst hold path through each pin must now start at the pin.
  set bad 0
  foreach e $pin_set {
    set p [lindex $e 0]
    foreach pe [find_timing_paths -path_delay min -through $p] {
      if {[get_full_name [get_property $pe startpoint]] ne [get_full_name $p]} {
        incr bad
      }
    }
  }
  puts "MACRO_LATENCY_SHIFT check: $bad pins still launched by the macro arc"
}
