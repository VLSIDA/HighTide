# floonoc-asap7 mesh-tiled floorplan: 4x4 tiles of 612.6 x 425.2 um in mesh
# order (gen_x = column from west, gen_y = row from south); each cluster's
# memory centered in its own tile so router/NI logic sits beside it.
# R0 only (R90 strands asap7 fakeram pins). 2026-12-13: regenerated for the
# compacted die (DIE_AREA 2452.356 x 1703.16): 59.5 um column gaps, 79.4 um
# row gaps; positions snapped to the 0.054 x 0.270 um site grid from the core
# origin. 2026-12-17: die raised to 2100.06 um (tiles 612.6 x 524.5 um) for
# ~178 um row channels; x positions unchanged.
place_macro -macro_name {gen_x\[0\].gen_y\[0\].i_cluster.u_cluster_mem} -location {30.7800 90.1800} -orientation R0
place_macro -macro_name {gen_x\[0\].gen_y\[1\].i_cluster.u_cluster_mem} -location {30.7800 614.7900} -orientation R0
place_macro -macro_name {gen_x\[0\].gen_y\[2\].i_cluster.u_cluster_mem} -location {30.7800 1139.1300} -orientation R0
place_macro -macro_name {gen_x\[0\].gen_y\[3\].i_cluster.u_cluster_mem} -location {30.7800 1663.7400} -orientation R0
place_macro -macro_name {gen_x\[1\].gen_y\[0\].i_cluster.u_cluster_mem} -location {643.3560 90.1800} -orientation R0
place_macro -macro_name {gen_x\[1\].gen_y\[1\].i_cluster.u_cluster_mem} -location {643.3560 614.7900} -orientation R0
place_macro -macro_name {gen_x\[1\].gen_y\[2\].i_cluster.u_cluster_mem} -location {643.3560 1139.1300} -orientation R0
place_macro -macro_name {gen_x\[1\].gen_y\[3\].i_cluster.u_cluster_mem} -location {643.3560 1663.7400} -orientation R0
place_macro -macro_name {gen_x\[2\].gen_y\[0\].i_cluster.u_cluster_mem} -location {1255.9320 90.1800} -orientation R0
place_macro -macro_name {gen_x\[2\].gen_y\[1\].i_cluster.u_cluster_mem} -location {1255.9320 614.7900} -orientation R0
place_macro -macro_name {gen_x\[2\].gen_y\[2\].i_cluster.u_cluster_mem} -location {1255.9320 1139.1300} -orientation R0
place_macro -macro_name {gen_x\[2\].gen_y\[3\].i_cluster.u_cluster_mem} -location {1255.9320 1663.7400} -orientation R0
place_macro -macro_name {gen_x\[3\].gen_y\[0\].i_cluster.u_cluster_mem} -location {1868.5080 90.1800} -orientation R0
place_macro -macro_name {gen_x\[3\].gen_y\[1\].i_cluster.u_cluster_mem} -location {1868.5080 614.7900} -orientation R0
place_macro -macro_name {gen_x\[3\].gen_y\[2\].i_cluster.u_cluster_mem} -location {1868.5080 1139.1300} -orientation R0
place_macro -macro_name {gen_x\[3\].gen_y\[3\].i_cluster.u_cluster_mem} -location {1868.5080 1663.7400} -orientation R0
