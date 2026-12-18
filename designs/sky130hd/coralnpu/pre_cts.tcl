# Time the IO ports against the measured clock-tree latency (2026-12-09).
# The 26.9 mm2 die's tree delivers the clock 5-7 ns late; on the 2026-12-08
# rebuild the only setup violators were register -> output paths (worst
# io_debug_rb_inst_*: -2.53 ns, TNS -683 ns), which carry the insertion
# delay that the output port does not. period_min (34.03 ns) was set by
# them. See designs/src/common/io_latency_shift.tcl. Base delay =
# clk_io_pct (0.2); io_aresetn is false-pathed in constraint.sdc.
source designs/src/common/io_latency_shift.tcl
io_latency_shift io_aclk [expr {[get_property [get_clocks io_aclk] period] * 0.2}] {io_aresetn}
