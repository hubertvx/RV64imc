///////////////////////////////////////////
// xqmac.sv
//
// Purpose: execution unit of the Xqmac instructions (RV64 only)
//
// qmac8 rd, rs1, rs2 :  rd = rd + sum_{i=0..7} int8(rs1[8i+7:8i]) * int8(rs2[8i+7:8i])
//   Execute: eight 8x8 multipliers and an adder tree.
//   Memory:  add the running sum (the old value of rd).
// qreq rd, rs1, rs2 :  rd = clamp8(round_shift(high_mul(rs1[31:0], rs2[31:0]), rs2[36:32]))
//   Execute: the 64x64 multiplier of mul.sv forms the product (operands sign-extended in mdu.sv).
//   Memory:  round, shift and clamp.  high_mul(a, b) = (a*b + 2^30) >>> 31 for both signs.
// Both results reach Writeback like the result of a mul.
///////////////////////////////////////////

module xqmac (
  input  logic        clk, reset,
  input  logic        StallM, FlushM,
  input  logic        QmacE, QreqE,        // which custom instruction is in Execute
  input  logic [63:0] A, B,                // forwarded rs1, rs2 (Execute)
  input  logic [63:0] C,                   // forwarded rd, the running sum (Execute)
  input  logic [63:0] ProdM,               // low 64 bits of the multiplier product (Memory), used by qreq
  output logic        QmacM, QreqM,        // custom instruction is in Memory
  output logic [63:0] XqResultM            // result (Memory)
);

  logic signed [15:0] PE [8];              // int8 x int8 lies in [-16256, 16384]
  logic signed [18:0] SumE, SumM;          // eight products reach +131072: 19 signed bits
  logic        [63:0] CM, QmacResM, QreqResM;
  /* verilator lint_off UNUSEDSIGNAL */
  logic        [63:0] NudgedM;             // only bits 62:31 are used
  /* verilator lint_on UNUSEDSIGNAL */
  logic        [4:0]  ShM;
  logic signed [31:0] HighM, QuotM, ValM;
  logic        [31:0] MaskM, RemM, ThreshM;
  logic        [7:0]  ClampM;
  genvar i;

  // Execute stage
  for (i = 0; i < 8; i++) begin : lane
    assign PE[i] = $signed(A[8*i +: 8]) * $signed(B[8*i +: 8]);
  end

  always_comb begin
    SumE = '0;
    for (int j = 0; j < 8; j++) SumE = SumE + 19'(PE[j]);   // the cast sign-extends
  end

  // Execute -> Memory registers
  flopenrc #(2)  KindReg(clk, reset, FlushM, ~StallM, {QmacE, QreqE}, {QmacM, QreqM});
  flopenrc #(19) SumReg (clk, reset, FlushM, ~StallM, SumE, SumM);
  flopenrc #(64) AccReg (clk, reset, FlushM, ~StallM, C, CM);
  flopenrc #(5)  ShReg  (clk, reset, FlushM, ~StallM, B[36:32], ShM);

  // Memory stage: qmac8
  assign QmacResM = CM + {{45{SumM[18]}}, SumM};

  // Memory stage: qreq. round_shift rounds ties away from zero, as in src/kernels/requant.c
  assign NudgedM = ProdM + 64'h0000_0000_4000_0000;
  assign HighM   = NudgedM[62:31];
  assign MaskM   = (32'd1 << ShM) - 32'd1;
  assign RemM    = HighM & MaskM;
  assign ThreshM = (MaskM >> 1) + {31'b0, HighM[31]};
  assign QuotM   = HighM >>> ShM;          // on its own line: an unsigned term would make >>> a logical shift
  assign ValM    = QuotM + $signed({31'b0, RemM > ThreshM});
  assign ClampM  = (ValM > 32'sd127)  ? 8'h7F :
                   (ValM < -32'sd128) ? 8'h80 : ValM[7:0];
  assign QreqResM = {{56{ClampM[7]}}, ClampM};

  assign XqResultM = QreqM ? QreqResM : QmacResM;
endmodule
