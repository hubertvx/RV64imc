// Unit test of the xqmac execution unit alone (no pipeline): random and extreme operands, stall and flush.
//   bash tests/rtl/run_xqmac_unit.sh
module tb_xqmac;
  logic        clk = 0, reset = 1, StallM = 0, FlushM = 0, QmacE = 0;
  logic [63:0] A = 0, B = 0, C = 0, XqResultM;
  logic        QmacM;
  int          checks = 0, failed = 0;

  xqmac dut(.clk, .reset, .StallM, .FlushM, .QmacE, .A, .B, .C, .QmacM, .XqResultM);

  always #5 clk = ~clk;

  // the definition of qmac8, written independently of the hardware
  function automatic logic [63:0] ref_qmac8(input logic [63:0] acc, a, b);
    longint sum = 0;
    for (int i = 0; i < 8; i++)
      sum += longint'($signed(a[8*i +: 8])) * longint'($signed(b[8*i +: 8]));
    return acc + 64'(sum);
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
