# Post-GRT repair margins (2026-12-16), set here instead of in BUILD arguments.
#
# With post-GRT repair on, GRT ended clean but the routed result was setup
# -311 ps / hold -166 ps: the GRT -> RCX swing on a ~3 ns clock tree. No repair
# runs after detailed route on this pin, so the post-GRT repair has to overfix
# by the measured swing. As BUILD arguments the two margins also feed
# floorplan and CTS (variables.yaml scopes them to floorplan/cts/grt): that
# reran the whole flow from floorplan and the 350/250 ps CTS repair ran 14.9 h
# on the 4.2M-instance netlist before failing (1524b9ca). Here they apply to
# the GRT-stage repair_timing only, and the cached floorplan..CTS survive.
set ::env(SETUP_SLACK_MARGIN) 350
set ::env(HOLD_SLACK_MARGIN) 250
puts "bp_quad pre_global_route.tcl: SETUP_SLACK_MARGIN 350 ps, HOLD_SLACK_MARGIN 250 ps for post-GRT repair"
