# Clock-layer capacity for global routing (2026-12-13 probe).
# FastRoute's layer assignment drops an edge below a net's minimum layer when
# no layer in range has a free track at that gcell edge (utility.cpp), then
# lowers that net's minimum layer for the rest of it. gt2n gcells are 0.42 um
# (15 x the M3 pitch), so after the platform's 25 % derate an M6-M11 edge has
# only a few tracks, and 23,888 of 96,183 clock nets ended up with >20 um on
# M2-M5 (342 mm in all). One such net (128 um of M2 along a memory's top edge)
# added 1.2 ns to the hbm_ni_1 leaf: hold WS -1113 ps before repair.
# There is no front-side PDN on gt2n, so M6-M11 carry only signal and clock.
set_global_routing_layer_adjustment M6-M11 0
