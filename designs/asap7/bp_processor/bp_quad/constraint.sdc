current_design bp_processor

set clk_name  CLK
set clk_port_name clk_i
# 3333 -> 5400 ps (2026-12-10): the IO-latency-shifted run's worst reg2reg
# path (icache tv_stage_reg -> data_mem fakeram) failed by 1572 ps at 3333,
# a 4905 ps floor; 5400 = floor x 1.10. Both repair passes are skipped here
# (see BUILD), so the clock has to cover the structural memory path.
# 2026-12-13: clock 5400 -> 6000 (reg2reg floor x 1.10) for the -100 ps slack target.
set clk_period 6000
set clk_io_pct 0.2

set clk_port [get_ports $clk_port_name]

create_clock -name $clk_name -period $clk_period $clk_port

set non_clock_inputs [lsearch -inline -all -not -exact [all_inputs] $clk_port]

set_input_delay  [expr $clk_period * $clk_io_pct] -clock $clk_name $non_clock_inputs
set_output_delay [expr $clk_period * $clk_io_pct] -clock $clk_name [all_outputs]

set_driving_cell -lib_cell DFFHQNx2_ASAP7_75t_R -pin QN $non_clock_inputs
set_load [expr 4.0 * 0.683716] [all_outputs]

# CLINT timer clock mux (2026-12-13). bp_me_clint_slice's rtc_mux selects the
# mtime clock from {clk_i, a divided clk_i, rt_clk_i} with the quasi-static
# CSR mtimesel. STA infers clock-gating checks on the mux gates and times
# mtimesel_r and the rt_clk_i port as data against the falling clk edge:
# -4.43 ns hold on nangate45 (a constraint artifact, not silicon). rt_clk_i is
# an asynchronous real-time clock input, not data synchronous to clk_i.
set_false_path -from [get_ports rt_clk_i]
set_false_path -from [get_cells *clints/mtimesel_reg.data_o*]
