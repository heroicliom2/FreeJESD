# Clocks for the out-of-context build
create_clock -name core_clk -period 4.000 [get_ports core_clk]
create_clock -name s_axi_aclk -period 10.000 [get_ports s_axi_aclk]
set_false_path -to [get_pins {u_csr/u_cfg/req_s_reg[0]/D u_csr/u_cfg/ack_s_reg[0]/D}]
set_false_path -to [get_pins {u_csr/u_stat/req_s_reg[0]/D u_csr/u_stat/ack_s_reg[0]/D}]
set_false_path -to [get_pins {rst_s_reg[*]/CLR}]
set_max_delay -datapath_only 4.0 -from [get_cells {u_csr/u_cfg/hold_reg[*]}]
set_max_delay -datapath_only 4.0 -from [get_cells {u_csr/u_stat/hold_reg[*]}]
