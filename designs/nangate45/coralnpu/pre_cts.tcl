# Time the IO ports against the measured clock-tree latency (2026-12-24).
# On the 2027Q1 toolchain the only setup violator was a register -> output
# path (deqPtr[0] -> io_debug_rb_inst_0_bits_pc[26], -130.6 ps): the launch
# register is clocked 0.71 ns down the tree while the output port is timed
# against an ideal clock. Same fix as sky130hd. See
# designs/src/common/io_latency_shift.tcl. Base delay = clk_io_pct (0.2);
# io_aresetn is false-pathed in constraint.sdc.
source designs/src/common/io_latency_shift.tcl
io_latency_shift io_aclk [expr {[get_property [get_clocks io_aclk] period] * 0.2}] {io_aresetn}
