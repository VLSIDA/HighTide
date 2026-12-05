# floonoc: time the IO ports against the measured clock-tree latency
# (2026-12-05). On the restored mesh (HighTide#254) the clock reaches the
# registers late enough that every input->register path failed hold
# (nangate45 at 7fc1462: hold WS -1.96 ns). The shared opt-in helper
# measures the latency from the tree CTS builds and shifts the IO delays;
# see designs/src/common/io_latency_shift.tcl. The base delay matches
# constraint.sdc; the false-pathed reset is left out.
source designs/src/common/io_latency_shift.tcl
io_latency_shift clk [expr {[get_property [get_clocks clk] period] * 0.25}] {rst_ni}
