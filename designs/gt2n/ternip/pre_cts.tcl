# gt2n ternip: time the IO ports against the measured clock-tree latency
# (2026-12-05). The propagated tree delivers the clock ~0.84 ns late; on the
# first routed run every input->register path failed hold by about that
# latency (43K endpoints, worst -545 ps after 85K hold buffers) and
# register->output paths failed setup the same way. The shared opt-in
# helper measures the latency from the tree CTS builds and shifts the IO
# delays; see designs/src/common/io_latency_shift.tcl. It replaces the
# probe-measured constants (inputs +940 ps, outputs -815 ps) that closed
# the 1420 ps clock. Base delay = constraint.sdc's clk_io_pct (0.2).
source designs/src/common/io_latency_shift.tcl
io_latency_shift clk [expr {[get_property [get_clocks clk] period] * 0.2}]
