// Decode the hart's PMP CSRs into shared physical byte intervals [base, limit).
module or_pmp_decode (
  input  or_pmp_pkg::pmp_cfg_t pmp_raw_i,
  output or_pmp_pkg::pmp_decoded_cfg_t pmp_entries_o
);
  import or_pmp_pkg::*;

  for (genvar i = 0; i < N_PMP; i++) begin : gen_entry
    logic [PMP_ADDR_W-1:0] prev_addr, napot_addr;
    logic [PMP_ADDR_W:0] addr_wide, napot_mask;
    logic [PMP_BYTE_W-1:0] napot_base;
    logic [PMP_BYTE_W:0] napot_limit;
    pmp_bound_t bounds;

    // TOR uses the preceding address CSR, regardless of that entry's mode.
    if (i == 0) begin : gen_first
      assign prev_addr = '0;
    end else begin : gen_previous
      assign prev_addr = pmp_raw_i[i - 1].addr;
    end

    assign napot_addr = pmp_addr_view(pmp_raw_i[i].addr, PMP_NAPOT);
    assign addr_wide = {1'b0, napot_addr};
    assign napot_mask = addr_wide ^ (addr_wide + (PMP_ADDR_W + 1)'(1));
    assign napot_base = {1'b0, napot_addr & ~napot_mask[PMP_ADDR_W-1:0], 2'b00};
    assign napot_limit = (PMP_BYTE_W + 1)'(napot_base) +
                         (((PMP_BYTE_W + 1)'(napot_mask) + 1'b1) << 2);

    always_comb begin
      case (pmp_raw_i[i].a)
        PMP_TOR: begin
          bounds.base  = {1'b0, pmp_addr_view(prev_addr, PMP_TOR), 2'b00};
          bounds.limit = {1'b0, pmp_addr_view(pmp_raw_i[i].addr, PMP_TOR), 2'b00};
        end
        PMP_NAPOT: begin
          bounds.base  = napot_base;
          bounds.limit = (napot_limit > {1'b0, PMP_PA_END})
                         ? PMP_PA_END : napot_limit[PMP_BYTE_W-1:0];
        end
        default: bounds = '0;
      endcase
    end

    assign pmp_entries_o[i] = '{
      bounds: bounds,
      perm: '{lock: pmp_raw_i[i].l, execute: pmp_raw_i[i].x,
              write_allow: pmp_raw_i[i].w, read_allow: pmp_raw_i[i].r}
    };
  end
endmodule
