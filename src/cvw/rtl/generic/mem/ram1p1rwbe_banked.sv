///////////////////////////////////////////
// ram1p1rwbe_banked.sv
//
// Purpose: cache memories deeper than 64 entries, built from the 64-entry SRAM wrappers
//          (ram1p1rwbe_64x128 for data, ram1p1rwbe_64x44 for tags). The upper address bits pick the bank.
///////////////////////////////////////////

module ram1p1rwbe_banked #(parameter DEPTH = 128, WIDTH = 128) (
  input  logic                     clk,
  input  logic                     ce,
  input  logic [$clog2(DEPTH)-1:0] addr,
  input  logic [WIDTH-1:0]         din,
  input  logic                     we,
  input  logic [(WIDTH-1)/8:0]     bwe,
  output logic [WIDTH-1:0]         dout
);
  localparam BANKS = DEPTH/64;
  localparam PW    = (WIDTH == 128) ? 128 : 44;          // width of the SRAM block used

  logic [$clog2(BANKS)-1:0] bank, bankQ;                 // bank of this access / of the last access
  logic [PW-1:0]            d, mask;
  logic [PW-1:0]            q [BANKS];
  genvar b, i;

  assign bank = addr[$clog2(DEPTH)-1:6];
  flopen #($clog2(BANKS)) BankReg(clk, ce, bank, bankQ);  // the output follows the last accessed bank

  for (i = 0; i < PW; i++) begin : bits
    if (i < WIDTH) begin : used
      assign d[i]    = din[i];
      assign mask[i] = bwe[i/8];
    end else begin : spare
      assign d[i]    = 1'b0;
      assign mask[i] = 1'b1;
    end
  end

  for (b = 0; b < BANKS; b++) begin : banks
    logic sel;
    assign sel = ce & (bank == b);                       // only the addressed bank is enabled
    if (PW == 128) begin : data
      ram1p1rwbe_64x128 sram(.CLK(clk), .CEB(~sel), .WEB(~we), .A(addr[5:0]), .D(d), .BWEB(~mask), .Q(q[b]));
    end else begin : tag
      ram1p1rwbe_64x44  sram(.CLK(clk), .CEB(~sel), .WEB(~we), .A(addr[5:0]), .D(d), .BWEB(~mask), .Q(q[b]));
    end
  end

  assign dout = q[bankQ][WIDTH-1:0];
endmodule
