# floonoc mesh-tiled floorplan, computed from the core (2026-12-05).
#
# The core is split into a 4x4 grid of tiles in mesh order (gen_x = column
# from west, gen_y = row from south) and each cluster's memory is centered
# in its own tile, so the router/NI logic sits beside its memory instead of
# RTLMP clustering the 16 macros by size with no regard to tile. Positions
# come from the core box at run time, so the die can stay
# utilization-driven (CORE_UTILIZATION) and this file needs no edit when the
# logic area or the memory size changes. R0 only (R90 strands fakeram pins);
# snapped to the site/row grid; FIRM so rtl_macro_placer leaves them alone.

set block [ord::get_db_block]
set core  [$block getCoreArea]
set row   [lindex [$block getRows] 0]
set site_w [[$row getSite] getWidth]
set site_h [[$row getSite] getHeight]
set cx0 [$core xMin]
set cy0 [$core yMin]
set tile_w [expr {([$core xMax] - $cx0) / 4}]
set tile_h [expr {([$core yMax] - $cy0) / 4}]

set placed 0
foreach inst [$block getInsts] {
  if {![[$inst getMaster] isBlock]} { continue }
  if {![regexp {gen_x\\?\[(\d)\\?\]\.gen_y\\?\[(\d)\\?\]\.i_cluster} [$inst getName] -> gx gy]} {
    error "floonoc macros.tcl: unexpected macro [$inst getName]"
  }
  set mw [[$inst getMaster] getWidth]
  set mh [[$inst getMaster] getHeight]
  if {$mw > $tile_w || $mh > $tile_h} {
    error "floonoc macros.tcl: [$inst getName] ($mw x $mh) does not fit a $tile_w x $tile_h tile"
  }
  set x [expr {$cx0 + $gx * $tile_w + ($tile_w - $mw) / 2}]
  set y [expr {$cy0 + $gy * $tile_h + ($tile_h - $mh) / 2}]
  set x [expr {$cx0 + (($x - $cx0) / $site_w) * $site_w}]
  set y [expr {$cy0 + (($y - $cy0) / $site_h) * $site_h}]
  $inst setPlacementStatus PLACED
  $inst setOrient R0
  $inst setLocation $x $y
  $inst setPlacementStatus FIRM
  incr placed
}
if {$placed != 16} { error "floonoc macros.tcl: placed $placed macros, expected 16" }
puts "floonoc macros.tcl: 16 memories mesh-tiled, tile [expr {$tile_w / double([$block getDbUnitsPerMicron])}] um"
