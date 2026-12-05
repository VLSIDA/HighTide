current_design floonoc_mesh_top

set clk_name      clk
set clk_port_name clk_i
# 958 ps was tuned on the hollowed mesh (HighTide#254). On the restored mesh
# the CTS-stage report_clock_min_period is 6366 ps (2026-12-02): the worst
# path is cluster-memory rw0_rd_out -> 5 gates -> wd_q, but ~123 repair
# buffers on a long wire (6.0 ns). period_min * 1.10; tighten from the
# grt_report period_min once a run finishes (routed wires sit on M4+, not the
# M3 RC that placement-stage estimates assume).
set clk_period    7000
set clk_io_pct 0.2

set clk_port [get_ports $clk_port_name]

create_clock -name $clk_name -period $clk_period $clk_port

set non_clock_inputs [all_inputs -no_clocks]
# IO budget as a fraction of the period (suite convention; was a flat
# 10 ps with no stated basis until 2026-12-05).
set_input_delay [expr $clk_period * $clk_io_pct] -clock $clk_name $non_clock_inputs
set_output_delay [expr $clk_period * $clk_io_pct] -clock $clk_name [all_outputs]

# Async reset — exclude recovery/removal checks
set_false_path -from [get_ports rst_ni]
