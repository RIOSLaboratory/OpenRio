module lq (
    // doc: docs/Cache/module_spec/json/cache_top.json#responsibility_and_requirements#requirements#uarch_features#复位与在途响应
    input  logic                                               clk,

    // doc: docs/Cache/module_spec/json/lq.json#interface#input
    input  logic                                               load_p1_fire,
    input  schema_pkg::lq__load_p1_payload_t                   load_p1_payload,
    input  logic                                               lr_p1_fire,
    input  schema_pkg::lq__load_p1_payload_t                   lr_p1_payload,
    input  logic                                               amo_p1_fire,
    input  schema_pkg::lq__amo_p1_payload_t                    amo_p1_payload,
    input  logic                                               global_flush_fire,
    input  logic                                               wakeup_fire,
    input  schema_pkg::lq__wakeup_payload_t                    wakeup_payload,
    input  logic                                               capture_load_metadata_fire,
    input  schema_pkg::lq__capture_load_metadata_payload_t     capture_load_metadata_payload,
    input  logic                                               capture_lr_metadata_fire,
    input  schema_pkg::lq__capture_lr_metadata_payload_t       capture_lr_metadata_payload,
    input  logic                                               capture_amo_metadata_fire,
    input  schema_pkg::lq__capture_amo_metadata_payload_t      capture_amo_metadata_payload,
    input  logic                                               done_no_forwarding_fire,
    input  schema_pkg::lq__done_no_forwarding_payload_t        done_no_forwarding_payload,
    input  logic                                               done_with_forwarding_fire,
    input  schema_pkg::lq__done_with_forwarding_payload_t      done_with_forwarding_payload,
    input  logic                                               lr_done_fire,
    input  schema_pkg::lq__lr_done_payload_t                   lr_done_payload,
    input  logic                                               amo_read_end_fire,
    input  schema_pkg::lq__amo_read_end_payload_t              amo_read_end_payload,
    input  logic                                               read_exception_fire,
    input  schema_pkg::lq__read_exception_payload_t            read_exception_payload,
    input  logic                                               lq_reissue_fire,
    input  schema_pkg::lq__lq_reissue_payload_t                lq_reissue_payload,
    input  logic                                               lq_reissue_grant_fire,
    input  logic                                               io_grant_fire,
    input  logic                                               load_io_p2_fire,
    input  schema_pkg::lq__load_io_p2_payload_t                load_io_p2_payload,
    input  logic                                               io_complete_grant_fire,
    input  logic                                               bypass_seen_fire,
    input  logic                                               rst_n,
    input  logic [params_pkg::ISB_DEPTH-1:0]                   isb_active_mask,
    input  logic [$clog2(params_pkg::LQ_DEPTH)-1:0]            prefilter_lookup_id,
    input  logic [$clog2(params_pkg::LQ_DEPTH)-1:0]            lq_lookup_id,
    input  logic [params_pkg::ISB_DEPTH-1:0]                   isb_release_mask,

    // doc: docs/Cache/module_spec/json/lq.json#interface#output
    output logic                                               load_p5_fire,
    output logic                                               amo_p4_fire,
    output logic                                               lr_p4_fire,
    output logic                                               load_io_done_fire,
    output schema_pkg::e1__lq_reissue_t                        reissue,
    output logic                                               reissue_valid,
    output logic                                               slot_available,
    output logic [$clog2(params_pkg::LQ_DEPTH)-1:0]            tail_id,
    output logic                                               empty,
    output logic [params_pkg::LQ_DEPTH-1:0]                    active_mask,
    output logic [params_pkg::LQ_DEPTH-1:0]                    release_mask,
    output logic                                               metadata_needed,
    output logic [params_pkg::ISB_DEPTH-1:0]                   prefilter_older_isb_mask,
    output logic [params_pkg::ISB_DEPTH-1:0]                   forward_older_isb_mask,
    output logic [params_pkg::LQ_DEPTH-1:0]                    refill_live,
    output logic [params_pkg::LQ_DEPTH-1:0]                    refill_accept,
    output schema_pkg::isb__load_order_t                       load_order,
    output logic                                               io_pending_valid,
    output schema_pkg::io_request_controller__load_pending_t   io_pending,
    output logic                                               io_pending_after_done_valid,
    output schema_pkg::io_request_controller__load_pending_t   io_pending_after_done,
    output logic                                               io_candidate_valid,
    output schema_pkg::io_request_controller__load_candidate_t io_candidate,
    output logic                                               io_wait_valid,
    output logic [$clog2(params_pkg::LQ_DEPTH)-1:0]            io_wait_id,
    output logic                                               io_complete_valid,
    output schema_pkg::completion_controller__lq_candidate_t   io_complete,
    output logic                                               bypass_seen
);
  localparam int unsigned DEPTH = params_pkg::LQ_DEPTH;
  localparam int unsigned SLOT_W = $clog2(DEPTH);
  localparam int unsigned COUNT_W = $clog2(DEPTH + 1);
  typedef enum logic [2:0] {ISSUED, NOT_ISSUED, IO_WAIT, IO_RECEIVED, DONE, FAULTED} phase_t;
  typedef struct packed {
    logic [63:0] va;
    logic [3:0] self_tag;
    logic epoch_bit;
    logic [7:0] req_property;
    logic [2:0] mem_funct3;
    logic rd_is_fp;
    logic [23:0] exe_subop;
    logic [63:0] rs2_data;
    logic [$clog2(params_pkg::ISB_DEPTH)-1:0] isb_id;
  } operation_t;

  logic [SLOT_W-1:0] head_q, tail_q;
  logic [COUNT_W-1:0] count_q;
  phase_t phase_q [0:DEPTH-1];
  operation_t operation_q [0:DEPTH-1];
  logic [55:0] pa_q [0:DEPTH-1];
  logic [63:0] io_data_q [0:DEPTH-1];
  logic [DEPTH-1:0] authorized_q, pa_valid_q, is_io_q, cancelled_q, bypass_sent_q;
  logic [params_pkg::ISB_DEPTH-1:0] older_isb_q [0:DEPTH-1];

  logic alloc_fire, reclaim_head;
  operation_t new_operation;
  logic [DEPTH-1:0] finished, done_now, fault_now, cancelled_now;
  logic [DEPTH-1:0] io_pending_bits;
  logic head_active, head_authorized;
  logic [SLOT_W-1:0] oldest_io, oldest_io_after_done;
  operation_t head_operation;
  logic [55:0] head_pa;
  logic [63:0] shifted_io_data;
  logic [63:0] io_result;
  logic [3:0] io_byte_count;
  logic [7:0] unshifted_io_mask;
  logic sign_extend_io;

  // doc: docs/Cache/module_spec/json/lq.json#events#allocate_slot
  assign alloc_fire = load_p1_fire || lr_p1_fire || amo_p1_fire;

  // Select the accepted operation at the tail. AMO's extra operands are
  // preserved across the miss and replay; ordinary reads do not use them.
  // doc: docs/Cache/module_spec/json/lq.json#data_structure_and_storage_update#payload#operation_q
  always_comb begin
    new_operation.va = amo_p1_payload.va;
    new_operation.self_tag = amo_p1_payload.self_tag;
    new_operation.epoch_bit = amo_p1_payload.epoch_bit;
    new_operation.req_property = amo_p1_payload.req_property;
    new_operation.mem_funct3 = amo_p1_payload.mem_funct3;
    new_operation.rd_is_fp = amo_p1_payload.rd_is_fp;
    new_operation.exe_subop = amo_p1_payload.exe_subop;
    new_operation.rs2_data = amo_p1_fire ? amo_p1_payload.rs2_data : '0;
    new_operation.isb_id = amo_p1_fire ? amo_p1_payload.isb_id : '0;
    if (load_p1_fire) begin
      new_operation.va = load_p1_payload.va;
      new_operation.self_tag = load_p1_payload.self_tag;
      new_operation.epoch_bit = load_p1_payload.epoch_bit;
      new_operation.req_property = load_p1_payload.req_property;
      new_operation.mem_funct3 = load_p1_payload.mem_funct3;
      new_operation.rd_is_fp = load_p1_payload.rd_is_fp;
      new_operation.exe_subop = load_p1_payload.exe_subop;
    end else if (lr_p1_fire) begin
      new_operation.va = lr_p1_payload.va;
      new_operation.self_tag = lr_p1_payload.self_tag;
      new_operation.epoch_bit = lr_p1_payload.epoch_bit;
      new_operation.req_property = lr_p1_payload.req_property;
      new_operation.mem_funct3 = lr_p1_payload.mem_funct3;
      new_operation.rd_is_fp = lr_p1_payload.rd_is_fp;
      new_operation.exe_subop = lr_p1_payload.exe_subop;
    end
  end

  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#reissue
  assign head_operation = operation_q[head_q];
  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#reissue
  assign head_pa = pa_q[head_q];
  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#empty
  assign head_active = count_q != 0;
  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#reissue#value
  assign head_authorized = authorized_q[head_q] ||
      (wakeup_fire && (wakeup_payload.self_tag == head_operation.self_tag) &&
       head_active && !finished[head_q] && !cancelled_q[head_q]);

  // Completion and flush are visible to reclamation during the current
  // cycle. Only the occupied FIFO head can be reclaimed.
  // doc: docs/Cache/module_spec/json/lq.json#events#reclaim_head
  assign reclaim_head = rst_n && head_active &&
      (finished[head_q] || cancelled_now[head_q] ||
       done_now[head_q] || fault_now[head_q] || load_io_done_fire);

  for (genvar slot = 0; slot < DEPTH; slot++) begin : gen_slots
    localparam logic [SLOT_W-1:0] SLOT_ID = SLOT_W'(slot);
    logic alloc_here;
    logic capture_load_here, capture_lr_here, capture_amo_here, capture_metadata;
    logic mark_fault, mark_done, refill_notify, issue_replay, issue_io, receive_io;

    // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#active_mask
    assign active_mask[slot] = COUNT_W'((int'(SLOT_ID) + DEPTH - int'(head_q)) % DEPTH) < count_q;
    // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#release_mask
    assign release_mask[slot] = reclaim_head && (head_q == SLOT_ID);
    // doc: docs/Cache/module_spec/json/lq.json#events#allocate_slot
    assign alloc_here = alloc_fire && (tail_q == SLOT_ID);
    // doc: docs/Cache/module_spec/json/lq.json#fsm#state
    assign finished[slot] = (phase_q[slot] == DONE) || (phase_q[slot] == FAULTED);
    // doc: docs/Cache/module_spec/json/lq.json#events#reclaim_head#fire
    assign cancelled_now[slot] = cancelled_q[slot] || (global_flush_fire && !authorized_q[slot]);

    // doc: docs/Cache/module_spec/json/lq.json#events#mark_done#fire
    assign done_now[slot] =
        (done_no_forwarding_fire && (done_no_forwarding_payload.lq_id == SLOT_ID)) ||
        (done_with_forwarding_fire && (done_with_forwarding_payload.lq_id == SLOT_ID)) ||
        (lr_done_fire && (lr_done_payload.lq_id == SLOT_ID)) ||
        (amo_read_end_fire && (amo_read_end_payload.lq_id == SLOT_ID));
    // doc: docs/Cache/module_spec/json/lq.json#events#mark_fault#fire
    assign fault_now[slot] = read_exception_fire && (read_exception_payload.lq_id == SLOT_ID);
    // doc: docs/Cache/module_spec/json/lq.json#events#mark_fault
    assign mark_fault = active_mask[slot] && !finished[slot] &&
        fault_now[slot] && !release_mask[slot];
    // doc: docs/Cache/module_spec/json/lq.json#events#mark_done
    assign mark_done = active_mask[slot] && !finished[slot] &&
        done_now[slot] && !release_mask[slot];

    // doc: docs/Cache/module_spec/json/lq.json#events#refill_notify
    assign refill_notify = lq_reissue_fire && (lq_reissue_payload.lq_id == SLOT_ID);
    // doc: docs/Cache/module_spec/json/lq.json#events#issue_replay
    assign issue_replay = (load_p5_fire || amo_p4_fire || lr_p4_fire) && (head_q == SLOT_ID);
    // doc: docs/Cache/module_spec/json/lq.json#events#receive_io
    assign receive_io = load_io_p2_fire && (load_io_p2_payload.lq_id == SLOT_ID);
    // doc: docs/Cache/module_spec/json/lq.json#events#issue_io
    assign issue_io = io_grant_fire && (head_q == SLOT_ID) && !receive_io;

    // doc: docs/Cache/module_spec/json/lq.json#data_structure_and_storage_update#header#pa_valid_q
    assign capture_load_here = capture_load_metadata_fire &&
        (capture_load_metadata_payload.lq_id == SLOT_ID);
    // doc: docs/Cache/module_spec/json/lq.json#data_structure_and_storage_update#header#pa_valid_q
    assign capture_lr_here = capture_lr_metadata_fire &&
        (capture_lr_metadata_payload.lq_id == SLOT_ID);
    // doc: docs/Cache/module_spec/json/lq.json#data_structure_and_storage_update#header#pa_valid_q
    assign capture_amo_here = capture_amo_metadata_fire &&
        (capture_amo_metadata_payload.lq_id == SLOT_ID);
    // doc: docs/Cache/module_spec/json/lq.json#data_structure_and_storage_update#header#pa_valid_q
    assign capture_metadata = capture_load_here || capture_lr_here || capture_amo_here;

    // A canceled consumer is invisible to the refill even on the flush
    // cycle. A live consumer may accept a notification when E3 is recording
    // the PA on that same edge.
    // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#refill_live
    assign refill_live[slot] = active_mask[slot] && !finished[slot] && !cancelled_now[slot];
    // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#refill_accept
    assign refill_accept[slot] = refill_live[slot] && (phase_q[slot] == ISSUED) &&
        (pa_valid_q[slot] || capture_metadata);
    // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#load_order
    assign load_order[slot] = '{
        ready: !refill_live[slot], pa_valid: pa_valid_q[slot], pa: pa_q[slot]
    };
    // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_pending_valid
    assign io_pending_bits[slot] = refill_live[slot] && pa_valid_q[slot] && is_io_q[slot] &&
        ((phase_q[slot] == ISSUED) || (phase_q[slot] == IO_WAIT) ||
         (phase_q[slot] == IO_RECEIVED));

    // The occupied range determines validity, so reset clears FIFO
    // occupancy while leaving slot data uninitialized until allocation.
    // doc: docs/Cache/module_spec/json/lq.json#data_structure_and_storage_update#state#phase_q
    // doc: docs/Cache/module_spec/json/lq.json#data_structure_and_storage_update#header
    // doc: docs/Cache/module_spec/json/lq.json#data_structure_and_storage_update#payload
    always_ff @(posedge clk) begin
      if (rst_n) begin
        if (alloc_here) begin
          phase_q[slot] <= ISSUED;
          operation_q[slot] <= new_operation;
          authorized_q[slot] <= amo_p1_fire ||
              (wakeup_fire && (wakeup_payload.self_tag == new_operation.self_tag));
          pa_valid_q[slot] <= 1'b0;
          is_io_q[slot] <= 1'b0;
          cancelled_q[slot] <= 1'b0;
          older_isb_q[slot] <= isb_active_mask & ~isb_release_mask;
          bypass_sent_q[slot] <= 1'b0;
        end else if (active_mask[slot]) begin
          if (mark_fault)
            phase_q[slot] <= FAULTED;
          else if (mark_done)
            phase_q[slot] <= DONE;
          else if (refill_notify)
            phase_q[slot] <= NOT_ISSUED;
          else if (issue_replay)
            phase_q[slot] <= ISSUED;
          else if (issue_io)
            phase_q[slot] <= IO_WAIT;
          else if (receive_io)
            phase_q[slot] <= IO_RECEIVED;

          if (refill_live[slot] && wakeup_fire &&
              (wakeup_payload.self_tag == operation_q[slot].self_tag))
            authorized_q[slot] <= 1'b1;
          if (global_flush_fire && !authorized_q[slot])
            cancelled_q[slot] <= 1'b1;
          if (capture_metadata) begin
            pa_valid_q[slot] <= 1'b1;
            pa_q[slot] <= capture_load_here ? capture_load_metadata_payload.pa :
                (capture_lr_here ? capture_lr_metadata_payload.pa : capture_amo_metadata_payload.pa);
            is_io_q[slot] <= capture_load_here && capture_load_metadata_payload.is_io;
          end
          if ((older_isb_q[slot] & isb_release_mask) != 0)
            older_isb_q[slot] <= older_isb_q[slot] & ~isb_release_mask;
          // This event means BE received the head IO result.
          // An arbitration loss leaves it eligible for a later cycle.
          if (bypass_seen_fire && (head_q == SLOT_ID))
            bypass_sent_q[slot] <= 1'b1;
          if (receive_io)
            io_data_q[slot] <= load_io_p2_payload.data;
        end
      end
    end
  end

  // doc: docs/Cache/module_spec/json/lq.json#events#load_p5
  assign load_p5_fire = lq_reissue_grant_fire && head_operation.req_property[7];
  // doc: docs/Cache/module_spec/json/lq.json#events#amo_p4
  assign amo_p4_fire = lq_reissue_grant_fire && head_operation.req_property[5];
  // doc: docs/Cache/module_spec/json/lq.json#events#lr_p4
  assign lr_p4_fire = lq_reissue_grant_fire && head_operation.req_property[4];
  // doc: docs/Cache/module_spec/json/lq.json#events#load_io_done
  assign load_io_done_fire = io_complete_grant_fire;

  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#reissue
  assign reissue = '{
      lq_id: head_q, pa: head_pa, va: head_operation.va, self_tag: head_operation.self_tag,
      epoch_bit: head_operation.epoch_bit, req_property: head_operation.req_property,
      mem_funct3: head_operation.mem_funct3, rd_is_fp: head_operation.rd_is_fp,
      exe_subop: head_operation.exe_subop, rs2_data: head_operation.rs2_data,
      isb_id: head_operation.isb_id, speculative: !head_authorized
  };
  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#reissue_valid
  assign reissue_valid = rst_n && refill_live[head_q] &&
      (phase_q[head_q] == NOT_ISSUED) && pa_valid_q[head_q];
  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#slot_available
  assign slot_available = rst_n && (count_q < COUNT_W'(DEPTH));
  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#tail_id
  assign tail_id = tail_q;
  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#empty
  assign empty = !head_active;
  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#metadata_needed
  assign metadata_needed = refill_live[lq_lookup_id] && !pa_valid_q[lq_lookup_id];
  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#prefilter_older_isb_mask
  assign prefilter_older_isb_mask =
      active_mask[prefilter_lookup_id] ? older_isb_q[prefilter_lookup_id] : '0;
  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#forward_older_isb_mask
  assign forward_older_isb_mask = active_mask[lq_lookup_id] ? older_isb_q[lq_lookup_id] : '0;

  // The IO request controller considers the current oldest pending IO load
  // as well as the oldest one after an assumed head completion.
  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_pending
  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_pending_after_done
  always_comb begin
    io_pending_valid = 1'b0;
    io_pending_after_done_valid = 1'b0;
    oldest_io = '0;
    oldest_io_after_done = '0;
    for (int distance = DEPTH-1; distance >= 0; distance--) begin
      logic [SLOT_W-1:0] slot;
      slot = SLOT_W'((int'(head_q) + distance) % DEPTH);
      if (io_pending_bits[slot]) begin
        io_pending_valid = 1'b1;
        oldest_io = slot;
        if (distance != 0) begin
          io_pending_after_done_valid = 1'b1;
          oldest_io_after_done = slot;
        end
      end
    end
  end

  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_pending
  assign io_pending = io_pending_valid
      ? '{lq_id: oldest_io, older_isb_mask: older_isb_q[oldest_io]} : '0;
  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_pending_after_done
  assign io_pending_after_done = io_pending_after_done_valid
      ? '{lq_id: oldest_io_after_done, older_isb_mask: older_isb_q[oldest_io_after_done]} : '0;

  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_candidate_valid
  assign io_candidate_valid = rst_n && io_pending_bits[head_q] &&
      (phase_q[head_q] == ISSUED) && head_authorized;
  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_candidate#value
  assign io_byte_count = 4'd1 << head_operation.mem_funct3[1:0];
  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_candidate#value
  assign unshifted_io_mask = 8'((9'd1 << io_byte_count) - 9'd1);
  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_candidate
  assign io_candidate = '{lq_id: head_q, pa: head_pa,
      mask: unshifted_io_mask << head_pa[2:0]};
  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_wait_valid
  assign io_wait_valid = head_active && (phase_q[head_q] == IO_WAIT);
  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_wait_id
  assign io_wait_id = head_q;
  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_complete_valid
  assign io_complete_valid = rst_n && refill_live[head_q] && (phase_q[head_q] == IO_RECEIVED);

  // Shift the IO response to byte zero and select the specified result
  // width. FP results narrower than XLEN are NaN-boxed.
  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_complete#where
  assign shifted_io_data = io_data_q[head_q] >> {head_pa[2:0], 3'b000};
  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_complete#where#out_data
  assign sign_extend_io = !head_operation.rd_is_fp && !head_operation.mem_funct3[2];
  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_complete#where#out_data
  always_comb begin
    case (head_operation.mem_funct3[1:0])
      2'd0: io_result = {{56{head_operation.rd_is_fp || (sign_extend_io && shifted_io_data[7])}},
                        shifted_io_data[7:0]};
      2'd1: io_result = {{48{head_operation.rd_is_fp || (sign_extend_io && shifted_io_data[15])}},
                        shifted_io_data[15:0]};
      2'd2: io_result = {{32{head_operation.rd_is_fp || (sign_extend_io && shifted_io_data[31])}},
                        shifted_io_data[31:0]};
      default: io_result = shifted_io_data;
    endcase
  end

  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#io_complete
  assign io_complete = '{
      self_tag: head_operation.self_tag, epoch_bit: head_operation.epoch_bit, data: io_result
  };
  // doc: docs/Cache/module_spec/json/lq.json#interface#output#out_static_info#bypass_seen
  assign bypass_seen = bypass_sent_q[head_q];

  // doc: docs/Cache/module_spec/json/lq.json#data_structure_and_storage_update#state
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      head_q <= '0;
      tail_q <= '0;
      count_q <= '0;
    end else begin
      if (reclaim_head)
        head_q <= (head_q == SLOT_W'(DEPTH - 1)) ? '0 : head_q + 1'b1;
      if (alloc_fire)
        tail_q <= (tail_q == SLOT_W'(DEPTH - 1)) ? '0 : tail_q + 1'b1;
      count_q <= count_q + COUNT_W'(alloc_fire) - COUNT_W'(reclaim_head);
    end
  end
endmodule : lq
