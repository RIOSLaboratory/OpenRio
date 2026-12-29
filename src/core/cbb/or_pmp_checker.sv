// One physical memory operation. The lowest numbered overlapping entry owns it.
module or_pmp_checker #(
  parameter int unsigned N_ENTRIES = or_pmp_pkg::N_PMP
) (
  input  or_pmp_pkg::pmp_decoded_entry_t [(N_ENTRIES > 0 ? N_ENTRIES : 1)-1:0] entries_i,
  input  logic [or_pmp_pkg::PMP_PA_W-1:0] pa_i,
  input  logic [3:0] size_bytes_i,
  input  logic [1:0] priv_i,
  input  logic need_r_i, need_w_i, need_x_i,
  output logic allow_o
);
  localparam int CMP_W = or_pmp_pkg::PMP_PA_W + 1;

  always_comb begin
    logic found;
    logic [CMP_W-1:0] access_base, access_limit;
    found = 1'b0;
    access_base = CMP_W'(pa_i);
    access_limit = access_base + CMP_W'(size_bytes_i);
    allow_o = (N_ENTRIES == 0) || (priv_i == 2'd3);
    for (int i = 0; i < N_ENTRIES; i++) begin
      logic [CMP_W-1:0] region_base, region_limit;
      region_base = CMP_W'(entries_i[i].bounds.base);
      region_limit = CMP_W'(entries_i[i].bounds.limit);
      if (!found && region_base < region_limit &&
          access_base < region_limit && region_base < access_limit) begin
        found = 1'b1;
        allow_o = region_base <= access_base && access_limit <= region_limit &&
                  ((priv_i == 2'd3 && !entries_i[i].perm.lock) ||
                   ((!need_r_i || entries_i[i].perm.read_allow) &&
                    (!need_w_i || entries_i[i].perm.write_allow) &&
                    (!need_x_i || entries_i[i].perm.execute)));
      end
    end
  end
endmodule
