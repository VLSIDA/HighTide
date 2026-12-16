# floonoc sky130hd floorplan: memories in two edge rows, mesh logic in an
# obstacle-free interior (2026-12-16).
#
# Why not mesh-tiled like asap7/nangate45/gt2n: the sky130hd fakeram OBS
# covers met1-met4, so a macro inside the mesh leaves only met5 over its
# 685 x 1115 um footprint (GRT capacity 0). Centred in its tile (util 45 ->
# 18, aspect 0.6) or in the tile's SW corner (util 30 / 18), global route
# still overflowed across and beside the memories: on the util-30 corner
# probe 42 % of the overflowed gcells were inside a macro footprint and most
# of the rest in the tile quadrant next to it (1.13M total congestion). The
# router-to-router links run through every tile, so any memory inside the
# mesh sits in their way.
#
# The memory needs little wiring: the cluster stub folds all AXI traffic
# into a 64-bit write stream, so each macro has ~150 signal nets. It can sit
# far from its router. Here the 16 memories form one row along the south
# edge (gen_y 0,1) and one along the north edge (gen_y 2,3), each near its
# mesh column (gen_x), starting west_keepout in from the west side. That
# west strip and the west edge carry the HBM IOs (io.tcl): FlooGen attaches
# all four HBM ports to the west router column. Positions come from the
# core at run time, so the die stays utilization-driven. R0 only (R90
# strands fakeram pins); snapped to the site/row grid; FIRM so
# rtl_macro_placer leaves them alone.

set block [ord::get_db_block]
set dbu   [$block getDbUnitsPerMicron]
set core  [$block getCoreArea]
set row   [lindex [$block getRows] 0]
set site_w [[$row getSite] getWidth]
set site_h [[$row getSite] getHeight]
set cx0 [$core xMin]
set cy0 [$core yMin]
set cx1 [$core xMax]
set cy1 [$core yMax]

set edge_gap     [expr {100 * $dbu}]   ;# macro to core edge (outer-side pin escape)
set west_keepout [expr {1500 * $dbu}]  ;# kept free for the HBM IO pins

set placed 0
foreach inst [$block getInsts] {
  if {![[$inst getMaster] isBlock]} { continue }
  if {![regexp {gen_x\\?\[(\d)\\?\]\.gen_y\\?\[(\d)\\?\]\.i_cluster} [$inst getName] -> gx gy]} {
    error "floonoc macros.tcl: unexpected macro [$inst getName]"
  }
  set mw [[$inst getMaster] getWidth]
  set mh [[$inst getMaster] getHeight]
  set x_lo [expr {$cx0 + $west_keepout}]
  set x_hi [expr {$cx1 - $edge_gap - $mw}]
  set pitch [expr {($x_hi - $x_lo) / 7}]
  if {$pitch < $mw + 100 * $dbu} {
    error "floonoc macros.tcl: core too narrow for 8 memories per row (pitch [expr {$pitch / double($dbu)}] um)"
  }
  # slot 0..7 along the row: two per mesh column, west to east
  set slot [expr {2 * $gx + ($gy % 2)}]
  set x [expr {$x_lo + $slot * $pitch}]
  if {$gy < 2} {
    set y [expr {$cy0 + $edge_gap}]
  } else {
    set y [expr {$cy1 - $edge_gap - $mh}]
  }
  set x [expr {$cx0 + (($x - $cx0) / $site_w) * $site_w}]
  set y [expr {$cy0 + (($y - $cy0) / $site_h) * $site_h}]
  $inst setPlacementStatus PLACED
  $inst setOrient R0
  $inst setLocation $x $y
  $inst setPlacementStatus FIRM
  incr placed
}
if {$placed != 16} { error "floonoc macros.tcl: placed $placed macros, expected 16" }

# No standard-cell rows in either memory-row band: the edge strip under the
# row, the channels between memories, and a 20 um halo on the mesh side. The
# fakeram blocks met1-met4 and GRT has no met5 capacity over it, so a cell
# placed in the strip or a channel can only reach the mesh by routing across
# a memory. On d2489a7c (rows everywhere) 95 % of the GRT overflow was such
# crossings: 190 nets, many leaf clock nets with a sink under the row
# (e.g. a flop at y = 95 um below gen_x[0].gen_y[1]), total congestion 19,398.
# Pins still escape through the channels; only placement is removed. Rows are
# trimmed rather than covered by a dbBlockage because tapcell ignores
# blockages and check_placement then fails on the taps inside them (DPL-0041).
# The west end of each band (x < west_keepout) keeps its rows.
set halo [expr {20 * $dbu}]
set mh0  0
foreach inst [$block getInsts] {
  if {[[$inst getMaster] isBlock]} { set mh0 [[$inst getMaster] getHeight]; break }
}
set bx0  [expr {$cx0 + $west_keepout - $halo}]
set band [expr {$edge_gap + $mh0 + $halo}]
set s_top [expr {$cy0 + $band}]
set n_bot [expr {$cy1 - $band}]
set trimmed 0
foreach r [$block getRows] {
  set ry0 [lindex [$r getOrigin] 1]
  set ry1 [expr {$ry0 + [[$r getSite] getHeight]}]
  if {!($ry0 < $s_top || $ry1 > $n_bot)} { continue }
  set rx0 [lindex [$r getOrigin] 0]
  set sw  [$r getSpacing]
  set nsites [expr {($bx0 - $rx0) / $sw}]
  set name [$r getName]; set site [$r getSite]; set orient [$r getOrient]
  odb::dbRow_destroy $r
  if {$nsites > 0} {
    odb::dbRow_create $block $name $site $rx0 $ry0 $orient HORIZONTAL $nsites $sw
  }
  incr trimmed
}
puts "floonoc macros.tcl: $trimmed rows trimmed to x < [expr {$bx0 / double($dbu)}] um in the memory-row bands ([expr {$band / double($dbu)}] um deep)"
puts "floonoc macros.tcl: 16 memories in south/north edge rows, pitch [expr {$pitch / double($dbu)}] um"
