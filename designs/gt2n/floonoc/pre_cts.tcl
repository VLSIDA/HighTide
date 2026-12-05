# gt2n floonoc clock fixes, applied before CTS (2026-12-02).
#
# 1. Clock wire RC at M6 (26.55 ohm/um), not the platform's M5 (166.95),
#    to match MIN_CLK_ROUTING_LAYER=M6. Same as NVDLA partition_c/p on gt2n.
set_wire_rc -clock -layer M6

# 2. IO timing against the real clock-tree delay. The SDC times the ports
#    against an ideal clock (10 ps in/out), but the propagated tree on this
#    2 mm, 278K-sink die delivers the clock ~2 ns late (CTS probe,
#    CTS_BUF_DISTANCE 100). Every input->register path then failed hold by
#    ~that delay and output ports failed setup the same way; post-GRT hold
#    repair ran 42 h at -5.6 ns without converging (2026-11-29). Shifting the
#    port delays by the tree latency L is the same as constraining them to a
#    virtual clock with latency L, as a parent block clocked by the same tree
#    would see them. A real chip with a clock tree this deep would most
#    likely drive it from a PLL with the tree in its feedback loop (zero-delay
#    buffer mode), which cancels the insertion delay at the IO; this shift
#    stands in for that compensation. Applied here, not in constraint.sdc,
#    so synthesis and placement (ideal clocks) keep the original
#    constraints; CTS writes the shifted delays into 4_cts.sdc for the later
#    stages.
#    Sized from a CTS probe on the 2000 x 1375 um floorplan (2026-12-05):
#    registers launching output ports see 1905-2161 ps, registers capturing
#    inputs 1859-2172 ps (2080 x 1535 um: 1911-2124 / 1907-2184). One shift can't be hold-safe on both sides, so
#    inputs shift by ~the latest capture (input hold) and outputs by ~the
#    earliest launch (output hold); the setup cost (~0.2 ns a side) is
#    well inside the period. (2500 was sized for the old 2388 um die.)
set in_latency  2180
set out_latency 1900
set_input_delay  [expr {10 + $in_latency}]  -clock clk [all_inputs -no_clocks]
set_output_delay [expr {10 - $out_latency}] -clock clk [all_outputs]
