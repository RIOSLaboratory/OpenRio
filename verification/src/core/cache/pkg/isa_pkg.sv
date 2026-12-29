// Frozen 24-bit BE operation identities consumed by the Cache.
// doc: docs/Cache/Cache_Interface.md#be_lsu_issue_pld#exe_subop
// Numeric fields use the BE encoding projection documented in
// src/core/be/pkg/exe_subop_pkg.sv.
package isa_pkg;

  // Loads from the Cache Interface frozen table.
  localparam logic [23:0] SUBOP_LB          = 24'h418000;
  localparam logic [23:0] SUBOP_LH          = 24'h419000;
  localparam logic [23:0] SUBOP_LW          = 24'h41a000;
  localparam logic [23:0] SUBOP_LD          = 24'h41b000;
  localparam logic [23:0] SUBOP_LBU         = 24'h41c000;
  localparam logic [23:0] SUBOP_LHU         = 24'h41d000;
  localparam logic [23:0] SUBOP_LWU         = 24'h41e000;
  localparam logic [23:0] SUBOP_FLW         = 24'h43a000;
  localparam logic [23:0] SUBOP_FLD         = 24'h43b000;
  localparam logic [23:0] SUBOP_C_LW        = 24'h802000;
  localparam logic [23:0] SUBOP_C_LD        = 24'h803000;
  localparam logic [23:0] SUBOP_C_FLD       = 24'h801000;
  localparam logic [23:0] SUBOP_C_LWSP      = 24'h812000;
  localparam logic [23:0] SUBOP_C_LDSP      = 24'h813000;
  localparam logic [23:0] SUBOP_C_FLDSP     = 24'h811000;
  localparam logic [23:0] SUBOP_C_LBU       = 24'h804000;
  localparam logic [23:0] SUBOP_C_LHU       = 24'h804001;
  localparam logic [23:0] SUBOP_C_LH        = 24'h804002;

  // Stores from the Cache Interface frozen table.
  localparam logic [23:0] SUBOP_SB          = 24'h518000;
  localparam logic [23:0] SUBOP_SH          = 24'h519000;
  localparam logic [23:0] SUBOP_SW          = 24'h51a000;
  localparam logic [23:0] SUBOP_SD          = 24'h51b000;
  localparam logic [23:0] SUBOP_FSW         = 24'h53a000;
  localparam logic [23:0] SUBOP_FSD         = 24'h53b000;
  localparam logic [23:0] SUBOP_C_SW        = 24'h806000;
  localparam logic [23:0] SUBOP_C_SD        = 24'h807000;
  localparam logic [23:0] SUBOP_C_FSD       = 24'h805000;
  localparam logic [23:0] SUBOP_C_SWSP      = 24'h816000;
  localparam logic [23:0] SUBOP_C_SDSP      = 24'h817000;
  localparam logic [23:0] SUBOP_C_FSDSP     = 24'h815000;
  localparam logic [23:0] SUBOP_C_SB        = 24'h804003;
  localparam logic [23:0] SUBOP_C_SH        = 24'h804004;

  // Lr / sc / amo from the Cache Interface frozen table.
  localparam logic [23:0] SUBOP_LR_W        = 24'h57a100;
  localparam logic [23:0] SUBOP_LR_D        = 24'h57b100;
  localparam logic [23:0] SUBOP_SC_W        = 24'h57a180;
  localparam logic [23:0] SUBOP_SC_D        = 24'h57b180;
  localparam logic [23:0] SUBOP_AMOSWAP_W   = 24'h57a080;
  localparam logic [23:0] SUBOP_AMOSWAP_D   = 24'h57b080;
  localparam logic [23:0] SUBOP_AMOADD_W    = 24'h57a000;
  localparam logic [23:0] SUBOP_AMOADD_D    = 24'h57b000;
  localparam logic [23:0] SUBOP_AMOXOR_W    = 24'h57a200;
  localparam logic [23:0] SUBOP_AMOXOR_D    = 24'h57b200;
  localparam logic [23:0] SUBOP_AMOAND_W    = 24'h57a600;
  localparam logic [23:0] SUBOP_AMOAND_D    = 24'h57b600;
  localparam logic [23:0] SUBOP_AMOOR_W     = 24'h57a400;
  localparam logic [23:0] SUBOP_AMOOR_D     = 24'h57b400;
  localparam logic [23:0] SUBOP_AMOMIN_W    = 24'h57a800;
  localparam logic [23:0] SUBOP_AMOMIN_D    = 24'h57b800;
  localparam logic [23:0] SUBOP_AMOMAX_W    = 24'h57aa00;
  localparam logic [23:0] SUBOP_AMOMAX_D    = 24'h57ba00;
  localparam logic [23:0] SUBOP_AMOMINU_W   = 24'h57ac00;
  localparam logic [23:0] SUBOP_AMOMINU_D   = 24'h57bc00;
  localparam logic [23:0] SUBOP_AMOMAXU_W   = 24'h57ae00;
  localparam logic [23:0] SUBOP_AMOMAXU_D   = 24'h57be00;

  // Fence from the Cache Interface frozen table.
  localparam logic [23:0] SUBOP_FENCE       = 24'h478000;
  localparam logic [23:0] SUBOP_FENCEI      = 24'h479000;
  localparam logic [23:0] SUBOP_SFENCE_VMA  = 24'h798120;

endpackage : isa_pkg
