// Platform PMA mirrors the RAM intervals in dpi/rivai_0x80000000_1core_rom.yaml.
  schema_pkg::pma_t [params_pkg::N_PMA-1:0] dc_pma;
  function automatic schema_pkg::pma_t ram_region(input logic [55:0] base, input logic [55:0] size);
    schema_pkg::pma_t r;
    r = '{base:base[55:12],mask:~(size[55:12]-44'd1),w:1'b1,x:1'b1,c:1'b1,a:1'b1};
    return r;
  endfunction
  always_comb begin
    // Unused records match only an inaccessible physical page, never RAM.
    for (int i=0;i<params_pkg::N_PMA;i++)
      dc_pma[i] = '{base:44'hfffffffffff,mask:44'hfffffffffff,w:1'b0,x:1'b0,c:1'b0,a:1'b0};
    dc_pma[0] = ram_region(56'h80000000,56'h20000000);
    dc_pma[1] = ram_region(56'h0,56'h20000000);
    dc_pma[2] = ram_region(56'h20000000,56'h1000);
    dc_pma[3] = ram_region(56'h100000000,56'h10000000);
    dc_pma[4] = ram_region(56'h700000000,56'h20000000);
    // Cover [0x110100000,0x120100000) exactly using priority to exclude
    // the first 1 MiB of the larger aligned window.
    dc_pma[5] = ram_region(56'h110000000,56'h100000);
    dc_pma[5].a = 1'b0; dc_pma[5].w = 1'b0; dc_pma[5].x = 1'b0;
    dc_pma[6] = ram_region(56'h110000000,56'h10000000);
    dc_pma[7] = ram_region(56'h120000000,56'h100000);
  end
