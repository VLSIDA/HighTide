# Shared BlackParrot CTS workaround (repair_clock_inverters modnet strip).
source designs/src/bp_processor/pre_cts.tcl

# Time the IO ports against the measured clock-tree latency (2026-12-09).
# On the 3000 um die the tree delivers the clock ~3-3.6 ns late; on the
# 2026-12-08 rebuild the worst setup path was register -> dma_data_o
# (-2730 ps, the launch carries the insertion delay, the output port does
# not) and the worst hold path input -> register (-2511 ps). period_min was
# set by that IO path, so the reg2reg floor was hidden. See
# designs/src/common/io_latency_shift.tcl. Base delay = clk_io_pct (0.2).
source designs/src/common/io_latency_shift.tcl
# Feedthrough outputs shift with their inputs (2026-12-10; see the file).
source designs/src/common/io_latency_shift_ft.tcl
io_latency_shift CLK [expr {[get_property [get_clocks CLK] period] * 0.2}]
