# gt2n ternip IO timing against the real clock-tree delay (2026-12-05).
#
# The SDC times the ports against an ideal clock (clk_io_pct of the period),
# but the propagated tree delivers the clock ~0.84 ns late. On the first
# routed run every input->register path failed hold by about that latency
# (43K endpoints, worst -545 ps after 85K hold buffers) and register->output
# paths failed setup the same way. Shifting the port delays by the tree
# latency L is the same as constraining them to a virtual clock with latency
# L, as a parent block clocked by the same tree would see them (same fix as
# floonoc-gt2n). Applied here, not in constraint.sdc, so synthesis and
# placement (ideal clocks) keep the original constraints; CTS writes the
# shifted delays into 4_cts.sdc for the later stages.
# Sized from the 5_1_grt.odb of that run (M4 clock): registers capturing
# inputs see 819-935 ps, registers launching outputs 818-914 ps. Inputs shift
# by ~the latest capture (input hold), outputs by ~the earliest launch
# (output hold).
set in_latency  940
set out_latency 815
set io_delay [expr {[get_property [get_clocks clk] period] * 0.2}]
set clk_port [get_ports clk_i]
set non_clock_inputs [lsearch -inline -all -not -exact [all_inputs] $clk_port]
set_input_delay  [expr {$io_delay + $in_latency}]  -clock clk $non_clock_inputs
set_output_delay [expr {$io_delay - $out_latency}] -clock clk [all_outputs]
