# QuestaSim regression: vsim -c -do "do run.do"   (NOT YET RUN)
# Interactive with waves:  vsim -do "set gui 1; do run.do"
onerror {quit -code 1}
onbreak {resume}
if {[file exists work]} { vdel -all }
vlib work
set r ../..
vlog -sv -quiet $r/rtl/core/fjrx_pkg.sv
foreach f [lsort [glob $r/rtl/core/*.sv]] {
    if {![string match *fjrx_pkg.sv $f]} { vlog -sv -quiet $f }
}
vlog -sv -quiet $r/tb/enc8b10b_pkg.sv $r/tb/adc_model.sv $r/tb/gth_model.sv \
     $r/tb/tb_enc8b10b.sv $r/tb/tb_link.sv
if {[info exists gui]} {
    vsim -voptargs=+acc -gLANES=8 work.tb_link
    add wave -r /tb_link/dut/*
    run -all
} else {
    foreach t {{tb_enc8b10b} {-gLANES=4 tb_link} {-gLANES=8 tb_link}} {
        eval vsim -quiet -onfinish stop $t
        run -all
        if {[string match -nocase *fatal* [runStatus -full]]} { quit -code 1 }
        quit -sim
    }
    quit -code 0
}
