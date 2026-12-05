// Test of the cache memories built from 64-entry SRAMs (deeper ones through ram1p1rwbe_banked, and tags narrower than
// the 44-bit SRAM) against CV-Wally's own memory model
// with random reads, writes and idle cycles.   bash tests/rtl/run_ram_banked.sh
module check #(parameter DEPTH = 128, WIDTH = 128, BYTEWRITE = 1) (input logic clk, output int checks, failed);
  logic ce, we, valid = 0;
  logic [$clog2(DEPTH)-1:0] addr;
  logic [WIDTH-1:0] din, got, want;
  logic [(WIDTH-1)/8:0] bwe;
  if (BYTEWRITE) begin : g
    ram1p1rwbe #(.USE_SRAM(1), .DEPTH(DEPTH), .WIDTH(WIDTH)) dut(.clk, .ce, .addr, .din, .we, .bwe, .dout(got));
    ram1p1rwbe #(.USE_SRAM(0), .DEPTH(DEPTH), .WIDTH(WIDTH)) ref0(.clk, .ce, .addr, .din, .we, .bwe, .dout(want));
  end else begin : g
    ram1p1rwe #(.USE_SRAM(1), .DEPTH(DEPTH), .WIDTH(WIDTH)) dut(.clk, .ce, .addr, .din, .we, .dout(got));
    ram1p1rwe #(.USE_SRAM(0), .DEPTH(DEPTH), .WIDTH(WIDTH)) ref0(.clk, .ce, .addr, .din, .we, .dout(want));
  end
  initial begin checks = 0; failed = 0; ce = 0; we = 0; end
  always @(negedge clk) begin
    if (valid) begin checks++; if (got !== want) begin failed++; end end
    // next access: mostly a few addresses in every bank, so reads hit written data
    ce = $urandom_range(0, 3) != 0;
    we = $urandom_range(0, 1);
    addr = $urandom_range(0, DEPTH/64 - 1) * 64 + $urandom_range(0, 7);
    if (WIDTH == 64) addr = $urandom_range(0, DEPTH/128 - 1) * 128 + $urandom_range(0, 15);
    din = WIDTH'({$urandom, $urandom, $urandom, $urandom});
    bwe = $urandom;
  end
  // read data is defined after a read, and stays while idle
  always @(posedge clk) if (ce) valid <= !we;
endmodule

module tb;
  logic clk = 0;
  always #5 clk = ~clk;
  int c[18], f[18];
  check #(128, 128, 1) a0(clk, c[0], f[0]);   check #(256, 128, 1) a1(clk, c[1], f[1]);   check #(512, 128, 1) a2(clk, c[2], f[2]);
  check #(128, 42, 0)  t0(clk, c[3], f[3]);   check #(256, 41, 0)  t1(clk, c[4], f[4]);   check #(512, 40, 0)  t2(clk, c[5], f[5]);
  check #(128, 128, 0) i0(clk, c[6], f[6]);   check #(256, 128, 0) i1(clk, c[7], f[7]);   check #(512, 128, 0) i2(clk, c[8], f[8]);
  check #(128, 42, 1)  u0(clk, c[9], f[9]);   check #(256, 41, 1)  u1(clk, c[10], f[10]); check #(512, 40, 1)  u2(clk, c[11], f[11]);
  // 64 entries: the 8-way tags are 43 bits
  check #(64, 43, 0)   s0(clk, c[12], f[12]); check #(64, 43, 1)   s1(clk, c[13], f[13]);
  check #(64, 44, 0)   s2(clk, c[14], f[14]); check #(64, 128, 0)  s3(clk, c[15], f[15]);
  // the scratchpad: 64-bit words, byte writes, two to a 128-bit SRAM row (8 KB and 32 KB)
  check #(1024, 64, 1) p0(clk, c[16], f[16]); check #(4096, 64, 1) p1(clk, c[17], f[17]);
  initial begin
    int checks = 0, failed = 0;
    repeat (200000) @(posedge clk);
    for (int i = 0; i < 18; i++) begin checks += c[i]; failed += f[i]; end
    $display("CHECKS: %0d  FAILED: %0d  %s", checks, failed, (failed == 0 && checks > 0) ? "PASS" : "FAIL");
    $finish;
  end
endmodule
