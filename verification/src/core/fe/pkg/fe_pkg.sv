package fe_pkg;
  // Re-export the FE names used by the pipeline from their single public definition.
  import fe_be_interface_pkg::ISSUE_NUM;
  import fe_be_interface_pkg::EXCP_W;
  import fe_be_interface_pkg::BRT_W;
  import fe_be_interface_pkg::fe_excp_cause_t;
  import fe_be_interface_pkg::opnd_t;
  import fe_be_interface_pkg::BR_NONE;
  import fe_be_interface_pkg::BR_COND;
  import fe_be_interface_pkg::BR_JAL;
  import fe_be_interface_pkg::BR_CALL;
  import fe_be_interface_pkg::BR_RET;
  import fe_be_interface_pkg::BR_IND;
  import fe_be_interface_pkg::BR_POPPUSH;
  import fe_be_interface_pkg::BR_INDCALL;
  import fe_be_interface_pkg::fe_be_info_t;
  import fe_be_interface_pkg::fe_exception_t;
  export fe_be_interface_pkg::*;

  function automatic int idx_width(input int entries);
    return entries > 1 ? $clog2(entries) : 1;
  endfunction

  parameter int FETCH_BYTES   = 16;
  parameter int IC_LINE_BYTES = 64;
  parameter int IC_SETS       = 64;
  parameter int IC_WAYS       = 4;
  parameter int ITLB_NUM      = 16;
  parameter int N_PMA         = 8;
  parameter int BTB_SETS      = 256;
  parameter int BTB_WAYS      = 4;
  parameter int RAS_DEPTH     = 16;

  localparam int XLEN         = 64;
  localparam int PC_W         = XLEN;
  localparam int PA_W         = 56;
  localparam int VPN_W        = 27;
  localparam int PPN_W        = 44;
  localparam int FETCH_DATA_W = FETCH_BYTES * 8;
  localparam int FETCH_OFF_W  = $clog2(FETCH_BYTES);
  localparam int SLOT_NUM     = FETCH_BYTES / 2;
  localparam int SLOT_W       = idx_width(SLOT_NUM);
  localparam int SLOT_COUNT_W = $clog2(SLOT_NUM + 1);
  localparam int IC_LINE_W    = IC_LINE_BYTES * 8;
  localparam int IC_OFF_W     = $clog2(IC_LINE_BYTES);
  localparam int IC_IDX_W     = idx_width(IC_SETS);
  localparam int IC_TAG_LOW   = IC_OFF_W + $clog2(IC_SETS);
  localparam int IC_TAG_W     = PA_W - IC_TAG_LOW;
  localparam int IC_WAY_W     = idx_width(IC_WAYS);
  localparam int NOC_ADDR_W   = PA_W - IC_OFF_W;
  localparam int MSHR_ENTRIES = 1;
  localparam int NOC_INFLIGHT = 1;
  localparam int NOC_ID_W     = idx_width(NOC_INFLIGHT);
  localparam int PTW_INFLIGHT = 1;
  localparam int IO_INFLIGHT  = 1;
  localparam int IO_DATA_W    = 64;
  localparam int IO_BEAT_BYTES = IO_DATA_W / 8;
  localparam int IO_OFF_W     = $clog2(IO_BEAT_BYTES);
  localparam int IO_BEATS     = FETCH_BYTES / IO_BEAT_BYTES;
  localparam int BTB_IDX_W    = idx_width(BTB_SETS);
  localparam int BTB_TAG_LOW  = FETCH_OFF_W + $clog2(BTB_SETS);
  localparam int BTB_TAG_W    = PC_W - BTB_TAG_LOW;
  localparam int BTB_WAY_W    = idx_width(BTB_WAYS);
  localparam int CTR_W        = 2;
  localparam int BPF_DEPTH    = 16;
  localparam int BPF_HOLD_DEPTH = 4;
  localparam int IB_DEPTH     = 16;
  localparam int IB_COUNT_W   = $clog2(IB_DEPTH + 1);
  localparam int ISSUE_W      = ISSUE_NUM;
  localparam int PRIV_W       = 2;
  localparam int PGSZ_W       = 2;
  localparam int MMU_CAUSE_W  = 4;
  localparam int IMM_W        = 21;

  localparam logic [EXCP_W-1:0] EXC_IAF = 4'd1;
  localparam logic [EXCP_W-1:0] EXC_IPF = 4'd12;
  localparam logic [31:0] NOP = 32'h0000_0013;

  localparam logic [PRIV_W-1:0] PRIV_U = 2'd0;
  localparam logic [PRIV_W-1:0] PRIV_S = 2'd1;
  localparam logic [PRIV_W-1:0] PRIV_M = 2'd3;

  localparam logic [PGSZ_W-1:0] PG_4K = 2'd0;
  localparam logic [PGSZ_W-1:0] PG_2M = 2'd1;
  localparam logic [PGSZ_W-1:0] PG_1G = 2'd2;

  localparam logic [1:0] RAS_NONE    = 2'd0;
  localparam logic [1:0] RAS_PUSH    = 2'd1;
  localparam logic [1:0] RAS_POP     = 2'd2;
  localparam logic [1:0] RAS_POPPUSH = 2'd3;

  localparam logic UPD_TRAIN = 1'b0;
  localparam logic UPD_INVAL = 1'b1;
  localparam logic [CTR_W-1:0] CTR_WT = 2'd2;

  // Packed fields run from MSB to LSB. Entry zero occupies the vector's low bits.
  typedef struct packed {
    logic [PPN_W-1:0] base_ppn;
    logic [PPN_W-1:0] mask_ppn;
    logic             write_allow;
    logic             execute;
    logic             cacheable;
    logic             access_allow;
  } pma_entry_t;

  localparam int PMA_ENTRY_W = $bits(pma_entry_t);
  localparam int PMA_CFG_W   = N_PMA * PMA_ENTRY_W;

  typedef struct packed {
    logic                 valid;
    logic [BTB_TAG_W-1:0] tag;
    logic [SLOT_W-1:0]    slot;
    logic [BRT_W-1:0]     br_type;
    logic [CTR_W-1:0]     ctr;
    logic [PC_W-1:0]      target;
  } btb_way_t;

  typedef struct packed {
    logic [BTB_WAYS-1:0]             hit;
    logic [BTB_WAYS-1:0][SLOT_W-1:0] slot;
    logic [BTB_WAYS-1:0][CTR_W-1:0]  ctr;
    logic                           taken;
    logic [SLOT_W-1:0]              taken_slot;
    logic [PC_W-1:0]                target;
  } btb_pred_t;

  typedef struct packed {
    logic                           kind;
    logic [PC_W-1:0]                pc;
    logic                           taken;
    logic [PC_W-1:0]                target;
    logic [BRT_W-1:0]               br_type;
    logic [BTB_WAYS-1:0]             way_mask;
    logic [BTB_WAYS-1:0][SLOT_W-1:0] way_slot;
  } btb_upd_t;

  typedef struct packed {
    logic [PC_W-1:0]  pc;
    logic             taken;
    logic [PC_W-1:0]  target;
    logic [BRT_W-1:0] br_type;
    logic             is_rvc;
    logic             is_call;
    logic             is_ret;
  } cmt_t;

  typedef struct packed {
    logic [PC_W-1:0]                pc;
    logic [BTB_WAYS-1:0]             way_mask;
    logic [BTB_WAYS-1:0][SLOT_W-1:0] way_slot;
  } chk_inval_t;

  typedef struct packed {
    logic              hit;
    logic [CTR_W-1:0]  ctr;
    logic              target_fixed;
    logic              is_cross;
  } bpf_entry_t;

  typedef fe_be_info_t fe_ib_payload_t;
  typedef fe_exception_t fe_ib_exception_t;

  typedef struct packed {
    fe_ib_payload_t   payload;
    fe_ib_exception_t exception;
  } fe_ib_entry_t;

  typedef struct packed {
    logic [VPN_W-1:0] vpn;
    logic [PPN_W-1:0] ppn;
    logic [PGSZ_W-1:0] pgsz;
    logic perm_x, perm_u, perm_a;
  } itlb_entry_t;

  typedef struct packed {
    logic [PPN_W-1:0]       ppn;
    logic [PGSZ_W-1:0]      pgsz;
    logic                  perm_x, perm_u, perm_a;
    logic                  excp_vld;
    logic [MMU_CAUSE_W-1:0] excp_cause;
  } mmu_resp_t;

  typedef struct packed {
    logic [NOC_ADDR_W-1:0] line_addr;
    logic [IC_IDX_W-1:0]   set_idx;
    logic [IC_WAY_W-1:0]   way;
  } mshr_payload_t;

  typedef struct packed {
    logic [IC_IDX_W-1:0]  set_idx;
    logic [IC_WAY_W-1:0]  way;
    logic [IC_TAG_W-1:0]  tag;
    logic [IC_LINE_W-1:0] data;
  } mshr_refill_t;

  typedef struct packed {
    logic waiting, retry, ready, error;
  } s1_status_t;

  typedef struct packed {
    logic [PC_W-1:0]         pc;
    logic [FETCH_DATA_W-1:0] data;
    logic                    excp_vld;
    logic [EXCP_W-1:0]       excp_cause;
  } fetch_line_t;

  typedef struct packed {
    logic [SLOT_NUM-1:0]              start;
    logic [SLOT_NUM-1:0][BRT_W-1:0]   br_type;
    logic [SLOT_NUM-1:0][IMM_W-1:0]   imm;
    logic                            is_cross;
    logic                            tail_incomplete;
    logic [SLOT_COUNT_W-1:0]          n, m;
  } predecode_t;

  typedef struct packed {
    logic [SLOT_NUM-1:0][31:0] inst32, inst_raw;
    logic [SLOT_NUM-1:0]       is_rvc, rvc_ill;
    opnd_t [SLOT_NUM-1:0]      opnd;
  } expanded_line_t;

  typedef struct packed {
    logic [PC_W-1:0]   pc;
    logic              excp_vld;
    logic [EXCP_W-1:0] excp_cause;
    predecode_t        decoded;
    expanded_line_t    expanded;
    btb_pred_t         pred;
  } s3_line_t;

  function automatic logic trainable(input logic [BRT_W-1:0] br_type);
    return br_type == BR_COND || br_type == BR_IND || br_type == BR_INDCALL;
  endfunction

  function automatic logic [PC_W-1:0] pc_encode(input logic [XLEN-1:0] pc);
    return pc;
  endfunction

  function automatic logic [XLEN-1:0] pc_expand(input logic [PC_W-1:0] pc);
    return pc;
  endfunction

  function automatic logic [PC_W-1:0] fetch_base(input logic [PC_W-1:0] pc);
    return {pc[PC_W-1:FETCH_OFF_W], {FETCH_OFF_W{1'b0}}};
  endfunction
endpackage
