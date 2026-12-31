# Out-of-context build of the core alone, to check 250 MHz timing:
#   vivado -mode batch -source vivado/synth_core_ooc.tcl
# NOT YET RUN.
set root [file normalize [file dirname [info script]]/..]
set out  $root/build/vivado_ooc
file mkdir $out
create_project -in_memory -part xczu9eg-ffvb1156-2-e
read_verilog -sv [concat $root/rtl/core/fjrx_pkg.sv \
    [lsearch -all -inline -not [lsort [glob $root/rtl/core/*.sv]] *fjrx_pkg.sv]]
read_xdc $root/vivado/core_ooc.xdc
synth_design -top open_jesd204b_rx -mode out_of_context
opt_design
place_design
phys_opt_design
route_design
report_timing_summary -file $out/timing.rpt
report_utilization    -file $out/utilization.rpt
report_cdc -details   -file $out/cdc.rpt
puts "Worst setup slack: [get_property SLACK [get_timing_paths -setup]] ns"
