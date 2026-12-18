# Time the IO ports against the measured clock-tree latency (2026-12-13,
# -100 ps slack target). On the last finish the worst setup is register -> output (final_buffer_data_q -> loadstore_ddr_w_data_o[3], -0.37 ns); worst reg2reg -0.09 ns.
# See designs/src/common/io_latency_shift.tcl. Base delay = clk_io_pct (0.2).
source designs/src/common/io_latency_shift.tcl
# Rebuilds the timing graph after CTS and shifts feedthrough outputs with
# their inputs (see the file).
source designs/src/common/io_latency_shift_ft.tcl
io_latency_shift clk [expr {[get_property [get_clocks clk] period] * 0.2}] {rst_ni}
