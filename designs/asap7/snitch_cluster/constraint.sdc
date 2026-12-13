current_design snitch_cluster_wrapper

set clk_name  clk
set clk_port_name clk_i
# 2026-12-13: clock 6000 -> 6860 (reg2reg floor x 1.10) for the -100 ps slack target.
set clk_period 6860
set clk_io_pct 0.2

set clk_port [get_ports $clk_port_name]

create_clock -name $clk_name -period $clk_period $clk_port

set non_clock_inputs [all_inputs -no_clocks]
# IO budget as a fraction of the period. The hold-side clock-tree latency
# that the old hand-picked -min 1500 ps input delay stood in for is now
# measured after CTS by pre_cts.tcl (designs/src/common/io_latency_shift.tcl).
set_input_delay  [expr $clk_period * $clk_io_pct] -clock $clk_name $non_clock_inputs
set_output_delay [expr $clk_period * $clk_io_pct] -clock $clk_name [all_outputs]

set_driving_cell -lib_cell DFFHQNx2_ASAP7_75t_R -pin QN $non_clock_inputs
set_load [expr 4.0 * 0.683716] [all_outputs]

# Async reset: exclude recovery/removal checks on rst_ni.
# The reset tree has ~230K fanout which causes STA memory corruption
# during repair_timing. CTS will buffer the reset tree properly.
set_false_path -from [get_ports rst_ni]
