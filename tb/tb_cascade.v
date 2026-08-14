//======================================================================
// tb_cascade.v -- top-level testbench for the Cascade SoC
//
// Boots a program image, runs it to its ECALL, and reports the result.
// Two independent checks run at once:
//
//   1. self-checking -- the program computes its own verdict and leaves
//      it in a0: zero means pass, anything else names the failing case
//   2. co-simulation -- every retirement is written to a commit log in
//      the same format tools/iss.py emits, so tools/cmptrace.py can
//      diff the hardware against the golden model instruction by
//      instruction
//
// Plusargs
//   +IMEM=<file>     instruction image      (required)
//   +DMEM=<file>     data image             (optional)
//   +TRACE=<file>    write the commit log
//   +VCD=<file>      dump waveforms
//   +TIMEOUT=<n>     cycle limit (default 200000)
//======================================================================
`timescale 1ns / 1ps
`default_nettype none

module tb_cascade;

    localparam integer IMEM_WORDS = 1024;
    localparam integer DMEM_WORDS = 1024;

    reg clk = 1'b0;
    reg rst_n = 1'b0;
    always #5 clk = ~clk;                       // 100 MHz

    wire        tx_valid;
    wire [7:0]  tx_data;
    wire        halt, illegal_instr;

    wire        rvfi_valid;
    wire [31:0] rvfi_pc, rvfi_insn, rvfi_rd_wdata;
    wire [4:0]  rvfi_rd;
    wire        rvfi_rd_we, rvfi_mem_we;
    wire [31:0] rvfi_mem_addr, rvfi_mem_wdata;
    wire [3:0]  rvfi_mem_wstrb;

    cascade_soc #(
        .IMEM_WORDS (IMEM_WORDS),
        .IMEM_AW    (10),
        .DMEM_WORDS (DMEM_WORDS),
        .DMEM_AW    (10)
    ) dut (
        .clk            (clk),
        .rst_n          (rst_n),
        .tx_valid       (tx_valid),
        .tx_data        (tx_data),
        .tx_busy        (1'b0),
        .halt           (halt),
        .illegal_instr  (illegal_instr),
        .rvfi_valid     (rvfi_valid),
        .rvfi_pc        (rvfi_pc),
        .rvfi_insn      (rvfi_insn),
        .rvfi_rd_we     (rvfi_rd_we),
        .rvfi_rd        (rvfi_rd),
        .rvfi_rd_wdata  (rvfi_rd_wdata),
        .rvfi_mem_we    (rvfi_mem_we),
        .rvfi_mem_addr  (rvfi_mem_addr),
        .rvfi_mem_wdata (rvfi_mem_wdata),
        .rvfi_mem_wstrb (rvfi_mem_wstrb)
    );

    //------------------------------------------------------------------
    // program load
    //
    // Done after a #1 delay so it cannot race the NOP-fill initial block
    // inside imem.v; reset is still asserted at that point.
    //------------------------------------------------------------------
    reg [1023:0] imem_file, dmem_file, trace_file, vcd_file;
    integer      timeout;
    integer      tf;

    initial begin
        if (!$value$plusargs("IMEM=%s", imem_file)) begin
            $display("FATAL: no +IMEM=<file> given");
            $finish;
        end
        if (!$value$plusargs("TIMEOUT=%d", timeout))
            timeout = 200000;

        #1;
        $readmemh(imem_file, dut.u_imem.mem);
        if ($value$plusargs("DMEM=%s", dmem_file))
            $readmemh(dmem_file, dut.u_dmem.mem);

        if ($value$plusargs("VCD=%s", vcd_file)) begin
            $dumpfile(vcd_file);
            $dumpvars(0, tb_cascade);
        end

        tf = 0;
        if ($value$plusargs("TRACE=%s", trace_file)) begin
            tf = $fopen(trace_file, "w");
            if (tf == 0) begin
                $display("FATAL: cannot open trace file");
                $finish;
            end
        end

        repeat (4) @(posedge clk);
        rst_n <= 1'b1;
    end

    //------------------------------------------------------------------
    // commit log
    //------------------------------------------------------------------
    wire [4:0]  t_rd    = rvfi_rd_we ? rvfi_rd       : 5'd0;
    wire [31:0] t_rdval = rvfi_rd_we ? rvfi_rd_wdata : 32'd0;
    wire [31:0] t_maddr = rvfi_mem_we ? rvfi_mem_addr  : 32'd0;
    wire [31:0] t_mdata = rvfi_mem_we ? rvfi_mem_wdata : 32'd0;
    wire [3:0]  t_strb  = rvfi_mem_we ? rvfi_mem_wstrb : 4'd0;

    integer retired = 0;
    integer cycles  = 0;

    // Shadow copy of a0 (x10), the register a test leaves its verdict
    // in. Tracking it from the retirement trace rather than reaching
    // into dut.u_core.u_regfile keeps the testbench working against a
    // flattened gate-level netlist, where that hierarchy no longer
    // exists.
    reg [31:0] shadow_a0 = 32'd0;
    reg [31:0] last_pc   = 32'd0;

    always @(posedge clk) begin
        if (rst_n && rvfi_valid) begin
            last_pc <= rvfi_pc;
            if (rvfi_rd_we && (rvfi_rd == 5'd10))
                shadow_a0 <= rvfi_rd_wdata;
        end
    end

    always @(posedge clk) begin
        if (rst_n) begin
            cycles <= cycles + 1;
            if (rvfi_valid) begin
                retired <= retired + 1;
                if (tf != 0)
                    $fwrite(tf, "%08h %08h %02h %08h %0d %08h %08h %0h\n",
                            rvfi_pc, rvfi_insn, t_rd, t_rdval,
                            rvfi_mem_we, t_maddr, t_mdata, t_strb);
            end
        end
    end

    //------------------------------------------------------------------
    // character output
    //------------------------------------------------------------------
    always @(posedge clk) begin
        if (rst_n && tx_valid)
            $write("%c", tx_data);
    end

    //------------------------------------------------------------------
    // verdict
    //------------------------------------------------------------------
    integer exit_code;

    task finish_run;
        begin
            if (tf != 0) $fclose(tf);
            $display("");
            $display("---- cascade ----------------------------------------");
            $display("  retired    : %0d instructions", retired);
            $display("  cycles     : %0d", cycles);
            if (retired > 0)
                $display("  CPI        : %0d.%03d",
                         cycles / retired,
                         ((cycles * 1000) / retired) % 1000);
            if (exit_code == 0)
                $display("  RESULT     : PASS");
            else
                $display("  RESULT     : FAIL (a0 = %0d)", exit_code);
            $display("-----------------------------------------------------");
            if (exit_code != 0) begin
                $display("TEST FAILED");
                $finish;
            end
            $finish;
        end
    endtask

    always @(posedge clk) begin
        if (rst_n && illegal_instr) begin
            $display("");
            $display("ERROR: illegal instruction retired at pc=%08h insn=%08h",
                     rvfi_pc, rvfi_insn);
            exit_code = 32'hDEAD;
            finish_run;
        end
    end

    always @(posedge clk) begin
        if (rst_n && halt) begin
            exit_code = shadow_a0;      // a0 carries the program's verdict
            finish_run;
        end
    end

    initial begin
        wait (rst_n === 1'b1);
        while (cycles < timeout) @(posedge clk);
        $display("");
        $display("ERROR: timeout after %0d cycles (last retired pc=%08h)",
                 cycles, last_pc);
        $display("TEST FAILED");
        $finish;
    end

endmodule

`default_nettype wire
