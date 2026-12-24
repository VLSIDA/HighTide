# Time the IO ports against the measured clock-tree latency (2026-12-09).
# On the 2026-11-19 finish the worst setup path was register -> output port
# (u_storage_20 fakeram -> mmap_slave_axi_lite_arready, WS -4.33 ns) and
# hold failed by up to 8.16 ns over 991 endpoints: the ports are timed
# against an ideal sys_clk that the tree delivers several ns late. See
# designs/src/common/io_latency_shift.tcl. Base delay = clk_io_pct (0.2).
# pcie_clk_p/n are the PCIe reference clock inputs and carry no IO delay.
source designs/src/common/io_latency_shift.tcl
# Feedthrough outputs shift with their inputs (2026-12-10; see the file).
source designs/src/common/io_latency_shift_ft.tcl
io_latency_shift sys_clk [expr {[get_property [get_clocks sys_clk] period] * 0.2}] {pcie_clk_p pcie_clk_n}
# The pcie_us outputs are registered on user_clk (the sys_clk source pin), so
# they launch at the root of the tree; time them against the measured
# latency of the registers they feed (2026-12-23, see the file).
source designs/src/common/macro_latency_shift.tcl
macro_latency_shift sys_clk pcie_us
