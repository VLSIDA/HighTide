current_design gemmini

set clk_name  clk
set clk_port_name clock
set clk_period 1450
set clk_io_pct 0.2

set clk_port [get_ports $clk_port_name]

create_clock -name $clk_name -period $clk_period $clk_port

set non_clock_inputs [lsearch -inline -all -not -exact [all_inputs] $clk_port]

# Inputs used to carry a hand-picked +67 ps for IO hold; the measured
# clock-tree latency now replaces it at CTS (pre_cts.tcl).
set_input_delay  [expr $clk_period * $clk_io_pct] -clock $clk_name $non_clock_inputs
set_output_delay [expr $clk_period * $clk_io_pct] -clock $clk_name [all_outputs]
