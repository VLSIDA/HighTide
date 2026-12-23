# Final-stage gallery screenshot for HighTide designs.
# Routed view with signal nets visible, power/ground hidden.

read_db $::env(ODB_FILE)

set block [ord::get_db_block]
set bbox [$block getBBox]
set xlo [ord::dbu_to_microns [$bbox xMin]]
set ylo [ord::dbu_to_microns [$bbox yMin]]
set xhi [ord::dbu_to_microns [$bbox xMax]]
set yhi [ord::dbu_to_microns [$bbox yMax]]

set width_um [expr {$xhi - $xlo}]
set height_um [expr {$yhi - $ylo}]
set width_px [expr {$width_um > $height_um ? 2000 : int(2000.0 * $width_um / $height_um)}]

# Headless web renderer (save_image -web): the 2027Q1 toolchain builds
# OpenROAD without Qt, so there is no -gui / xvfb path any more.
save_image -web -width $width_px \
  -area [list $xlo $ylo $xhi $yhi] \
  -display_option {{Nets/Power} false} \
  -display_option {{Nets/Ground} false} \
  -display_option {{Nets/Signal} true} \
  -display_option {{Misc/Scale bar} true} \
  $::env(GALLERY_IMAGE)
if { ![file exists $::env(GALLERY_IMAGE)] } {
  error "save_image -web wrote no file at $::env(GALLERY_IMAGE)"
}
