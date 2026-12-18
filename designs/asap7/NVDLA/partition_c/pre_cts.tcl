# Time the IO ports against the measured clock-tree latency (2026-12-13,
# -100 ps slack target). On the last finish the worst hold is input -> register (csb2cdma_req_pd[8] -> cdma regfile, -871 ps): the inputs are timed against an ideal clock the ~1.7 ns tree delivers late.
# See designs/src/common/io_latency_shift.tcl. Base delay = clk_io_pct (0.2).
source designs/src/common/io_latency_shift.tcl
# Rebuilds the timing graph after CTS and shifts feedthrough outputs with
# their inputs (see the file).
source designs/src/common/io_latency_shift_ft.tcl
io_latency_shift nvdla_core_clk [expr {[get_property [get_clocks nvdla_core_clk] period] * 0.2}] {direct_reset_ dla_reset_rstn test_mode tmc2slcg_disable_clock_gating global_clk_ovr_on nvdla_clk_ovr_on}
