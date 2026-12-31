# Clock-domain crossings of open_jesd204b_rx. Scope to the core instance:
#   read_xdc -ref open_jesd204b_rx vivado/core_cdc.xdc
# Each crossing is a two-phase handshake: the data bus is stable for at least
# two destination clocks after its request bit is seen.
set_false_path -to [get_pins {u_csr/u_cfg/req_s_reg[0]/D u_csr/u_cfg/ack_s_reg[0]/D}]
set_false_path -to [get_pins {u_csr/u_stat/req_s_reg[0]/D u_csr/u_stat/ack_s_reg[0]/D}]
set_false_path -to [get_pins {rst_s_reg[*]/CLR}]
set_max_delay -datapath_only 4.0 -from [get_cells {u_csr/u_cfg/hold_reg[*]}]
set_max_delay -datapath_only 4.0 -from [get_cells {u_csr/u_stat/hold_reg[*]}]
