// OR_PMA：PMA 静态配置的公共类型与查找函数（核顶层输入，FE 取指、Cache 访存按 PA 现查）
//   N_PMA = 8 段；(PA[55:12] & mask) == (base & mask) 即落入，编号小的段优先；一段都不落入按不可访问。
`ifndef OR_PMA_PKG_SV
`define OR_PMA_PKG_SV
package or_pma_pkg;

  localparam int N_PMA     = 8;
  localparam int PMA_PPN_W = 44;           // PA[55:12]

  // attr：bit0 可访问、bit1 可缓存、bit2 可执行、bit3 可写
  typedef struct packed {
    logic w;
    logic x;
    logic c;
    logic a;
  } pma_attr_t;

  typedef struct packed {
    logic [PMA_PPN_W-1:0] base;
    logic [PMA_PPN_W-1:0] mask;
    pma_attr_t            attr;
  } pma_seg_t;

  typedef pma_seg_t [N_PMA-1:0] pma_cfg_t;

  function automatic pma_attr_t pma_lookup(input pma_cfg_t cfg, input logic [PMA_PPN_W-1:0] ppn);
    pma_attr_t r;
    logic      found;
    r     = '0;
    found = 1'b0;
    for (int i = 0; i < N_PMA; i++)
      if (!found && ((ppn & cfg[i].mask) == (cfg[i].base & cfg[i].mask))) begin
        found = 1'b1;
        r     = cfg[i].attr;
      end
    return r;
  endfunction

endpackage
`endif
