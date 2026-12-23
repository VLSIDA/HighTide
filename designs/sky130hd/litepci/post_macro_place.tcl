# Keep std cells (and the hold buffers repair adds) 10 um off every macro
# edge, as on NVDLA partition_c-sky130hd: there, cells hugging macro edges
# left detailed-route violations that DRT could not clear.
cut_rows -halo_width_x 10 -halo_width_y 10
puts "litepci post_macro_place.tcl: rows cut 10 um around every macro"
