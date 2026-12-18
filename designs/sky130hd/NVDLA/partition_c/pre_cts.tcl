# Time the IO ports against the measured clock-tree latency (2026-12-09),
# as on partition_c-gt2n: the partitions are meant as one die on one clock
# tree, so a neighbour sees these ports through the same insertion delay.
# On the 2026-12-08 rebuild the tree delivered the clock 8.5-11.3 ns late
# and the worst setup path was register -> csc2csb_resp_pd (-1.11 ns, TNS
# -79 ns); period_min (16.11 ns) was set by it. See
# designs/src/common/io_latency_shift.tcl. Base delay = clk_io_pct (0.2).
source designs/src/common/io_latency_shift.tcl
io_latency_shift nvdla_core_clk [expr {[get_property [get_clocks nvdla_core_clk] period] * 0.2}]
