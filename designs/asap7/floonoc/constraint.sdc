current_design floonoc_mesh_top

set clk_name  clk
set clk_port_name clk_i
# 2026-12-13: 1650 -> 3180 ps (period_min 2889 x 1.10) with the compact die; tighten once it lands.
set clk_period 3180
set clk_io_pct 0.2

set clk_port [get_ports $clk_port_name]

create_clock -name $clk_name -period $clk_period $clk_port

set non_clock_inputs [all_inputs -no_clocks]
# IO budget as a fraction of the period (suite convention; was a flat
# 10 ps with no stated basis until 2026-12-05).
set_input_delay [expr $clk_period * $clk_io_pct] -clock $clk_name $non_clock_inputs
set_output_delay [expr $clk_period * $clk_io_pct] -clock $clk_name [all_outputs]

set_driving_cell -lib_cell DFFHQNx2_ASAP7_75t_R -pin QN $non_clock_inputs
set_load [expr 4.0 * 0.683716] [all_outputs]

# Async reset: exclude recovery/removal checks on rst_ni
set_false_path -from [get_ports rst_ni]
