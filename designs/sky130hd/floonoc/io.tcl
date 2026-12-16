# floonoc sky130hd IO regions (2026-12-16), sourced through IO_CONSTRAINTS
# before place_pins; place_pins still chooses positions inside each region.
#
# FlooGen attaches all four HBM ports to the west router column
# (mesh_config.yml: hbm -> router [0, 0..3], dst_dir West), so every
# data IO belongs on the west side. The wide buses (5092 pins) take the
# west edge (~6700 met3 slots at the 2-track minimum). The narrow buses go
# on the west ends of the south (HBM ports 0, 1) and north (ports 2, 3)
# edges, which macros.tcl keeps free of memories for 1500 um.
#
# Port widths (per HBM port: wide req 747, wide rsp 526, narrow req 245,
# narrow rsp 80): the packed [3:0] arrays put port i in bits
# [i*w, (i+1)*w-1].

proc bus_pins {name high {low 0}} {
  set pins {}
  for {set i $low} {$i <= $high} {incr i} {
    lappend pins "${name}\[${i}\]"
  }
  return $pins
}

set_io_pin_constraint -region left:* -pin_names [list \
  {*}[bus_pins hbm_wide_out_req_o 2987] \
  {*}[bus_pins hbm_wide_out_rsp_i 2103] \
  clk_i rst_ni test_enable_i \
]
set_io_pin_constraint -region bottom:0-1400 -pin_names [list \
  {*}[bus_pins hbm_narrow_out_req_o 489] \
  {*}[bus_pins hbm_narrow_out_rsp_i 159] \
]
set_io_pin_constraint -region top:0-1400 -pin_names [list \
  {*}[bus_pins hbm_narrow_out_req_o 979 490] \
  {*}[bus_pins hbm_narrow_out_rsp_i 319 160] \
]
