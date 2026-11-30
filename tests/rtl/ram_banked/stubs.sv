// behavioral stand-ins for the SRAM wrappers; output is garbage after a write, so nothing can rely on it
module ram1p1rwbe_64x128(input logic CLK, CEB, WEB, input logic [5:0] A, input logic [127:0] D, BWEB, output logic [127:0] Q);
  bit [127:0] m[64];
  always @(posedge CLK) if (!CEB) begin
    if (!WEB) begin m[A] <= (m[A] & BWEB) | (D & ~BWEB); Q <= {4{32'hDEADBEEF}}; end else Q <= m[A];
  end
endmodule
module ram1p1rwbe_64x44(input logic CLK, CEB, WEB, input logic [5:0] A, input logic [43:0] D, BWEB, output logic [43:0] Q);
  bit [43:0] m[64];
  always @(posedge CLK) if (!CEB) begin
    if (!WEB) begin m[A] <= (m[A] & BWEB) | (D & ~BWEB); Q <= 44'h5A5A5A5A5A5; end else Q <= m[A];
  end
endmodule
module ram1p1rwbe_64x22(input logic CLK, CEB, WEB, input logic [5:0] A, input logic [21:0] D, BWEB, output logic [21:0] Q);
  assign Q = '0;
endmodule
