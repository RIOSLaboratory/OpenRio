// Shared Cache payload declarations. The first source field occupies the most significant bits.
package schema_pkg;

  // Widths needed while elaborating this schema. params_pkg exports the same symbols.

  // doc: docs/Cache/module_spec/json/dpb.json#responsibility_and_requirements#configuration#parameters#DEPTH
  localparam int unsigned DPB_DEPTH = 4;

  // doc: docs/Cache/module_spec/json/isb.json#responsibility_and_requirements#configuration#parameters#DEPTH
  localparam int unsigned ISB_DEPTH = 4;

  // doc: docs/Cache/module_spec/json/cache_top.json#responsibility_and_requirements#configuration#parameters#LINE_ADDR_W
  localparam int unsigned LINE_ADDR_W = 50;

  // doc: docs/Cache/module_spec/json/l1d_control.json#responsibility_and_requirements#configuration#parameters#LINE_BYTES
  localparam int unsigned LINE_BYTES = 64;

  // doc: docs/Cache/module_spec/json/cache_top.json#responsibility_and_requirements#configuration#parameters#LINE_W
  localparam int unsigned LINE_W = 512;

  // doc: docs/Cache/module_spec/json/lq.json#responsibility_and_requirements#configuration#parameters#DEPTH
  localparam int unsigned LQ_DEPTH = 4;

  // doc: docs/Cache/module_spec/json/e3.json#responsibility_and_requirements#configuration#parameters#N_ISB
  localparam int unsigned N_ISB = 4;

  // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#responsibility_and_requirements#configuration#parameters#N_WMB
  localparam int unsigned N_WMB = 4;

  // doc: docs/Cache/module_spec/json/l1d_control.json#responsibility_and_requirements#configuration#parameters#PA_BITS
  localparam int unsigned PA_BITS = 56;

  // doc: docs/Cache/module_spec/json/completion_controller.json#responsibility_and_requirements#configuration#parameters#ROB_TAG_W
  localparam int unsigned ROB_TAG_W = 4;

  // doc: docs/Cache/module_spec/json/data_ram.json#responsibility_and_requirements#configuration#parameters#SET_COUNT
  localparam int unsigned SET_COUNT = 64;

  // doc: docs/Cache/module_spec/json/tmq.json#responsibility_and_requirements#configuration#parameters#VPN_W
  localparam int unsigned VPN_W = 27;

  // doc: docs/Cache/module_spec/json/data_ram.json#responsibility_and_requirements#configuration#parameters#WAY_COUNT
  localparam int unsigned WAY_COUNT = 4;

  // doc: docs/Cache/module_spec/json/cache_top.json#interface#input#in_static_info#be_lsu_issue_pld
  typedef struct packed {
    logic [3:0] self_tag;
    logic epoch_bit;
    logic [7:0] req_property;
    logic [23:0] exe_subop;
    logic [2:0] mem_funct3;
    logic rd_is_fp;
    logic [63:0] rs1_data;
    logic [63:0] rs2_data;
    logic imm_valid;
    logic signed [63:0] imm_data;
    logic is_store;
    logic st_br_resolve;
  } be_lsu_issue_pld_t;

  // doc: docs/Cache/module_spec/json/amo_op.json#interface#input#in_static_info#amo_input
  typedef struct packed {
    logic [55:0] pa;
    logic [511:0] line;
    logic [23:0] exe_subop;
    logic [63:0] rs2_data;
    logic [2:0] mem_funct3;
  } amo_op__amo_input_t;

  // doc: docs/Cache/module_spec/json/e3.json#interface#input#in_static_info#amo_result
  typedef struct packed {
    logic [63:0] data;
    logic [7:0] mask;
  } e3__amo_result_t;

  // doc: docs/Cache/Cache_Interface.md#lsu_be_writeback_pld
  typedef struct packed {
    logic [3:0] lsu_be_writeback_tag;
    logic [63:0] lsu_be_writeback_data;
  } lsu_be_writeback_pld_t;

  // doc: docs/Cache/Cache_Interface.md#lsu_be_bypass_pld
  typedef struct packed {
    logic [3:0] lsu_be_bypass_tag;
    logic [63:0] lsu_be_bypass_data;
  } lsu_be_bypass_pld_t;

  // doc: docs/Cache/Cache_Interface.md#lsu_be_exception_pld
  typedef struct packed {
    logic [3:0] lsu_be_exception_tag;
    logic [4:0] lsu_be_exception_cause;
    logic [63:0] lsu_be_exception_tval;
  } lsu_be_exception_pld_t;

  // doc: docs/Cache/module_spec/json/completion_controller.json#interface#input#in_static_info#e3_candidate#fields#kind
  typedef enum logic [2:0] {
    COMPLETION_KIND_LOAD = 3'd0,
    COMPLETION_KIND_AMO = 3'd1,
    COMPLETION_KIND_LR = 3'd2,
    COMPLETION_KIND_FENCE = 3'd3,
    COMPLETION_KIND_EXCEPTION = 3'd4
  } completion_kind_t;

  // doc: docs/Cache/module_spec/json/completion_controller.json#interface#input#in_static_info#e3_candidate
  typedef struct packed {
    completion_kind_t kind;
    logic [ROB_TAG_W-1:0] self_tag;
    logic epoch_bit;
    logic [63:0] data;
    logic [4:0] cause;
    logic [63:0] va;
  } completion_controller__e3_candidate_t;

  // doc: docs/Cache/module_spec/json/completion_controller.json#interface#input#in_static_info#e4_candidate
  typedef struct packed {
    logic [ROB_TAG_W-1:0] self_tag;
    logic epoch_bit;
    logic [63:0] data;
  } completion_controller__e4_candidate_t;

  // doc: docs/Cache/module_spec/json/completion_controller.json#interface#input#in_static_info#lq_candidate
  typedef struct packed {
    logic [ROB_TAG_W-1:0] self_tag;
    logic epoch_bit;
    logic [63:0] data;
  } completion_controller__lq_candidate_t;

  // doc: docs/Cache/module_spec/json/completion_controller.json#interface#input#in_static_info#isb_sc_candidate
  typedef struct packed {
    logic [ROB_TAG_W-1:0] self_tag;
    logic epoch_bit;
    logic [63:0] data;
  } completion_controller__isb_sc_candidate_t;

  // doc: docs/Cache/module_spec/json/completion_controller.json#interface#input#in_static_info#isb_store_candidate
  typedef struct packed {
    logic [ROB_TAG_W-1:0] self_tag;
    logic epoch_bit;
  } completion_controller__isb_store_candidate_t;

  // doc: docs/Cache/module_spec/json/data_ram.json#events#write_line#payload
  typedef struct packed {
    logic [$clog2(WAY_COUNT)-1:0] way;
    logic [511:0] data;
  } data_ram__write_line_payload_t;

  // doc: docs/Cache/module_spec/json/data_shape.json#interface#input#in_static_info#e3_input
  typedef struct packed {
    logic [55:0] pa;
    logic [LINE_W-1:0] line;
    logic [2:0] mem_funct3;
    logic rd_is_fp;
  } data_shape__e3_input_t;

  // doc: docs/Cache/module_spec/json/data_shape.json#interface#input#in_static_info#e4_input
  typedef struct packed {
    logic [55:0] pa;
    logic [LINE_W-1:0] line;
    logic [2:0] mem_funct3;
    logic rd_is_fp;
  } data_shape__e4_input_t;

  // doc: docs/Cache/module_spec/json/dpb.json#events#refill_read_p2#payload
  typedef struct packed {
    logic [DPB_DEPTH-1:0] slots;
    logic [LINE_W-1:0] data;
  } dpb__refill_read_p2_payload_t;

  // doc: docs/Cache/module_spec/json/dtlb.json#events#write_pte#payload
  typedef struct packed {
    logic [26:0] vpn;
    logic [63:0] pte;
    logic [1:0] level;
  } dtlb__write_pte_payload_t;

  // doc: docs/Cache/module_spec/json/dtlb.json#interface#input#in_static_info#lookup
  typedef struct packed {
    logic [63:0] va;
    logic [2:0] mem_funct3;
    logic [7:0] req_property;
  } dtlb__lookup_t;

  // doc: docs/Cache/module_spec/json/e2.json#interface#input#in_static_info#translation
  typedef struct packed {
    logic hit;
    logic miss;
    logic fault;
    logic [4:0] cause;
    logic [55:0] pa;
    logic io;
  } e2__translation_t;

  // doc: docs/Cache/module_spec/json/e1.json#interface#input#in_static_info#lq_reissue
  typedef struct packed {
    logic [1:0] lq_id;
    logic [55:0] pa;
    logic [63:0] va;
    logic [3:0] self_tag;
    logic epoch_bit;
    logic [7:0] req_property;
    logic [2:0] mem_funct3;
    logic rd_is_fp;
    logic [63:0] rs2_data;
    logic [1:0] isb_id;
    logic [23:0] exe_subop;
    logic speculative;
  } e1__lq_reissue_t;

  // doc: docs/Cache/module_spec/json/e1.json#interface#input#in_static_info#isb_candidate
  typedef struct packed {
    logic [1:0] isb_id;
    logic [55:0] pa;
    logic [3:0] self_tag;
    logic epoch_bit;
    logic [7:0] req_property;
  } e1__isb_candidate_t;

  // doc: docs/Cache/module_spec/json/lq.json#events#load_p1#payload
  typedef struct packed {
    logic [$clog2(LQ_DEPTH)-1:0] lq_id;
    logic [63:0] va;
    logic [3:0] self_tag;
    logic epoch_bit;
    logic [7:0] req_property;
    logic [2:0] mem_funct3;
    logic rd_is_fp;
    logic [23:0] exe_subop;
  } lq__load_p1_payload_t;

  // doc: docs/Cache/module_spec/json/isb.json#events#store_p1#payload
  typedef struct packed {
    logic [$clog2(ISB_DEPTH)-1:0] isb_id;
    logic [63:0] va;
    logic [3:0] self_tag;
    logic epoch_bit;
    logic [7:0] req_property;
    logic [2:0] mem_funct3;
    logic [63:0] rs2_data;
    logic st_br_resolve;
  } isb__store_p1_payload_t;

  // doc: docs/Cache/module_spec/json/lq.json#events#amo_p1#payload
  typedef struct packed {
    logic [$clog2(LQ_DEPTH)-1:0] lq_id;
    logic [63:0] va;
    logic [3:0] self_tag;
    logic epoch_bit;
    logic [7:0] req_property;
    logic [2:0] mem_funct3;
    logic rd_is_fp;
    logic [23:0] exe_subop;
    logic [1:0] isb_id;
    logic [63:0] rs2_data;
    logic st_br_resolve;
  } lq__amo_p1_payload_t;

  // doc: docs/Cache/module_spec/json/l1d_sram.json#events#read_access#payload
  typedef struct packed {
    logic [63:0] address;
  } l1d_sram__read_access_payload_t;

  // doc: docs/Cache/module_spec/json/e1_e2_reg.json#events#enqueue#payload#fields#kind
  typedef enum logic [3:0] {
    E1_E2_KIND_FIRST_FAULT = 4'd0,
    E1_E2_KIND_LOAD = 4'd1,
    E1_E2_KIND_STORE = 4'd2,
    E1_E2_KIND_AMO = 4'd3,
    E1_E2_KIND_LR = 4'd4,
    E1_E2_KIND_SC = 4'd5,
    E1_E2_KIND_FENCE = 4'd6,
    E1_E2_KIND_REISSUE_LOAD = 4'd7,
    E1_E2_KIND_REISSUE_AMO = 4'd8,
    E1_E2_KIND_REISSUE_LR = 4'd9,
    E1_E2_KIND_ISSUED_STORE = 4'd10,
    E1_E2_KIND_ISSUED_SC = 4'd11,
    E1_E2_KIND_WMB_WRITE = 4'd12
  } e1_e2_kind_t;

  // doc: docs/Cache/module_spec/json/e1_e2_reg.json#events#enqueue#payload
  typedef struct packed {
    e1_e2_kind_t kind;
    logic [3:0] self_tag;
    logic epoch_bit;
    logic [63:0] va;
    logic [55:0] pa;
    logic [1:0] lq_id;
    logic [1:0] isb_id;
    logic [7:0] req_property;
    logic [23:0] exe_subop;
    logic [2:0] mem_funct3;
    logic rd_is_fp;
    logic [63:0] rs2_data;
    logic st_br_resolve;
    logic lq_allocated;
    logic isb_allocated;
    logic speculative;
    logic [4:0] fault_cause;
    logic [511:0] line;
    logic dirty;
  } e1_e2_reg__enqueue_payload_t;

  // doc: docs/Cache/module_spec/json/e1_e2_reg.json#events#wakeup#payload
  typedef struct packed {
    logic [3:0] self_tag;
  } e1_e2_reg__wakeup_payload_t;

  // doc: docs/Cache/module_spec/json/e2.json#events#pte_req_done#payload
  typedef struct packed {
    logic [3:0] self_tag;
    logic epoch_bit;
    logic usable;
    logic fault;
    logic [4:0] cause;
  } e2__pte_req_done_payload_t;

  // doc: docs/Cache/module_spec/json/e1_e2_reg.json#interface#input#in_static_info#release_feasibility
  typedef struct packed {
    logic no_pop;
    logic pop;
    logic force_e3_pop;
  } e1_e2_reg__release_feasibility_t;

  // doc: docs/Cache/module_spec/json/e2.json#interface#input#in_static_info#payload
  typedef struct packed {
    e1_e2_kind_t kind;
    logic [3:0] self_tag;
    logic epoch_bit;
    logic [63:0] va;
    logic [55:0] pa;
    logic [1:0] lq_id;
    logic [1:0] isb_id;
    logic [7:0] req_property;
    logic [23:0] exe_subop;
    logic [2:0] mem_funct3;
    logic rd_is_fp;
    logic [63:0] rs2_data;
    logic st_br_resolve;
    logic lq_allocated;
    logic isb_allocated;
    logic speculative;
    logic [4:0] fault_cause;
    logic [511:0] line;
    logic dirty;
  } e2__payload_t;

  // doc: docs/Cache/module_spec/json/e2.json#interface#input#in_static_info#victim
  typedef struct packed {
    logic [49:0] pa_line;
    logic [511:0] data;
  } e2__victim_t;

  // doc: docs/Cache/module_spec/json/e2.json#interface#input#in_static_info#sweep_line
  typedef struct packed {
    logic [49:0] pa_line;
    logic [511:0] data;
  } e2__sweep_line_t;

  // doc: docs/Cache/module_spec/json/tmq.json#events#pte_req#payload
  typedef struct packed {
    logic [VPN_W - 1:0] vpn;
    logic [3:0] self_tag;
    logic epoch_bit;
    logic speculative;
    logic [7:0] req_property;
  } tmq__pte_req_payload_t;

  // doc: docs/Cache/module_spec/json/mshr.json#events#read_refill_req#payload
  typedef struct packed {
    logic [1:0] lq_id;
    logic [55:0] pa;
  } mshr__read_refill_req_payload_t;

  // doc: docs/Cache/module_spec/json/l1d_sram.json#events#reserve_lr#payload
  typedef struct packed {
    logic [PA_BITS-1:0] pa;
  } l1d_sram__reserve_lr_payload_t;

  // doc: docs/Cache/module_spec/json/mshr.json#events#write_refill_req#payload
  typedef struct packed {
    logic [1:0] isb_id;
    logic [55:0] pa;
  } mshr__write_refill_req_payload_t;

  // doc: docs/Cache/module_spec/json/e2_evict_reg.json#events#enqueue#payload
  typedef struct packed {
    logic [49:0] pa_line;
    logic [511:0] data;
  } e2_evict_reg__enqueue_payload_t;

  // doc: docs/Cache/module_spec/json/e2_e3_reg.json#events#enqueue#payload#fields#kind
  typedef enum logic [3:0] {
    E2_E3_KIND_FIRST_FAULT = 4'd0,
    E2_E3_KIND_LOAD = 4'd1,
    E2_E3_KIND_STORE = 4'd2,
    E2_E3_KIND_AMO = 4'd3,
    E2_E3_KIND_LR = 4'd4,
    E2_E3_KIND_SC = 4'd5,
    E2_E3_KIND_FENCE = 4'd6,
    E2_E3_KIND_REISSUE_LOAD = 4'd7,
    E2_E3_KIND_REISSUE_AMO = 4'd8,
    E2_E3_KIND_REISSUE_LR = 4'd9,
    E2_E3_KIND_ISSUED_STORE = 4'd10,
    E2_E3_KIND_ISSUED_SC = 4'd11
  } e2_e3_kind_t;

  // doc: docs/Cache/module_spec/json/e2_e3_reg.json#events#enqueue#payload
  typedef struct packed {
    e2_e3_kind_t kind;
    logic [3:0] self_tag;
    logic epoch_bit;
    logic [63:0] va;
    logic [55:0] pa;
    logic [1:0] lq_id;
    logic [1:0] isb_id;
    logic [7:0] req_property;
    logic [23:0] exe_subop;
    logic [2:0] mem_funct3;
    logic rd_is_fp;
    logic [63:0] rs2_data;
    logic st_br_resolve;
    logic lq_allocated;
    logic isb_allocated;
    logic speculative;
    logic is_io;
    logic l1d_hit;
    logic wmb_hit;
    logic [511:0] base_line;
    logic [3:0] prefilter_mask;
    logic fault;
    logic [4:0] fault_cause;
  } e2_e3_reg__enqueue_payload_t;

  // doc: docs/Cache/module_spec/json/e2_e3_reg.json#events#wakeup#payload
  typedef struct packed {
    logic [3:0] self_tag;
  } e2_e3_reg__wakeup_payload_t;

  // doc: docs/Cache/module_spec/json/e2_e3_reg.json#events#capture_forward#payload
  typedef struct packed {
    logic [63:0] data;
    logic [7:0] mask;
  } e2_e3_reg__capture_forward_payload_t;

  // doc: docs/Cache/module_spec/json/e3.json#interface#input#in_static_info#payload
  typedef struct packed {
    e2_e3_kind_t kind;
    logic [3:0] self_tag;
    logic epoch_bit;
    logic [63:0] va;
    logic [55:0] pa;
    logic [1:0] lq_id;
    logic [($clog2(N_ISB) > 0 ? $clog2(N_ISB) : 1)-1:0] isb_id;
    logic [7:0] req_property;
    logic [23:0] exe_subop;
    logic [2:0] mem_funct3;
    logic rd_is_fp;
    logic [63:0] rs2_data;
    logic st_br_resolve;
    logic is_io;
    logic l1d_hit;
    logic wmb_hit;
    logic [LINE_W-1:0] base_line;
    logic fault;
    logic [4:0] fault_cause;
    logic speculative;
    logic lq_allocated;
    logic isb_allocated;
    logic [N_ISB-1:0] prefilter_mask;
  } e3__payload_t;

  // doc: docs/Cache/module_spec/json/e3.json#interface#input#in_static_info#forward_snapshot
  typedef struct packed {
    logic [63:0] data;
    logic [7:0] mask;
  } e3__forward_snapshot_t;

  // doc: docs/Cache/module_spec/json/evict.json#interface#input#in_static_info#payload
  typedef struct packed {
    logic [LINE_ADDR_W-1:0] pa_line;
    logic [LINE_W-1:0] data;
  } evict__payload_t;

  // doc: docs/Cache/module_spec/json/e3.json#events#late_merge_release#payload
  typedef struct packed {
    logic [($clog2(N_ISB) > 0 ? $clog2(N_ISB) : 1)-1:0] isb_id;
    logic [55:0] pa;
  } e3__late_merge_release_payload_t;

  // doc: docs/Cache/module_spec/json/e3.json#interface#input#in_static_info#write_lookup
  typedef struct packed {
    logic [($clog2(N_ISB) > 0 ? $clog2(N_ISB) : 1)-1:0] isb_id;
    logic [55:0] pa;
    logic [63:0] data;
    logic [7:0] mask;
  } e3__write_lookup_t;

  // doc: docs/Cache/module_spec/json/lq.json#events#capture_load_metadata#payload
  typedef struct packed {
    logic [$clog2(LQ_DEPTH)-1:0] lq_id;
    logic [55:0] pa;
    logic is_io;
  } lq__capture_load_metadata_payload_t;

  // doc: docs/Cache/module_spec/json/isb.json#events#capture_store_metadata#payload
  typedef struct packed {
    logic [$clog2(ISB_DEPTH)-1:0] isb_id;
    logic [55:0] pa;
    logic is_io;
  } isb__capture_store_metadata_payload_t;

  // doc: docs/Cache/module_spec/json/lq.json#events#capture_amo_metadata#payload
  typedef struct packed {
    logic [$clog2(LQ_DEPTH)-1:0] lq_id;
    logic [1:0] isb_id;
    logic [55:0] pa;
  } lq__capture_amo_metadata_payload_t;

  // doc: docs/Cache/module_spec/json/lq.json#events#capture_lr_metadata#payload
  typedef struct packed {
    logic [$clog2(LQ_DEPTH)-1:0] lq_id;
    logic [55:0] pa;
  } lq__capture_lr_metadata_payload_t;

  // doc: docs/Cache/module_spec/json/e3_e4_reg.json#events#enqueue#payload
  typedef struct packed {
    logic [3:0] self_tag;
    logic epoch_bit;
    logic [55:0] pa;
    logic [1:0] lq_id;
    logic [23:0] exe_subop;
    logic [2:0] mem_funct3;
    logic rd_is_fp;
    logic [511:0] line;
    logic [63:0] forward_data;
    logic [7:0] forward_mask;
    logic speculative;
  } e3_e4_reg__enqueue_payload_t;

  // doc: docs/Cache/module_spec/json/isb.json#events#sc_p3#payload
  typedef struct packed {
    logic [$clog2(ISB_DEPTH)-1:0] isb_id;
    logic [55:0] pa;
  } isb__sc_p3_payload_t;

  // doc: docs/Cache/module_spec/json/isb.json#events#store_issue#payload
  typedef struct packed {
    logic [$clog2(ISB_DEPTH)-1:0] isb_id;
    logic [63:0] data;
    logic [7:0] mask;
  } isb__store_issue_payload_t;

  // doc: docs/Cache/module_spec/json/wmb.json#events#publish_refill_write#payload
  typedef struct packed {
    logic [1:0] isb_id;
    logic [55:0] pa;
    logic [511:0] base_line;
    logic [63:0] data;
    logic [7:0] mask;
  } wmb__publish_refill_write_payload_t;

  // doc: docs/Cache/module_spec/json/lq.json#events#done_no_forwarding#payload
  typedef struct packed {
    logic [$clog2(LQ_DEPTH)-1:0] lq_id;
  } lq__done_no_forwarding_payload_t;

  // doc: docs/Cache/module_spec/json/isb.json#events#amo_read_done#payload
  typedef struct packed {
    logic [$clog2(ISB_DEPTH)-1:0] isb_id;
  } isb__amo_read_done_payload_t;

  // doc: docs/Cache/module_spec/json/lq.json#events#amo_read_end#payload
  typedef struct packed {
    logic [$clog2(LQ_DEPTH)-1:0] lq_id;
  } lq__amo_read_end_payload_t;

  // doc: docs/Cache/module_spec/json/lq.json#events#lr_done#payload
  typedef struct packed {
    logic [$clog2(LQ_DEPTH)-1:0] lq_id;
  } lq__lr_done_payload_t;

  // doc: docs/Cache/module_spec/json/lq.json#events#read_exception#payload
  typedef struct packed {
    logic [$clog2(LQ_DEPTH)-1:0] lq_id;
  } lq__read_exception_payload_t;

  // doc: docs/Cache/module_spec/json/isb.json#events#write_exception#payload
  typedef struct packed {
    logic [$clog2(ISB_DEPTH)-1:0] isb_id;
  } isb__write_exception_payload_t;

  // doc: docs/Cache/module_spec/json/isb.json#interface#input#in_static_info#forward
  typedef struct packed {
    logic [55:0] pa;
    logic [7:0] mask;
    logic [ISB_DEPTH-1:0] prefilter_mask;
    logic [ISB_DEPTH-1:0] older_isb_mask;
  } isb__forward_t;

  // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#interface#input#in_static_info#e3_candidate
  typedef struct packed {
    logic [55:0] pa;
  } wmb_allocation_controller__e3_candidate_t;

  // doc: docs/Cache/module_spec/json/e3_e4_reg.json#events#wakeup#payload
  typedef struct packed {
    logic [3:0] self_tag;
  } e3_e4_reg__wakeup_payload_t;

  // doc: docs/Cache/module_spec/json/e4.json#interface#input#in_static_info#payload
  typedef struct packed {
    logic [3:0] self_tag;
    logic epoch_bit;
    logic [55:0] pa;
    logic [1:0] lq_id;
    logic [23:0] exe_subop;
    logic [2:0] mem_funct3;
    logic rd_is_fp;
    logic [511:0] line;
    logic [63:0] forward_data;
    logic [7:0] forward_mask;
    logic speculative;
  } e4__payload_t;

  // doc: docs/Cache/module_spec/json/lq.json#events#done_with_forwarding#payload
  typedef struct packed {
    logic [$clog2(LQ_DEPTH)-1:0] lq_id;
  } lq__done_with_forwarding_payload_t;

  // doc: docs/Cache/module_spec/json/ld_data_merge.json#interface#input#in_static_info#merge_input
  typedef struct packed {
    logic [55:0] pa;
    logic [LINE_W-1:0] line;
    logic [63:0] forward_data;
    logic [7:0] forward_mask;
  } ld_data_merge__merge_input_t;

  // doc: docs/Cache/module_spec/json/io_request_controller.json#interface#input#in_static_info#load_pending
  typedef struct packed {
    logic [1:0] lq_id;
    logic [3:0] older_isb_mask;
  } io_request_controller__load_pending_t;

  // doc: docs/Cache/module_spec/json/io_request_controller.json#interface#input#in_static_info#store_pending
  typedef struct packed {
    logic [1:0] isb_id;
  } io_request_controller__store_pending_t;

  // doc: docs/Cache/module_spec/json/io_request_controller.json#interface#input#in_static_info#load_candidate
  typedef struct packed {
    logic [1:0] lq_id;
    logic [55:0] pa;
    logic [7:0] mask;
  } io_request_controller__load_candidate_t;

  // doc: docs/Cache/module_spec/json/io_request_controller.json#interface#input#in_static_info#store_candidate
  typedef struct packed {
    logic [1:0] isb_id;
    logic [55:0] pa;
    logic [7:0] mask;
    logic [63:0] data;
  } io_request_controller__store_candidate_t;

  // doc: docs/Cache/module_spec/json/lq.json#events#load_io_p2#payload
  typedef struct packed {
    logic [$clog2(LQ_DEPTH)-1:0] lq_id;
    logic [63:0] data;
  } lq__load_io_p2_payload_t;

  // doc: docs/Cache/module_spec/json/isb.json#events#wakeup#payload
  typedef struct packed {
    logic [3:0] self_tag;
  } isb__wakeup_payload_t;

  // doc: docs/Cache/module_spec/json/isb.json#events#store_reissue#payload
  typedef struct packed {
    logic [$clog2(ISB_DEPTH)-1:0] isb_id;
  } isb__store_reissue_payload_t;

  // doc: docs/Cache/module_spec/json/isb.json#interface#input#in_static_info#load_order
  typedef struct packed {
    logic ready;
    logic pa_valid;
    logic [55:0] pa;
  } isb__load_order__entry_t;

  // doc: docs/Cache/module_spec/json/isb.json#interface#input#in_static_info#load_order
  typedef isb__load_order__entry_t [3:0] isb__load_order_t;

  // doc: docs/Cache/module_spec/json/isb.json#interface#input#in_static_info#prefilter
  typedef struct packed {
    logic [63:0] va;
    logic [ISB_DEPTH-1:0] older_isb_mask;
  } isb__prefilter_t;

  // doc: docs/Cache/module_spec/json/isb.json#interface#input#in_static_info#late_merge
  typedef struct packed {
    logic [$clog2(ISB_DEPTH)-1:0] isb_id;
    logic [55:0] pa;
  } isb__late_merge_t;

  // doc: docs/Cache/module_spec/json/wmb.json#events#store_wmb_merge#payload
  typedef struct packed {
    logic [55:0] pa;
    logic [63:0] data;
    logic [7:0] mask;
  } wmb__store_wmb_merge_payload_t;

  // doc: docs/Cache/module_spec/json/mshr.json#interface#input#in_static_info#refill_lookup
  typedef struct packed {
    logic [1:0] isb_id;
    logic [55:0] pa;
    logic [63:0] data;
    logic [7:0] mask;
  } mshr__refill_lookup_t;

  // doc: docs/Cache/module_spec/json/l1d_sram.json#events#cache_write_p1#payload
  typedef struct packed {
    logic [PA_BITS-1:0] pa;
    logic [(LINE_BYTES * 8)-1:0] data;
    logic dirty;
  } l1d_sram__cache_write_p1_payload_t;

  // doc: docs/Cache/module_spec/json/l1d_sram.json#interface#input#in_static_info#write_payload
  typedef struct packed {
    logic [(LINE_BYTES * 8)-1:0] data;
    logic dirty;
  } l1d_sram__write_payload_t;

  // doc: docs/Cache/module_spec/json/l1d_control.json#interface#input#in_static_info#read_meta
  typedef struct packed {
    logic [PA_BITS - $clog2(LINE_BYTES) - $clog2(SET_COUNT)-1:0] tag;
    logic valid;
    logic dirty;
  } l1d_control__read_meta__entry_t;

  // doc: docs/Cache/module_spec/json/l1d_control.json#interface#input#in_static_info#read_meta
  typedef l1d_control__read_meta__entry_t [WAY_COUNT-1:0] l1d_control__read_meta_t;

  // doc: docs/Cache/module_spec/json/tag_ram.json#events#write_meta#payload
  typedef struct packed {
    logic [$clog2(WAY_COUNT)-1:0] way;
    logic [(56 - 6 - $clog2(SET_COUNT))-1:0] tag;
    logic valid;
    logic dirty;
  } tag_ram__write_meta_payload_t;

  // doc: docs/Cache/module_spec/json/lq.json#events#wakeup#payload
  typedef struct packed {
    logic [3:0] self_tag;
  } lq__wakeup_payload_t;

  // doc: docs/Cache/module_spec/json/lq.json#events#lq_reissue#payload
  typedef struct packed {
    logic [$clog2(LQ_DEPTH)-1:0] lq_id;
  } lq__lq_reissue_payload_t;

  // doc: docs/Cache/module_spec/json/mshr.json#events#store_wmb_handoff#payload
  typedef struct packed {
    logic [55:0] pa;
  } mshr__store_wmb_handoff_payload_t;

  // doc: docs/Cache/module_spec/json/mshr.json#events#store_wmb_merge#payload
  typedef struct packed {
    logic [55:0] pa;
  } mshr__store_wmb_merge_payload_t;

  // doc: docs/Cache/module_spec/json/wmb.json#events#publish_refill_read#payload
  typedef struct packed {
    logic [55:0] pa;
    logic [511:0] data;
  } wmb__publish_refill_read_payload_t;

  // doc: docs/Cache/module_spec/json/mshr.json#interface#output#out_static_info#noc_req
  typedef struct packed {
    logic [1:0] id;
    logic [49:0] pa_line;
  } mshr__noc_req_t;

  // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#interface#input#in_static_info#read_candidate
  typedef struct packed {
    logic [55:0] pa;
  } wmb_allocation_controller__read_candidate_t;

  // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#interface#input#in_static_info#write_candidate
  typedef struct packed {
    logic [55:0] pa;
  } wmb_allocation_controller__write_candidate_t;

  // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#interface#input#in_static_info#allocated_lines#fields#entries
  typedef struct packed {
    logic valid;
    logic [49:0] pa_line;
  } wmb_allocation_controller__allocated_lines__entries__entry_t;

  // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#interface#input#in_static_info#allocated_lines#fields#entries
  typedef wmb_allocation_controller__allocated_lines__entries__entry_t [0:N_WMB-1] wmb_allocation_controller__allocated_lines__entries_t;

  // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#interface#input#in_static_info#allocated_lines
  typedef struct packed {
    wmb_allocation_controller__allocated_lines__entries_t entries;
  } wmb_allocation_controller__allocated_lines_t;

endpackage : schema_pkg
