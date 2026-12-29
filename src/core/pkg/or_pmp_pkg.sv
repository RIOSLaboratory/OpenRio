// OR_PMP：BE 统一解码 PMP CSR，取指、数据访问和页表遍历使用同一张表。
//   16 项，粒度 32 字节（G = 3），模式 OFF / TOR / NAPOT。
//   按（PA，访问字节数）做字节范围检查：编号最小、与访问范围有交集的一项说了算，
//   这一项没有完整覆盖访问范围就报异常。
`ifndef OR_PMP_PKG_SV
`define OR_PMP_PKG_SV
package or_pmp_pkg;

  localparam int N_PMP      = 16;
  localparam int PMP_ADDR_W = 38;          // CSR 保存 PA[39:2] 的全部位
  localparam int PMP_GRAIN  = 3;
  localparam int PMP_PA_W   = 56;
  localparam int PMP_BYTE_W = PMP_ADDR_W + 3; // 保留排他上界 2^40
  localparam logic [PMP_BYTE_W-1:0] PMP_PA_END = {1'b1, {(PMP_BYTE_W-1){1'b0}}};

  // a = 2'd0 为 OFF：不匹配，代码里走 default，不单独命名
  localparam logic [1:0] PMP_TOR   = 2'd1;
  localparam logic [1:0] PMP_NA4   = 2'd2;
  localparam logic [1:0] PMP_NAPOT = 2'd3;

  function automatic logic pmp_csr_exists(input logic [11:0] addr);
    return addr == 12'h3a0 || addr == 12'h3a2 ||
           (addr >= 12'h3b0 && addr < 12'h3b0 + 12'(N_PMP));
  endfunction

  function automatic logic [PMP_ADDR_W-1:0] pmp_addr_view(
      input logic [PMP_ADDR_W-1:0] raw, input logic [1:0] mode);
    if (mode == PMP_NAPOT)
      return {raw[PMP_ADDR_W-1:PMP_GRAIN-1], {(PMP_GRAIN-1){1'b1}}};
    return {raw[PMP_ADDR_W-1:PMP_GRAIN], {PMP_GRAIN{1'b0}}};
  endfunction

  // addr 是 pmpaddr 的原值
  typedef struct packed {
    logic                  l;
    logic [1:0]            a;
    logic                  x;
    logic                  w;
    logic                  r;
    logic [PMP_ADDR_W-1:0] addr;
  } pmp_ent_t;

  typedef pmp_ent_t [N_PMP-1:0] pmp_cfg_t;

  typedef struct packed {
    logic lock;
    logic execute;
    logic write_allow;
    logic read_allow;
  } pmp_perm_t;

  typedef struct packed {
    logic [PMP_BYTE_W-1:0] base;
    logic [PMP_BYTE_W-1:0] limit;
  } pmp_bound_t;

  typedef struct packed {
    pmp_bound_t bounds;
    pmp_perm_t  perm;
  } pmp_decoded_entry_t;

  typedef pmp_decoded_entry_t [N_PMP-1:0] pmp_decoded_cfg_t;

endpackage
`endif
