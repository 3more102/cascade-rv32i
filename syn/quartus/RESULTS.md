# DE10-Standard build results

Quartus Prime 18.1.0 Lite Edition, device 5CSXFC6D6F31C6.
Regenerate with `make quartus`; this file is a copy of the summaries
Quartus wrote, kept so the numbers in the README are traceable.

> **Captured from the RV32I build, before the M extension.** The
> multiply/divide unit adds a 33×33 multiplier, so the ALM count, the
> DSP count and Fmax below are all stale for the current RTL. Re-run
> `make quartus` to refresh them.

## Fitter

```
Fitter Status : Successful - Thu Aug 13 23:54:48 2026
Quartus Prime Version : 18.1.0 Build 625 09/12/2018 SJ Lite Edition
Revision Name : cascade_de10
Top-level Entity Name : cascade_fpga_top
Family : Cyclone V
Device : 5CSXFC6D6F31C6
Timing Models : Final
Logic utilization (in ALMs) : 5,701 / 41,910 ( 14 % )
Total registers : 9650
Total pins : 11 / 499 ( 2 % )
Total virtual pins : 0
Total block memory bits : 0 / 5,662,720 ( 0 % )
Total RAM Blocks : 0 / 553 ( 0 % )
Total DSP Blocks : 0 / 112 ( 0 % )
Total HSSI RX PCSs : 0 / 9 ( 0 % )
Total HSSI PMA RX Deserializers : 0 / 9 ( 0 % )
Total HSSI TX PCSs : 0 / 9 ( 0 % )
Total HSSI PMA TX Serializers : 0 / 9 ( 0 % )
Total PLLs : 0 / 15 ( 0 % )
Total DLLs : 0 / 4 ( 0 % )
```

## Timing (worst-case corner)

```
------------------------------------------------------------
Timing Analyzer Summary
------------------------------------------------------------

Type  : Slow 1100mV 85C Model Setup 'clk_50'
Slack : 7.244
TNS   : 0.000

Type  : Slow 1100mV 85C Model Hold 'clk_50'
Slack : 0.324
TNS   : 0.000

Type  : Slow 1100mV 85C Model Recovery 'clk_50'
Slack : 14.429
```

## Fmax

```
; 78.39 MHz ; 78.39 MHz       ; clk_50     ;      ;
; 80.11 MHz ; 80.11 MHz       ; clk_50     ;      ;
```
