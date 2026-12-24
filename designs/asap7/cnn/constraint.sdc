current_design cnn

set clk_name clk
set clk_port_name CLK
# 2026-12-13: clock 1000 -> 2000 (reg2reg floor x 1.10) for the -100 ps slack target.
# 2026-12-24: 2000 -> 2340 (2027Q1 period_min 2127 ps x 1.10); the 2000 ps run missed setup by 127 ps reg2reg.
set clk_period 2340
set clk_io_pct 0.125

set clk_port [get_ports $clk_port_name]

create_clock -name $clk_name -period $clk_period $clk_port

set non_clock_inputs [all_inputs -no_clocks]
# IO budget as a fraction of the period (suite convention; was a flat
# 10 ps with no stated basis until 2026-12-05).
set_input_delay [expr $clk_period * $clk_io_pct] -clock $clk_name $non_clock_inputs
set_output_delay [expr $clk_period * $clk_io_pct] -clock $clk_name [all_outputs]

set_driving_cell -lib_cell DFFHQNx2_ASAP7_75t_R -pin QN $non_clock_inputs
set dff_d_cap 0.683716
set_load [expr 4.0 * $dff_d_cap] [all_outputs]

