# Platform default (platforms/gt2n/setRC.tcl) models clock wire RC at M5
# (166.95 ohm/um, top of the local tier). Re-model at M6, the first
# intermediate-tier layer (26.55 ohm/um), to match MIN_CLK_ROUTING_LAYER=M6.
set_wire_rc -clock -layer M6

# Time the IO ports against the measured clock-tree latency (2026-12-05),
# replacing a hand-picked per-port -min/-max 341/311 ps input delays in constraint.sdc. See
# designs/src/common/io_latency_shift.tcl.
source designs/src/common/io_latency_shift.tcl
io_latency_shift nvdla_core_clk [expr {[get_property [get_clocks nvdla_core_clk] period] * 0.2}]
