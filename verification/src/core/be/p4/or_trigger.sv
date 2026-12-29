// One native RV64 address trigger. CSR state changes only on retirement.
module or_trigger (
  input logic clk, rst_n, apply, enter_m, mret,
  input logic [11:0] write_addr, read_addr,
  input logic [63:0] write_data,
  input logic [1:0] priv,
  input logic delegate_breakpoint, supervisor_ie,
  output logic [63:0] read_data, address,
  output logic [2:0] enabled_access
);
  logic mte, mpte;
  logic match_m, match_s, match_u;
  logic [2:0] access_q;
  logic enabled;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      address <= '0;
      {match_m,match_s,match_u,access_q} <= '0;
      {mpte,mte} <= '0;
    end else begin
      if (apply && write_addr == 12'h7a1) begin
        // A zero write disables the trigger. Unsupported nonzero requests
        // retain the old legal configuration, following the Cards WARL policy.
        if (write_data == 0) {match_m,match_s,match_u,access_q} <= '0;
        else if (write_data[63:60] == 2 && write_data[22:21] == 0 && write_data[19:7] == 0)
          {match_m,match_s,match_u,access_q} <= {write_data[6],write_data[4:3],write_data[2:0]};
      end
      if (apply && write_addr == 12'h7a2) address <= write_data;
      if (enter_m) {mpte,mte} <= {mte,1'b0};
      else if (mret) mte <= mpte;
      else if (apply && write_addr == 12'h7a5) {mpte,mte} <= {write_data[7],write_data[3]};
    end
  end
  always_comb begin
    case (priv)
      2'd3: enabled = mte && match_m;
      2'd1: enabled = match_s && (!delegate_breakpoint || supervisor_ie);
      2'd0: enabled = match_u;
      default: enabled = 0;
    endcase
    enabled_access = enabled ? access_q : 3'b0;
    read_data = '0;
    case (read_addr)
      12'h7a1: begin
        read_data[63:60] = 4'd2;
        {read_data[6],read_data[4:3],read_data[2:0]} = {match_m,match_s,match_u,access_q};
      end
      12'h7a2: read_data = address;
      12'h7a4: read_data = 64'h4;
      12'h7a5: {read_data[7],read_data[3]} = {mpte,mte};
      default: ; // tselect is WARL zero: there is exactly one slot
    endcase
  end
endmodule
