# The pcie_us outputs are registered on user_clk (the sys_clk source pin), so
# they launch at the root of the tree; time them against the measured
# latency of the registers they feed (2026-12-23, see the file).
source designs/src/common/macro_latency_shift.tcl
macro_latency_shift sys_clk pcie_us
