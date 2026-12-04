# floonoc-gt2n compact mesh-tiled floorplan (2026-12-04): 4x4 tiles in mesh
# order (gen_x = column from west, gen_y = row from south), R0. The SRAMs are
# 2.20 mm2 and the logic only 79K um2, so the die is sized by the SRAM grid:
# 16.002 um column gaps (addr/wd pins on the L/R edges) and 24.048 um row
# channels (rd_out/wd_in on T/B) leave 0.34 mm2 for logic, 24 %% of which the
# cells fill, so the platform PLACE_DENSITY (0.40) places each tile's logic
# around its own SRAM. (The util-40 2388 um die let placement pack all logic
# into one blob up to 1.5 mm from the SRAMs.) The SRAMs block M1-M4 only;
# tile-to-tile wiring crosses them on M5-M11. x on the 0.042 um site grid,
# y on the 0.144 um row grid.
place_macro -macro_name {gen_x\[0\].gen_y\[0\].i_cluster.u_cluster_mem} -location {17.010 25.056} -orientation R0
place_macro -macro_name {gen_x\[0\].gen_y\[1\].i_cluster.u_cluster_mem} -location {17.010 342.432} -orientation R0
place_macro -macro_name {gen_x\[0\].gen_y\[2\].i_cluster.u_cluster_mem} -location {17.010 659.808} -orientation R0
place_macro -macro_name {gen_x\[0\].gen_y\[3\].i_cluster.u_cluster_mem} -location {17.010 977.184} -orientation R0
place_macro -macro_name {gen_x\[1\].gen_y\[0\].i_cluster.u_cluster_mem} -location {502.530 25.056} -orientation R0
place_macro -macro_name {gen_x\[1\].gen_y\[1\].i_cluster.u_cluster_mem} -location {502.530 342.432} -orientation R0
place_macro -macro_name {gen_x\[1\].gen_y\[2\].i_cluster.u_cluster_mem} -location {502.530 659.808} -orientation R0
place_macro -macro_name {gen_x\[1\].gen_y\[3\].i_cluster.u_cluster_mem} -location {502.530 977.184} -orientation R0
place_macro -macro_name {gen_x\[2\].gen_y\[0\].i_cluster.u_cluster_mem} -location {988.050 25.056} -orientation R0
place_macro -macro_name {gen_x\[2\].gen_y\[1\].i_cluster.u_cluster_mem} -location {988.050 342.432} -orientation R0
place_macro -macro_name {gen_x\[2\].gen_y\[2\].i_cluster.u_cluster_mem} -location {988.050 659.808} -orientation R0
place_macro -macro_name {gen_x\[2\].gen_y\[3\].i_cluster.u_cluster_mem} -location {988.050 977.184} -orientation R0
place_macro -macro_name {gen_x\[3\].gen_y\[0\].i_cluster.u_cluster_mem} -location {1473.570 25.056} -orientation R0
place_macro -macro_name {gen_x\[3\].gen_y\[1\].i_cluster.u_cluster_mem} -location {1473.570 342.432} -orientation R0
place_macro -macro_name {gen_x\[3\].gen_y\[2\].i_cluster.u_cluster_mem} -location {1473.570 659.808} -orientation R0
place_macro -macro_name {gen_x\[3\].gen_y\[3\].i_cluster.u_cluster_mem} -location {1473.570 977.184} -orientation R0
