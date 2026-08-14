# =====================================================================
# Timing constraints for the DE10-Standard build.
#
# One real clock domain. The push-button reset and the LED/UART pins are
# asynchronous to it and are cut, so the only paths TimeQuest reports
# are the ones inside the pipeline -- which is what the Fmax number in
# the README is measuring.
# =====================================================================

create_clock -name clk_50 -period 20.000 [get_ports {clk}]

derive_clock_uncertainty

# The reset is synchronised inside cascade_fpga_top; the button itself
# has no timing relationship to the clock.
set_false_path -from [get_ports {rst_n}]

# Output pins drive LEDs and a 115200-baud line: no setup/hold to meet.
set_false_path -to [get_ports {led[*]}]
set_false_path -to [get_ports {uart_tx}]
