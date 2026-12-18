#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
compile() {
    "${IVERILOG:-iverilog}" -g2012 -s tb_uart_invalid_params "$@" \
        -o "$temp/uart" rtl/uart_tx.v tb/tb_uart_invalid_params.v
}
for parameter in BAUD=0 BAUD=-1 BAUD=13 CLK_HZ=0; do
    compile "-Ptb_uart_invalid_params.$parameter"
    if "${VVP:-vvp}" "$temp/uart" >"$temp/log" 2>&1; then
        echo "Accepted invalid UART parameter: $parameter" >&2
        exit 1
    fi
    if ! grep -q 'UART requires 0 < BAUD <= CLK_HZ' "$temp/log"; then
        cat "$temp/log" >&2
        exit 1
    fi
done
compile
"${VVP:-vvp}" "$temp/uart"
