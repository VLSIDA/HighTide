# litepci-sky130hd hand floorplan (2026-12-18).
#
# Four rows of macros separated by 300 um horizontal channels that hold the
# std cells.  Every sky130hd fakeram here has most of its pins on the N and
# S edges (230w128d: 345 S / 235 N / 66 W / 63 E), so every row faces a
# channel on both sides.  pcie_us has all 1303 pins on its N edge and sits in
# row 3 so they face the row 3/4 channel.  The two tall 130w1024d macros each
# span two rows: one at the west end of rows 1-2, one at the east end of
# rows 3-4.  Within a row the macros are spread evenly between the margins,
# so short rows get wider vertical gaps.
#
# Replaces the RTLMP placement on a 9737 um square die (95 mm2, macros piled
# in one corner band, most of the die empty).

set block [ord::get_db_block]
set dbu   [$block getDbUnitsPerMicron]
set core  [$block getCoreArea]
set cx0 [$core xMin]; set cy0 [$core yMin]
set cx1 [$core xMax]; set cy1 [$core yMax]

set site  [[lindex [$block getRows] 0] getSite]
set sw [$site getWidth]; set sh [$site getHeight]
proc snap {v o p} { return [expr {$o + int(round(double($v - $o) / $p)) * $p}] }

set margin  [expr {150 * $dbu}]
set channel [expr {300 * $dbu}]
set min_gap [expr {100 * $dbu}]

# Bucket macros by master, in a stable (name-sorted) order.
array set pool {}
set macros {}
foreach inst [$block getInsts] {
  if {[[$inst getMaster] isBlock]} { lappend macros $inst }
}
foreach inst [lsort -command {apply {{a b} {string compare [$a getName] [$b getName]}}} $macros] {
  lappend pool([[$inst getMaster] getName]) $inst
}
proc take {master} {
  upvar #0 pool pool
  if {![info exists pool($master)] || [llength $pool($master)] == 0} {
    error "litepci macros.tcl: ran out of $master"
  }
  set i [lindex $pool($master) 0]
  set pool($master) [lrange $pool($master) 1 end]
  return $i
}

set T   fakeram_1rw1r_130w1024d_sram
set M512 fakeram_1rw1r_130w512d_sram
set M230 fakeram_1rw1r_230w128d_sram
set M92  fakeram_1rw1r_92w256d_sram
set M128 fakeram_1rw1r_130w128d_sram

set t1 [take $T]
set t2 [take $T]
# Each row: list of instances; "reserve:<inst>" keeps the slot of a tall
# macro placed by an earlier row without placing it again.
set rows [list \
  [list $t1 [take $M230] [take $M230] [take $M230] [take $M230] [take $M92]] \
  [list reserve:$t1 [take $M230] [take $M230] [take $M230] [take $M230] [take $M128]] \
  [list [take $M512] [take $M512] [take $M92] [take $M92] [take pcie_us] $t2] \
  [list [take $M512] [take $M512] [take $M92] [take $M128] reserve:$t2] \
]
foreach k [array names pool] {
  if {[llength $pool($k)] > 0} { error "litepci macros.tcl: unplaced $k: [llength $pool($k)]" }
}

proc inst_of {e} { if {[string match reserve:* $e]} { return [string range $e 8 end] }; return $e }

set y [expr {$cy0 + $margin}]
set r 0
foreach row $rows {
  incr r
  set content 0
  set row_h 0
  foreach e $row {
    set m [[inst_of $e] getMaster]
    incr content [$m getWidth]
    # A tall macro's height counts only in the row that places it; the row
    # pitch follows the regular (949 um) macros so the channels stay aligned.
    if {![string match reserve:* $e] && [$m getName] ne $T && [$m getHeight] > $row_h} {
      set row_h [$m getHeight]
    }
  }
  set n [llength $row]
  set gap [expr {($cx1 - $cx0 - 2 * $margin - $content) / ($n - 1)}]
  if {$gap < $min_gap} {
    error "litepci macros.tcl: row $r too wide (gap [expr {$gap / double($dbu)}] um)"
  }
  set x [expr {$cx0 + $margin}]
  foreach e $row {
    set inst [inst_of $e]
    if {![string match reserve:* $e]} {
      $inst setOrient R0
      $inst setLocation [snap $x $cx0 $sw] [snap $y $cy0 $sh]
      $inst setPlacementStatus FIRM
    }
    set x [expr {$x + [[$inst getMaster] getWidth] + $gap}]
  }
  puts [format "litepci macros.tcl: row %d y=%.2f um, %d macros, gap %.1f um" \
    $r [expr {($y - $cy0) / double($dbu)}] $n [expr {$gap / double($dbu)}]]
  set y [expr {$y + $row_h + $channel}]
}
set top [expr {$y - $channel + $margin}]
if {$top > $cy1} {
  error "litepci macros.tcl: core too short by [expr {($top - $cy1) / double($dbu)}] um"
}
