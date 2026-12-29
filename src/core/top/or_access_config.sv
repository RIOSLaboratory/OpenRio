module or_access_config (
  input  logic [or_pma_pkg::PMA_PPN_W-1:0] pma_base [or_pma_pkg::N_PMA],
  input  logic [or_pma_pkg::PMA_PPN_W-1:0] pma_mask [or_pma_pkg::N_PMA],
  input  logic [3:0] pma_attr [or_pma_pkg::N_PMA],
  output or_pma_pkg::pma_cfg_t cache_pma,
  output logic [fe_pkg::PMA_CFG_W-1:0] fe_pma,
  output or_pma_pkg::pma_cfg_t ptw_pma
);
  for (genvar i = 0; i < or_pma_pkg::N_PMA; i++) begin : pma
    assign ptw_pma[i] = '{base: pma_base[i], mask: pma_mask[i],
                          attr: or_pma_pkg::pma_attr_t'(pma_attr[i])};
  end
  assign cache_pma = ptw_pma;
  assign fe_pma = ptw_pma;
endmodule
