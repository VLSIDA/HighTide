# Std-cell keepout around every macro (2026-12-17).
#
# sky130hd's tapcell.tcl cuts rows with tapcell's default halo, so std cells
# (and the hold buffers repair_timing adds on the SRAM write-data inputs)
# can sit right against a macro edge. With the 1.0 ns hold margin the 11 h
# detailed route ended stuck at 4 violations, all within ~2.5 um of a macro
# edge: two met1 shorts and a met1 spacing at the NW corner of cbuf bank22 /
# SW corner of bank26 (Wdata pin nets and a buffer net), and a met5
# signal-to-VSS short on the top edge of bank5_ram1, which fails PSM-0069 at
# _final. An incremental reroute in the final stage cannot clear them (the
# marker-resume DRT leaves ripped-up nets unrouted, CLAUDE.md antenna row).
# Cutting the rows 10 um around each macro keeps cells off the pin edges and
# leaves room for pin escape; the macro channels are 300-900 um wide, so
# the area cost is small. ORFS' MACRO_ROWS_HALO_X/Y is asap7-only.
cut_rows -halo_width_x 10 -halo_width_y 10
puts "partition_c post_macro_place.tcl: rows cut 10 um around every macro"
