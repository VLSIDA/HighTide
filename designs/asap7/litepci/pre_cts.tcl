# Time the IO ports against the measured clock-tree latency (2026-12-13,
# -100 ps slack target). On the last finish the worst hold is input -> register (dma1_writer_axi_tdata[22], -412 ps). sys_clk is on the macro pin pcie_us/user_clk, so the ft add-on's post-CTS graph rebuild is required (see io_latency_shift_ft.tcl).
# See designs/src/common/io_latency_shift.tcl. Base delay = clk_io_pct (0.2).
source designs/src/common/io_latency_shift.tcl
# Rebuilds the timing graph after CTS and shifts feedthrough outputs with
# their inputs (see the file).
source designs/src/common/io_latency_shift_ft.tcl
io_latency_shift sys_clk [expr {[get_property [get_clocks sys_clk] period] * 0.2}] {pcie_clk_p pcie_clk_n}
# The pcie_us outputs are registered on user_clk (the sys_clk source pin), so
# they launch at the root of the tree; time them against the measured
# latency of the registers they feed (2026-12-23, see the file).
source designs/src/common/macro_latency_shift.tcl
macro_latency_shift sys_clk pcie_us
