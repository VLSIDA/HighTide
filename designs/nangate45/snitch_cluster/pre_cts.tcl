# nangate45/snitch_cluster CTS hook.

# Time the IO ports against the measured clock-tree latency (2026-12-05),
# replacing a hand-picked -min 4.0 ns input delay in constraint.sdc. See
# designs/src/common/io_latency_shift.tcl.
source designs/src/common/io_latency_shift.tcl
io_latency_shift clk [expr {[get_property [get_clocks clk] period] * 0.2}] {rst_ni}
