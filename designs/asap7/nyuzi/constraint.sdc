current_design NyuziProcessor

# 2026-12-13: clock 2841 -> 3530 (reg2reg floor x 1.10) for the -100 ps slack target.
set clk_period 3530
set clk_io_pct 0.2

create_clock -name clk -period $clk_period [get_ports clk]

set_input_delay  [expr $clk_period * $clk_io_pct] -clock clk [all_inputs -no_clocks]
set_output_delay [expr $clk_period * $clk_io_pct] -clock clk [all_outputs]

set_false_path -from [get_ports reset]
