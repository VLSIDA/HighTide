# gt2n floonoc clock fixes, applied before CTS (2026-12-02).
#
# 1. Clock wire RC at M6 (26.55 ohm/um), not the platform's M5 (166.95),
#    to match MIN_CLK_ROUTING_LAYER=M6. Same as NVDLA partition_c/p on gt2n.
set_wire_rc -clock -layer M6

# 2. IO timing against the real clock-tree delay. The SDC times the ports
#    against an ideal clock (0.2 x period in/out), but the propagated tree on this
#    2 mm, 278K-sink die delivers the clock ~2 ns late: every input->register
#    path failed hold by about that delay, output ports failed setup the same
#    way, and post-GRT hold repair ran 42 h at -5.6 ns without converging
#    (2026-11-29). The shared opt-in helper measures the latency from the
#    tree CTS builds and shifts the IO delays; see
#    designs/src/common/io_latency_shift.tcl. It replaces the probe-measured
#    constants (inputs +2180 ps, outputs -1900 ps on the 2000 x 1375 um
#    floorplan). The false-pathed reset is left out.
source designs/src/common/io_latency_shift.tcl
io_latency_shift clk [expr {[get_property [get_clocks clk] period] * 0.2}] {rst_ni}
