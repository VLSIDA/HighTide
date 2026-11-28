# VDD hookup for the one rotated macro, bank13_ram1 (2026-11-27).
#
# R90 turns the macro's met4 power straps horizontal, parallel to the core
# met5 stripes. Their pitches never line up both nets: pins repeat every
# 10.88 um per net with VDD 5.44 um above VSS, stripes every 27.2 um per
# net 13.6 um apart, so pdngen found met5 over every VSS strap it needed and
# none over VDD (PSM-0069). pdngen's macro grid cannot fix it: its halo may
# not overlap std-cell rows (PDN-0008), so its stripes cannot reach the core
# grid and are dropped as floating.
#
# This adds, after pdngen, a met5 VDD stripe on every VDD strap that clears
# the core met5 stripes by the 1.6 um spacing rule. Each runs across the
# macro, with an M4M5 via every 20 um on the strap, and on past both macro
# edges to the nearest core met4 VDD stripe, where it gets one more via.

set block [ord::get_db_block]
set tech [[ord::get_db] getTech]
set dbu [$block getDbUnitsPerMicron]
proc um {v} { return [expr {round($v * [[ord::get_db_block] getDbUnitsPerMicron])}] }

set inst [$block findInst {u_NV_NVDLA_cbuf/u_cbuf_ram_bank13_ram1/r_nv_ram_rws_256x64/ram_Inst_256X64/sram}]
if {$inst eq "NULL" || [$inst getOrient] ne "R90"} {
  utl::warn FLW 9101 "post_pdn: bank13_ram1 not found or not R90; nothing added"
  return
}
set vdd [$block findNet VDD]
set m4 [$tech findLayer met4]
set m5 [$tech findLayer met5]
set via [$tech findVia M4M5_PR]
set ibox [$inst getBBox]
set X0 [$ibox xMin]; set X1 [$ibox xMax]; set Y0 [$ibox yMin]

# Existing met5 shapes (any net) and core met4 VDD stripes.
set m5shapes {}
set m4vdd {}
foreach net [list $vdd [$block findNet VSS]] {
  foreach sw [$net getSWires] {
    foreach w [$sw getWires] {
      if {[$w isVia]} continue
      set L [$w getTechLayer]
      if {$L eq $m5} {
        lappend m5shapes [list [$net getName] [$w xMin] [$w yMin] [$w xMax] [$w yMax]]
      } elseif {$L eq $m4 && $net eq $vdd} {
        lappend m4vdd [list [$w xMin] [$w yMin] [$w xMax] [$w yMax]]
      }
    }
  }
}

set hw [um 0.8]
set gap [um 1.6]
set sw [odb::dbSWire_create $vdd ROUTED]
set nstripe 0
set nvia 0
# The VDD straps sit at LEF x 7.6 + 10.88k (1.2 wide); R90 maps LEF x to
# placed y above the macro origin, and LEF y 4.08..860.88 to placed x.
for {set k 0} {1} {incr k} {
  set c [expr {$Y0 + [um [expr {8.2 + 10.88 * $k}]]}]
  if {$c + $hw > [$ibox yMax]} break
  # Nearest core met4 VDD stripe beyond each macro edge that spans y=c.
  set left ""; set right ""
  foreach s $m4vdd {
    lassign $s a b e f
    if {$b > $c - $hw || $f < $c + $hw} continue
    if {$e < $X0 && ($left eq "" || $a > [lindex $left 0])} { set left $s }
    if {$a > $X1 && ($right eq "" || $a < [lindex $right 0])} { set right $s }
  }
  if {$left eq "" || $right eq ""} continue
  set xa [lindex $left 0]; set xb [lindex $right 2]
  # Skip if any VSS met5 shape is closer than the spacing rule, or a VDD one
  # is close without overlapping (a notch).
  set ok 1
  foreach s $m5shapes {
    lassign $s n a b e f
    if {$e < $xa - $gap || $a > $xb + $gap} continue
    set sep [expr {max($b - ($c + $hw), ($c - $hw) - $f)}]
    if {$n eq "VSS" && $sep < $gap} { set ok 0; break }
    if {$n eq "VDD" && $sep >= 0 && $sep < $gap} { set ok 0; break }
  }
  if {!$ok} continue
  odb::dbSBox_create $sw $m5 $xa [expr {$c - $hw}] $xb [expr {$c + $hw}] STRIPE
  incr nstripe
  for {set x [expr {$X0 + [um 6.0]}]} {$x < $X1 - [um 6.0]} {incr x [um 20.0]} {
    odb::dbSBox_create $sw $via $x $c STRIPE
    incr nvia
  }
  foreach s [list $left $right] {
    odb::dbSBox_create $sw $via [expr {([lindex $s 0] + [lindex $s 2]) / 2}] $c STRIPE
    incr nvia
  }
}
utl::info FLW 9102 "post_pdn: bank13_ram1 VDD: $nstripe met5 stripes, $nvia M4M5 vias"
if {$nstripe == 0} {
  utl::error FLW 9103 "post_pdn: no VDD stripe fits over bank13_ram1"
}
