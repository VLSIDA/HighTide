set_wire_rc -clock -layer M4

# Time the IO ports against the measured clock-tree latency (2026-12-05),
# replacing a hand-picked per-port -min/-max 494/469 ps input delays in constraint.sdc. See
# designs/src/common/io_latency_shift.tcl.
source designs/src/common/io_latency_shift.tcl
io_latency_shift nvdla_core_clk [expr {[get_property [get_clocks nvdla_core_clk] period] * 0.2}]
