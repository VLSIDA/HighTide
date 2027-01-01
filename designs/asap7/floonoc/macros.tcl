# floonoc-asap7 mesh-tiled floorplan: 4x4 tiles in mesh order (gen_x =
# column from west, gen_y = row from south); each cluster's memory centered in
# its own tile so router/NI logic sits beside it. R0 only (R90 strands asap7
# fakeram pins). Positions snapped to the 0.054 x 0.270 um site grid from the
# core origin.
# 2027-01-01: tiles 703.08 x 599.94 um (die 2814.372 x 2401.92): 150 um column
# gaps and 254 um row channels. The 2452 x 2100 um die (59.5 um gaps, 179 um
# channels) failed GRT-0116 with 8,764 overflow, mostly horizontal (M4/M6) at
# the memory column boundaries.
place_macro -macro_name {gen_x\[0\].gen_y\[0\].i_cluster.u_cluster_mem} -location {76.0320 128.2500} -orientation R0
place_macro -macro_name {gen_x\[0\].gen_y\[1\].i_cluster.u_cluster_mem} -location {76.0320 728.1900} -orientation R0
place_macro -macro_name {gen_x\[0\].gen_y\[2\].i_cluster.u_cluster_mem} -location {76.0320 1328.1300} -orientation R0
place_macro -macro_name {gen_x\[0\].gen_y\[3\].i_cluster.u_cluster_mem} -location {76.0320 1928.0700} -orientation R0
place_macro -macro_name {gen_x\[1\].gen_y\[0\].i_cluster.u_cluster_mem} -location {779.1120 128.2500} -orientation R0
place_macro -macro_name {gen_x\[1\].gen_y\[1\].i_cluster.u_cluster_mem} -location {779.1120 728.1900} -orientation R0
place_macro -macro_name {gen_x\[1\].gen_y\[2\].i_cluster.u_cluster_mem} -location {779.1120 1328.1300} -orientation R0
place_macro -macro_name {gen_x\[1\].gen_y\[3\].i_cluster.u_cluster_mem} -location {779.1120 1928.0700} -orientation R0
place_macro -macro_name {gen_x\[2\].gen_y\[0\].i_cluster.u_cluster_mem} -location {1482.1920 128.2500} -orientation R0
place_macro -macro_name {gen_x\[2\].gen_y\[1\].i_cluster.u_cluster_mem} -location {1482.1920 728.1900} -orientation R0
place_macro -macro_name {gen_x\[2\].gen_y\[2\].i_cluster.u_cluster_mem} -location {1482.1920 1328.1300} -orientation R0
place_macro -macro_name {gen_x\[2\].gen_y\[3\].i_cluster.u_cluster_mem} -location {1482.1920 1928.0700} -orientation R0
place_macro -macro_name {gen_x\[3\].gen_y\[0\].i_cluster.u_cluster_mem} -location {2185.2720 128.2500} -orientation R0
place_macro -macro_name {gen_x\[3\].gen_y\[1\].i_cluster.u_cluster_mem} -location {2185.2720 728.1900} -orientation R0
place_macro -macro_name {gen_x\[3\].gen_y\[2\].i_cluster.u_cluster_mem} -location {2185.2720 1328.1300} -orientation R0
place_macro -macro_name {gen_x\[3\].gen_y\[3\].i_cluster.u_cluster_mem} -location {2185.2720 1928.0700} -orientation R0
