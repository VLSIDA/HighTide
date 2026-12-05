set_wire_rc -clock -layer M6

# Time the IO ports against the measured clock-tree latency (2026-12-05):
# the partitions are meant as one die on one clock tree, so a neighbour sees
# these ports through the same insertion delay. Replaces the hand-picked
# +1950 ps input (pre_grt.tcl) / -1950 ps output (constraint.sdc) delays,
# which over-shifted the outputs (register launch latency ~1334 ps; hold WS
# -496 ps) and left hold repair unable to converge. See
# designs/src/common/io_latency_shift.tcl.
source designs/src/common/io_latency_shift.tcl
io_latency_shift nvdla_core_clk [expr {[get_property [get_clocks nvdla_core_clk] period] * 0.2}]
