# gemmini-gt2n: time the IO ports against the measured clock-tree latency
# (2026-12-06) instead of the hand-picked +67 ps input delay the SDC used
# to carry for IO hold. See designs/src/common/io_latency_shift.tcl. The
# base delay matches constraint.sdc (clk_io_pct 0.2).
source designs/src/common/io_latency_shift.tcl
io_latency_shift clk [expr {[get_property [get_clocks clk] period] * 0.2}]
