# Generates the GTH wizard IP used by rtl/xilinx/fjrx_gth_quad.sv.
# Source inside an open project. NOT YET RUN: check every option the wizard
# rejects or warns about against PG182 for your Vivado version.
#
# Channel sites are derived from the ZCU102 schematic mapping (FMC HPC0 DP0-3 on
# quad 229, HPC1 DP0-3 on quad 130) and the XCZU9EG having three GTH quads per
# side. Confirm them in the Device window before building.
proc fjrx_gth_ip {name channels} {
    create_ip -name gtwizard_ultrascale -vendor xilinx.com -library ip -module_name $name
    set_property -dict [list \
        CONFIG.CHANNEL_ENABLE            $channels \
        CONFIG.TX_MASTER_CHANNEL         [lindex $channels 0] \
        CONFIG.RX_MASTER_CHANNEL         [lindex $channels 0] \
        CONFIG.RX_LINE_RATE              {5} \
        CONFIG.TX_LINE_RATE              {5} \
        CONFIG.RX_PLL_TYPE               {CPLL} \
        CONFIG.TX_PLL_TYPE               {CPLL} \
        CONFIG.RX_REFCLK_FREQUENCY       {250} \
        CONFIG.TX_REFCLK_FREQUENCY       {250} \
        CONFIG.RX_DATA_DECODING          {8B10B} \
        CONFIG.TX_DATA_ENCODING          {8B10B} \
        CONFIG.RX_USER_DATA_WIDTH        {16} \
        CONFIG.TX_USER_DATA_WIDTH        {16} \
        CONFIG.RX_INT_DATA_WIDTH         {20} \
        CONFIG.TX_INT_DATA_WIDTH         {20} \
        CONFIG.RX_BUFFER_MODE            {1} \
        CONFIG.RX_COMMA_P_ENABLE         {true} \
        CONFIG.RX_COMMA_M_ENABLE         {true} \
        CONFIG.RX_COMMA_PRESET           {K28.5} \
        CONFIG.RX_COMMA_ALIGN_WORD       {1} \
        CONFIG.RX_COMMA_SHOW_REALIGN_ENABLE {false} \
        CONFIG.FREERUN_FREQUENCY         {100} \
        CONFIG.LOCATE_TX_USER_CLOCKING   {EXAMPLE_DESIGN} \
        CONFIG.LOCATE_RX_USER_CLOCKING   {EXAMPLE_DESIGN} \
        CONFIG.ENABLE_OPTIONAL_PORTS     {rxpolarity_in} \
    ] [get_ips $name]
    generate_target all [get_ips $name]
}
fjrx_gth_ip gth_fmc0 {X1Y4 X1Y5 X1Y6 X1Y7}
fjrx_gth_ip gth_fmc1 {X0Y8 X0Y9 X0Y10 X0Y11}
