# floonoc-gt2n compact mesh-tiled floorplan (2026-12-04): 4x4 tiles in mesh
# order (gen_x = column from west, gen_y = row from south), R0. The previous
# util-40 die (2388 x 2388 um, SRAMs on 597 um tile centres) left 3.4 mm2 empty:
# global placement packed all the NoC logic (79K um2 movable) into one
# 1100 x 600 um blob, up to 1.5 mm from the SRAMs (worst path SRAM ->
# off-tile logic -> addr_q, 5.5 ns of wire). Here the SRAMs sit on a tight
# grid with 40.026 um vertical gaps (addr/wd pins on L/R edges) and 72 um
# horizontal channels (rd_out/wd_in on T/B edges); the logic goes into the
# channels next to its SRAM. x on the 0.042 um site grid, y on the 0.144 um row grid.
place_macro -macro_name {gen_x\[0\].gen_y\[0\].i_cluster.u_cluster_mem} -location {41.034 73.008} -orientation R0
place_macro -macro_name {gen_x\[0\].gen_y\[1\].i_cluster.u_cluster_mem} -location {41.034 438.336} -orientation R0
place_macro -macro_name {gen_x\[0\].gen_y\[2\].i_cluster.u_cluster_mem} -location {41.034 803.664} -orientation R0
place_macro -macro_name {gen_x\[0\].gen_y\[3\].i_cluster.u_cluster_mem} -location {41.034 1168.992} -orientation R0
place_macro -macro_name {gen_x\[1\].gen_y\[0\].i_cluster.u_cluster_mem} -location {550.578 73.008} -orientation R0
place_macro -macro_name {gen_x\[1\].gen_y\[1\].i_cluster.u_cluster_mem} -location {550.578 438.336} -orientation R0
place_macro -macro_name {gen_x\[1\].gen_y\[2\].i_cluster.u_cluster_mem} -location {550.578 803.664} -orientation R0
place_macro -macro_name {gen_x\[1\].gen_y\[3\].i_cluster.u_cluster_mem} -location {550.578 1168.992} -orientation R0
place_macro -macro_name {gen_x\[2\].gen_y\[0\].i_cluster.u_cluster_mem} -location {1060.122 73.008} -orientation R0
place_macro -macro_name {gen_x\[2\].gen_y\[1\].i_cluster.u_cluster_mem} -location {1060.122 438.336} -orientation R0
place_macro -macro_name {gen_x\[2\].gen_y\[2\].i_cluster.u_cluster_mem} -location {1060.122 803.664} -orientation R0
place_macro -macro_name {gen_x\[2\].gen_y\[3\].i_cluster.u_cluster_mem} -location {1060.122 1168.992} -orientation R0
place_macro -macro_name {gen_x\[3\].gen_y\[0\].i_cluster.u_cluster_mem} -location {1569.666 73.008} -orientation R0
place_macro -macro_name {gen_x\[3\].gen_y\[1\].i_cluster.u_cluster_mem} -location {1569.666 438.336} -orientation R0
place_macro -macro_name {gen_x\[3\].gen_y\[2\].i_cluster.u_cluster_mem} -location {1569.666 803.664} -orientation R0
place_macro -macro_name {gen_x\[3\].gen_y\[3\].i_cluster.u_cluster_mem} -location {1569.666 1168.992} -orientation R0
