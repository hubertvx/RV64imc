// Unit test of the xqmac execution unit alone (no pipeline): qmac8 and qreq, random and extreme operands, stall
// and flush. The multiplier that qreq reuses (mul.sv) is modelled by one register holding the signed product.
//   bash tests/rtl/run_xqmac_unit.sh
module tb_xqmac;
  logic        clk = 0, reset = 1, StallM = 0, FlushM = 0, QmacE = 0, QreqE = 0;
  logic [63:0] A = 0, B = 0, C = 0, ProdM = 0, XqResultM;
  logic        QmacM, QreqM;
  int          checks = 0, failed = 0;

  xqmac dut(.clk, .reset, .StallM, .FlushM, .QmacE, .QreqE, .A, .B, .C, .ProdM, .QmacM, .QreqM, .XqResultM);

  // stands in for mul.sv: product of the sign-extended low halves, registered from Execute to Memory
  always_ff @(posedge clk)
    if (~StallM) ProdM <= 64'(longint'($signed(A[31:0])) * longint'($signed(B[31:0])));

  always #5 clk = ~clk;

  // the definition of qmac8, written independently of the hardware
  function automatic logic [63:0] ref_qmac8(input logic [63:0] acc, a, b);
    longint sum = 0;
    for (int i = 0; i < 8; i++)
      sum += longint'($signed(a[8*i +: 8])) * longint'($signed(b[8*i +: 8]));
    return acc + 64'(sum);
  endfunction

  // the definition of qreq: src/kernels/requant.c written in SystemVerilog, independently of the hardware
  function automatic logic [63:0] ref_qreq(input logic [63:0] a, b);
    longint ab = longint'($signed(a[31:0])) * longint'($signed(b[31:0]));
    longint hm, mask, rem, thr, v;
    int     e = int'(b[36:32]);
    ab += (ab >= 0) ? (64'sd1 <<< 30) : (64'sd1 - (64'sd1 <<< 30));
    hm = (ab >= 0) ? (ab >>> 31) : -((-ab) >>> 31);
    hm = longint'($signed(hm[31:0]));
    mask = (64'sd1 <<< e) - 1;
    rem = hm & mask;
    thr = (mask >>> 1) + (hm < 0 ? 1 : 0);
    v = (hm >>> e) + (rem > thr ? 1 : 0);
    if (v > 127)  v = 127;
    if (v < -128) v = -128;
    return 64'(v);
  endfunction

  task automatic check(input string what, input logic [63:0] got, want);
    checks++;
    if (got !== want) begin
      failed++;
      if (failed <= 5) $display("FAILED %s: got %h want %h", what, got, want);
    end
  endtask

  // put one operation into Execute, then look at Memory after the clock edge
  task automatic op(input logic [63:0] acc, a, b);
    @(negedge clk) QmacE = 1; A = a; B = b; C = acc;
    @(negedge clk) QmacE = 0;
    check("result", XqResultM, ref_qmac8(acc, a, b));
    check("valid", 64'(QmacM), 64'd1);
  endtask

  task automatic rq(input logic signed [31:0] acc, mult, input int e);
    logic [63:0] a, b;
    a = {$urandom, acc};                     // bits above 31 of rs1 are ignored
    b = {$urandom, mult};
    b[36:32] = 5'(e);                        // bits above 36 of rs2 are ignored
    @(negedge clk) QreqE = 1; A = a; B = b;
    @(negedge clk) QreqE = 0;
    check("qreq", XqResultM, ref_qreq(a, b));
    check("qreq valid", {62'd0, QmacM, QreqM}, 64'd1);
  endtask

  initial begin
    repeat (2) @(negedge clk);
    reset = 0;

    op(0, 0, 0);
    op(123, 0, 64'h0102030405060708);
    op(0, {8{8'h80}}, {8{8'h80}});            // -128 * -128 in all lanes = +131072
    op(0, {8{8'h80}}, {8{8'h7F}});            // -128 *  127 in all lanes = -130048
    op(0, {8{8'h7F}}, {8{8'h7F}});
    op(64'h7FFFFFFFFFFFFFFF, 1, 1);           // 64-bit wrap-around
    op(-64'd1000, 64'h0807060504030201, {8{8'h01}});
    for (int n = 0; n < 100000; n++)
      op({$urandom, $urandom}, {$urandom, $urandom}, {$urandom, $urandom});

    // qreq: ties, clamps, shift extremes, then random
    rq(3, 32'sh40000000, 0);  rq(-3, 32'sh40000000, 0);  rq(6, 32'sh40000000, 1);  rq(-6, 32'sh40000000, 1);
    rq(2000, 32'sh40000000, 0);  rq(-2000, 32'sh40000000, 0);  rq(254, 32'sh40000000, 0);  rq(-256, 32'sh40000000, 0);
    rq(1000, 32'sh40000000, 31);  rq(-1000, 32'sh40000000, 31);  rq(100, -32'sh40000000, 0);  rq(123456, 0, 3);
    for (int a = -3000; a <= 3000; a++)
      for (int e = 0; e < 16; e++)
        rq(a, 32'sd1518500250, e);
    for (int n = 0; n < 100000; n++) begin
      automatic int acc = $urandom;
      automatic int mult = $urandom | 32'h40000000;
      if (n % 2 == 1) acc = acc >>> 16;
      if (n % 7 == 0) mult = $urandom;
      rq(acc, mult & 32'h7FFFFFFF, $urandom % 32);
    end

    // stall: the value in Memory must not change while StallM is high
    op(5, {8{8'h01}}, {8{8'h01}});            // result 13
    @(negedge clk) StallM = 1; QmacE = 1; A = {8{8'h02}}; B = {8{8'h02}}; C = 100;
    repeat (3) @(negedge clk);
    check("held during stall", XqResultM, 64'd13);
    StallM = 0;
    @(negedge clk) check("loads after stall", XqResultM, 64'd132);

    // flush: a squashed instruction must not be valid in Memory
    QmacE = 1; FlushM = 1;
    @(negedge clk) check("flush clears valid", 64'(QmacM), 64'd0);
    FlushM = 0; QmacE = 0;

    $display("CHECKS: %0d", checks);
    $display("FAILED: %0d", failed);
    if (failed == 0) $display("PASS");
    else             $display("FAIL");
    $finish;
  end
endmodule
