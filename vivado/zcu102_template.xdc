# TEMPLATE. Fill in the pins from your FMC card; nothing here has been built.
create_clock -name refclk0 -period 4.000 [get_ports {refclk_p[0]}]
create_clock -name refclk1 -period 4.000 [get_ports {refclk_p[1]}]

# set_property PACKAGE_PIN <GBTCLK0_M2C_P, FMC HPC0> [get_ports {refclk_p[0]}]
# set_property PACKAGE_PIN <GBTCLK0_M2C_P, FMC HPC1> [get_ports {refclk_p[1]}]
# set_property -dict {PACKAGE_PIN <pin> IOSTANDARD LVDS DIFF_TERM_ADV TERM_100} [get_ports sysref_p]
# set_property -dict {PACKAGE_PIN <pin> IOSTANDARD LVDS} [get_ports {sync_p[0]}]
# set_property -dict {PACKAGE_PIN <pin> IOSTANDARD LVDS} [get_ports {sync_p[1]}]

# SYSREF is launched by the LMK0482x together with refclk. Replace the two
# numbers with (SYSREF trace + clock-to-out skew) minus (refclk trace) for your
# board. Deterministic latency depends on this path meeting setup AND hold. If
# it can't, shift SYSREF with the LMK0482x's delay or set SYSREF_CTRL bit 0.
# set_input_delay -clock refclk0 -max <ns> [get_ports sysref_p]
# set_input_delay -clock refclk0 -min <ns> [get_ports sysref_p]

# SYNC~ is timed by the ADC's own LMFC; see docs/BRINGUP.md for the margin.
set_false_path -to [get_ports {sync_p[*] sync_n[*]}]
