// Holds a forwarded load from E3 until E4 and BE accept its result.
module e3_e4_reg (
  input  logic                                clk,
  input  logic                                enqueue_fire,
  input  schema_pkg::e3_e4_reg__enqueue_payload_t enqueue_payload,
  input  logic                                release_fire,
  input  logic                                global_flush_fire,
  input  logic                                wakeup_fire,
  input  schema_pkg::e3_e4_reg__wakeup_payload_t wakeup_payload,
  input  logic                                bypass_seen_fire,
  input  logic                                rst_n,
  output schema_pkg::e4__payload_t             payload,
  output logic                                bypass_seen,
  output logic                                valid,
  output logic                                occupied,
  output logic                                can_accept
);

  typedef struct packed {
    logic [3:0]   self_tag;
    logic         epoch_bit;
    logic [55:0]  pa;
    logic [1:0]   lq_id;
    logic [23:0]  exe_subop;
    logic [2:0]   mem_funct3;
    logic         rd_is_fp;
    logic [511:0] line;
    logic [63:0]  forward_data;
    logic [7:0]   forward_mask;
  } load_record_t;

  load_record_t record_q;
  logic valid_q;
  logic spec_q;
  logic bypass_seen_q;
  logic drop;
  logic wakeup_current;
  logic wakeup_enqueued;

  // doc: docs/Cache/module_spec/json/e3_e4_reg.json#events#drop
  // A speculative record disappears from the consumer immediately on flush,
  // while occupied still describes the current state up to the clock edge.
  assign drop = rst_n && valid_q && global_flush_fire && spec_q;

  // doc: docs/Cache/module_spec/json/e3_e4_reg.json#data_structure_and_storage_update#header.spec_q
  assign wakeup_current = wakeup_fire && wakeup_payload.self_tag == record_q.self_tag;

  // doc: docs/Cache/module_spec/json/e3_e4_reg.json#data_structure_and_storage_update#header.spec_q
  assign wakeup_enqueued = wakeup_fire && wakeup_payload.self_tag == enqueue_payload.self_tag;

  // doc: docs/Cache/module_spec/json/e3_e4_reg.json#data_structure_and_storage_update#state.valid_q
  // doc: docs/Cache/module_spec/json/e3_e4_reg.json#data_structure_and_storage_update#header
  // doc: docs/Cache/module_spec/json/e3_e4_reg.json#events#retire
  // Capture a replacement record before retiring the current one. Updates
  // for the old record only apply on cycles without a replacement.
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      valid_q <= 1'b0;
      spec_q <= 1'b0;
      bypass_seen_q <= 1'b0;
    end else if (enqueue_fire) begin
      valid_q <= 1'b1;
      spec_q <= enqueue_payload.speculative && !wakeup_enqueued;
      bypass_seen_q <= 1'b0;
    end else if (valid_q) begin
      if (release_fire || drop)
        valid_q <= 1'b0;
      if (wakeup_current)
        spec_q <= 1'b0;
      // The completion controller pulses only when this result is sent to BE.
      if (!drop && bypass_seen_fire)
        bypass_seen_q <= 1'b1;
    end
  end

  // doc: docs/Cache/module_spec/json/e3_e4_reg.json#data_structure_and_storage_update#payload.record_q
  // Bundle bits are held through reset. Speculation is tracked in the header.
  always_ff @(posedge clk) begin
    if (rst_n && enqueue_fire) begin
      record_q <= '{
        self_tag: enqueue_payload.self_tag,
        epoch_bit: enqueue_payload.epoch_bit,
        pa: enqueue_payload.pa,
        lq_id: enqueue_payload.lq_id,
        exe_subop: enqueue_payload.exe_subop,
        mem_funct3: enqueue_payload.mem_funct3,
        rd_is_fp: enqueue_payload.rd_is_fp,
        line: enqueue_payload.line,
        forward_data: enqueue_payload.forward_data,
        forward_mask: enqueue_payload.forward_mask
      };
    end
  end

  // doc: docs/Cache/module_spec/json/e3_e4_reg.json#interface#output.out_static_info.payload
  // A wakeup qualifies this cycle's output as well as the saved header.
  assign payload = '{
    self_tag: record_q.self_tag,
    epoch_bit: record_q.epoch_bit,
    pa: record_q.pa,
    lq_id: record_q.lq_id,
    exe_subop: record_q.exe_subop,
    mem_funct3: record_q.mem_funct3,
    rd_is_fp: record_q.rd_is_fp,
    line: record_q.line,
    forward_data: record_q.forward_data,
    forward_mask: record_q.forward_mask,
    speculative: spec_q && !wakeup_current
  };

  // doc: docs/Cache/module_spec/json/e3_e4_reg.json#interface#output.out_static_info.bypass_seen
  assign bypass_seen = bypass_seen_q;

  // doc: docs/Cache/module_spec/json/e3_e4_reg.json#interface#output.out_static_info.valid
  assign valid = rst_n && valid_q && !drop;

  // doc: docs/Cache/module_spec/json/e3_e4_reg.json#interface#output.out_static_info.occupied
  assign occupied = valid_q;

  // doc: docs/Cache/module_spec/json/e3_e4_reg.json#interface#output.out_static_info.can_accept
  assign can_accept = rst_n && (!valid_q || drop || release_fire);

endmodule : e3_e4_reg
