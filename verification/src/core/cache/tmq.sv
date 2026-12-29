// One-entry translation miss queue and MMU response drain.
module tmq (
    input  logic                                     clk,
    input  logic                                     pte_req_fire,
    input  schema_pkg::tmq__pte_req_payload_t        pte_req_payload,
    input  logic                                     global_flush_fire,
    input  logic                                     rst_n,
    input  logic                                     authorized_store,
    input  logic                                     mmu_lsu_req_ready,
    input  logic                                     mmu_lsu_resp_vld,
    input  logic [63:0]                              mmu_lsu_resp_pte,
    input  logic [1:0]                               mmu_lsu_resp_lvl,
    input  logic                                     mmu_lsu_resp_fault,
    input  logic [4:0]                               mmu_lsu_resp_cause,
    input  logic                                     invalidation_active,
    output logic                                     pte_req_done_fire,
    output schema_pkg::e2__pte_req_done_payload_t    pte_req_done_payload,
    output logic                                     write_pte_fire,
    output schema_pkg::dtlb__write_pte_payload_t     write_pte_payload,
    output logic                                     can_accept,
    output logic                                     walk_pending,
    output logic                                     accepted_walk,
    output logic                                     lsu_mmu_req_vld,
    output logic [params_pkg::VPN_W-1:0]                              lsu_mmu_req_vpn
);
  typedef enum logic [1:0] {EMPTY = 2'd0, VALID = 2'd1, WAIT = 2'd2} phase_t;

  phase_t phase_q;
  schema_pkg::tmq__pte_req_payload_t request_q;
  logic discard_q;
  logic kill_valid;
  logic cancel_valid;
  logic request_accepted;
  logic wait_response;
  logic response_usable;
  logic response_fault;
  logic write_access;
  logic [4:0] fault_cause;

  // doc: docs/Cache/module_spec/json/tmq.json#interface#output#out_static_info#can_accept
  assign can_accept = rst_n && int'(walk_pending) < params_pkg::TMQ_DEPTH && !invalidation_active;

  // doc: docs/Cache/module_spec/json/tmq.json#interface#output#out_static_info#walk_pending
  assign walk_pending = phase_q != EMPTY;

  // doc: docs/Cache/module_spec/json/tmq.json#interface#output#out_static_info#accepted_walk
  assign accepted_walk = phase_q == WAIT;

  // doc: docs/Cache/module_spec/json/tmq.json#interface#output#out_static_info#lsu_mmu_req_vld#where#kill_valid
  // The registered request survives a flush only when its authorization
  // permits it. Configuration invalidation also expires authorized walks.
  assign kill_valid = invalidation_active ||
      (global_flush_fire && request_q.speculative && !authorized_store);

  // doc: docs/Cache/module_spec/json/tmq.json#events#cancel_valid
  assign cancel_valid = rst_n && phase_q == VALID && kill_valid;

  // doc: docs/Cache/module_spec/json/tmq.json#interface#output#out_static_info#lsu_mmu_req_vld
  assign lsu_mmu_req_vld = rst_n && phase_q == VALID && !kill_valid;

  // doc: docs/Cache/module_spec/json/tmq.json#interface#output#out_static_info#lsu_mmu_req_vpn
  assign lsu_mmu_req_vpn = request_q.vpn;

  // doc: docs/Cache/module_spec/json/tmq.json#events#pte_req_p1
  assign request_accepted = lsu_mmu_req_vld && mmu_lsu_req_ready;

  // doc: docs/Cache/module_spec/json/tmq.json#events#pte_req_done
  // The MMU may respond in the request acceptance cycle. A previously
  // accepted walk sends its completion notification even when discarded.
  assign pte_req_done_fire = rst_n && mmu_lsu_resp_vld &&
      (phase_q == WAIT || request_accepted);

  // doc: docs/Cache/module_spec/json/tmq.json#events#pte_req_done#payload#value
  assign response_usable = !discard_q && !kill_valid;
  // doc: docs/Cache/module_spec/json/tmq.json#events#pte_req_done#payload#value
  assign response_fault = response_usable && mmu_lsu_resp_fault;
  // doc: docs/Cache/module_spec/json/tmq.json#events#pte_req_done#payload#value
  assign write_access = (|request_q.req_property[6:5]) || request_q.req_property[3];

  // doc: docs/Cache/module_spec/json/tmq.json#events#pte_req_done#payload#value
  // Convert either MMU page/access fault family to the cause for the
  // original access kind. Preserve any other cause supplied by MMU.
  always_comb begin
    fault_cause = 5'd0;
    if (response_fault) begin
      case (mmu_lsu_resp_cause)
        5'd13, 5'd15: fault_cause = write_access ? 5'd15 : 5'd13;
        5'd5, 5'd7: fault_cause = write_access ? 5'd7 : 5'd5;
        default: fault_cause = mmu_lsu_resp_cause;
      endcase
    end
  end

  // doc: docs/Cache/module_spec/json/tmq.json#events#pte_req_done#payload
  assign pte_req_done_payload = '{
      self_tag: request_q.self_tag,
      epoch_bit: request_q.epoch_bit,
      usable: response_usable,
      fault: response_fault,
      cause: fault_cause
  };

  // doc: docs/Cache/module_spec/json/tmq.json#events#write_pte
  assign write_pte_fire = pte_req_done_fire && response_usable && !mmu_lsu_resp_fault;

  // doc: docs/Cache/module_spec/json/tmq.json#events#write_pte#payload
  assign write_pte_payload = '{
      vpn: request_q.vpn,
      pte: mmu_lsu_resp_pte,
      level: mmu_lsu_resp_lvl
  };

  // doc: docs/Cache/module_spec/json/tmq.json#events#wait_response
  assign wait_response = request_accepted && !pte_req_done_fire;

  // doc: docs/Cache/module_spec/json/tmq.json#data_structure_and_storage_update#state#phase_q
  // An unsent walk releases immediately on cancellation. Once accepted,
  // the slot retains the original response identity until the MMU responds.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      phase_q <= EMPTY;
    end else if (cancel_valid || pte_req_done_fire) begin
      phase_q <= EMPTY;
    end else if (pte_req_fire) begin
      phase_q <= VALID;
    end else if (wait_response) begin
      phase_q <= WAIT;
    end
  end

  // doc: docs/Cache/module_spec/json/tmq.json#data_structure_and_storage_update#header#discard_q
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      discard_q <= 1'b0;
    end else if (pte_req_done_fire || pte_req_fire) begin
      discard_q <= 1'b0;
    end else if (phase_q == WAIT && kill_valid) begin
      discard_q <= 1'b1;
    end
  end

  // doc: docs/Cache/module_spec/json/tmq.json#data_structure_and_storage_update#payload#request_q
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      request_q <= '0;
    end else if (pte_req_fire) begin
      request_q <= pte_req_payload;
    end
  end
endmodule : tmq
