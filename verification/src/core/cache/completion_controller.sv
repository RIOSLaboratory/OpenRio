// Arbitrates BE writeback, bypass, ROB-only completion, and independent exceptions.
module completion_controller (
  input  logic                                                    rst_n,
  input  logic                                                    be_lsu_writeback_ready,
  input  logic                                                    e3_valid,
  input  schema_pkg::completion_controller__e3_candidate_t        e3_candidate,
  input  logic                                                    e3_bypass_seen,
  input  logic                                                    e4_valid,
  input  schema_pkg::completion_controller__e4_candidate_t        e4_candidate,
  input  logic                                                    e4_bypass_seen,
  input  logic                                                    lq_valid,
  input  schema_pkg::completion_controller__lq_candidate_t        lq_candidate,
  input  logic                                                    lq_bypass_seen,
  input  logic                                                    isb_sc_valid,
  input  schema_pkg::completion_controller__isb_sc_candidate_t    isb_sc_candidate,
  input  logic                                                    isb_sc_bypass_seen,
  input  logic                                                    isb_store_valid,
  input  schema_pkg::completion_controller__isb_store_candidate_t isb_store_candidate,
  output logic                                                    e3_load_accept_fire,
  output logic                                                    e3_amo_accept_fire,
  output logic                                                    e3_lr_accept_fire,
  output logic                                                    e3_fence_accept_fire,
  output logic                                                    e3_exception_accept_fire,
  output logic                                                    e4_accept_fire,
  output logic                                                    lq_accept_fire,
  output logic                                                    isb_sc_accept_fire,
  output logic                                                    isb_store_accept_fire,
  output logic                                                    e3_bypass_seen_fire,
  output logic                                                    e4_bypass_seen_fire,
  output logic                                                    lq_bypass_seen_fire,
  output logic                                                    isb_sc_bypass_seen_fire,
  output logic                                                    lsu_be_writeback_valid,
  output schema_pkg::lsu_be_writeback_pld_t                       lsu_be_writeback_pld,
  output logic                                                    lsu_be_bypass_valid,
  output schema_pkg::lsu_be_bypass_pld_t                          lsu_be_bypass_pld,
  output logic                                                    lsu_be_rob_done_valid,
  output logic [3:0]                                              lsu_be_rob_done_tag,
  output logic                                                    lsu_be_exception_valid,
  output schema_pkg::lsu_be_exception_pld_t                       lsu_be_exception_pld
);

  import schema_pkg::*;

  localparam int SOURCE_COUNT = 3;
  localparam int E3_SOURCE = 0;
  localparam int E4_SOURCE = 1;
  localparam int LQ_SOURCE = 2;
  localparam int AGE_W = params_pkg::AGE_W;

  // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output#out_static_info#lsu_be_writeback_valid#where#age_modulus
  localparam int unsigned AGE_MODULUS = 2 ** AGE_W;
  localparam logic [AGE_W-1:0] AGE_HALF_RANGE = AGE_W'(AGE_MODULUS / 2);

  logic [SOURCE_COUNT-1:0] read_valid;
  logic [SOURCE_COUNT-1:0] read_fresh;
  logic [SOURCE_COUNT-1:0] writeback_winner;
  logic [SOURCE_COUNT-1:0] bypass_winner;
  logic [AGE_W-1:0] age [SOURCE_COUNT];
  logic sc_read;
  logic sc_fresh;
  logic sc_writeback_winner;
  logic sc_bypass_winner;
  logic writeback_accepted;
  logic fence_valid;
  logic store_valid;
  logic [AGE_W-1:0] fence_to_store;
  logic fence_older;

  // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output.out_static_info.lsu_be_exception_valid
  assign lsu_be_exception_valid = rst_n && e3_valid && e3_candidate.kind == COMPLETION_KIND_EXCEPTION;

  // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output.out_static_info.lsu_be_exception_pld
  assign lsu_be_exception_pld = lsu_be_exception_valid
      ? '{lsu_be_exception_tag: e3_candidate.self_tag,
          lsu_be_exception_cause: e3_candidate.cause,
          lsu_be_exception_tval: e3_candidate.va}
      : '0;

  // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output.out_static_info.lsu_be_writeback_valid.where
  // Exceptions suppress competing outputs for that tag. An ordinary result
  // for a different tag remains eligible in the same cycle.
  always_comb begin
    age[E3_SOURCE] = {e3_candidate.epoch_bit, e3_candidate.self_tag};
    age[E4_SOURCE] = {e4_candidate.epoch_bit, e4_candidate.self_tag};
    age[LQ_SOURCE] = {lq_candidate.epoch_bit, lq_candidate.self_tag};
    read_valid[E3_SOURCE] = rst_n && e3_valid
        && (e3_candidate.kind inside {COMPLETION_KIND_LOAD, COMPLETION_KIND_AMO, COMPLETION_KIND_LR});
    read_valid[E4_SOURCE] = rst_n && e4_valid
        && (!lsu_be_exception_valid || e4_candidate.self_tag != e3_candidate.self_tag);
    read_valid[LQ_SOURCE] = rst_n && lq_valid
        && (!lsu_be_exception_valid || lq_candidate.self_tag != e3_candidate.self_tag);
    sc_read = rst_n && isb_sc_valid
        && (!lsu_be_exception_valid || isb_sc_candidate.self_tag != e3_candidate.self_tag);
  end

  // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output.out_static_info.lsu_be_bypass_valid.where
  // A ready result remains eligible until BE receives it on the bypass port.
  assign read_fresh = read_valid & ~{lq_bypass_seen, e4_bypass_seen, e3_bypass_seen};

  // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output.out_static_info.lsu_be_bypass_valid.where
  assign sc_fresh = sc_read && !isb_sc_bypass_seen;

  for (genvar source = 0; source < SOURCE_COUNT; source++) begin : gen_candidate
    logic [SOURCE_COUNT-1:0] beats_writeback;
    logic [SOURCE_COUNT-1:0] beats_bypass;
    for (genvar other = 0; other < SOURCE_COUNT; other++) begin : gen_compare
      if (source == other) begin : gen_self
        // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output.out_static_info.lsu_be_writeback_valid.where.winner
        assign beats_writeback[other] = 1'b1;
        // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output.out_static_info.lsu_be_bypass_valid.where.ordinary_bypass_winner
        assign beats_bypass[other] = 1'b1;
      end else begin : gen_other
        logic [AGE_W-1:0] distance;
        logic older;

        // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output.out_static_info.lsu_be_writeback_valid.where.older
        // Truncating the subtraction implements the age modulus. A nonzero
        // distance below half the modulus places the other tag later.
        assign distance = age[other] - age[source];

        // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output.out_static_info.lsu_be_writeback_valid.where.older
        assign older = distance != '0 && distance < AGE_HALF_RANGE;

        // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output.out_static_info.lsu_be_writeback_valid.where.winner
        assign beats_writeback[other] = !read_valid[other] || older;

        // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output.out_static_info.lsu_be_bypass_valid.where.ordinary_bypass_winner
        assign beats_bypass[other] = !read_fresh[other] || older;
      end
    end

    // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output.out_static_info.lsu_be_writeback_valid.where.winner
    assign writeback_winner[source] = read_valid[source] && (&beats_writeback);

    // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output.out_static_info.lsu_be_bypass_valid.where.ordinary_bypass_winner
    assign bypass_winner[source] = read_fresh[source] && (&beats_bypass);
  end

  // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output.out_static_info.lsu_be_writeback_valid.where.read_winner
  // SC serializes younger issue and follows any ordinary result still present.
  assign sc_writeback_winner = !(|writeback_winner) && sc_read;

  // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output.out_static_info.lsu_be_bypass_valid.where.bypass_winner
  assign sc_bypass_winner = !(|bypass_winner) && sc_fresh;

  // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output.out_static_info.lsu_be_writeback_valid
  assign lsu_be_writeback_valid = (|writeback_winner) || sc_writeback_winner;

  // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output.out_static_info.lsu_be_writeback_pld
  always_comb begin
    if (writeback_winner[E3_SOURCE])
      lsu_be_writeback_pld = '{lsu_be_writeback_tag:e3_candidate.self_tag,
                               lsu_be_writeback_data:e3_candidate.data};
    else if (writeback_winner[E4_SOURCE])
      lsu_be_writeback_pld = '{lsu_be_writeback_tag:e4_candidate.self_tag,
                               lsu_be_writeback_data:e4_candidate.data};
    else if (writeback_winner[LQ_SOURCE])
      lsu_be_writeback_pld = '{lsu_be_writeback_tag:lq_candidate.self_tag,
                               lsu_be_writeback_data:lq_candidate.data};
    else if (sc_writeback_winner)
      lsu_be_writeback_pld = '{lsu_be_writeback_tag:isb_sc_candidate.self_tag,
                               lsu_be_writeback_data:isb_sc_candidate.data};
    else
      lsu_be_writeback_pld = '0;
  end

  // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output.out_static_info.lsu_be_bypass_valid
  assign lsu_be_bypass_valid = (|bypass_winner) || sc_bypass_winner;

  // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output.out_static_info.lsu_be_bypass_pld
  always_comb begin
    if (bypass_winner[E3_SOURCE])
      lsu_be_bypass_pld = '{lsu_be_bypass_tag:e3_candidate.self_tag,
                            lsu_be_bypass_data:e3_candidate.data};
    else if (bypass_winner[E4_SOURCE])
      lsu_be_bypass_pld = '{lsu_be_bypass_tag:e4_candidate.self_tag,
                            lsu_be_bypass_data:e4_candidate.data};
    else if (bypass_winner[LQ_SOURCE])
      lsu_be_bypass_pld = '{lsu_be_bypass_tag:lq_candidate.self_tag,
                            lsu_be_bypass_data:lq_candidate.data};
    else if (sc_bypass_winner)
      lsu_be_bypass_pld = '{lsu_be_bypass_tag:isb_sc_candidate.self_tag,
                            lsu_be_bypass_data:isb_sc_candidate.data};
    else
      lsu_be_bypass_pld = '0;
  end

  // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output.out_static_info.lsu_be_rob_done_valid.where
  always_comb begin
    fence_valid = rst_n && e3_valid && e3_candidate.kind == COMPLETION_KIND_FENCE;
    store_valid = rst_n && isb_store_valid
        && (!lsu_be_exception_valid || isb_store_candidate.self_tag != e3_candidate.self_tag);
    fence_to_store = {isb_store_candidate.epoch_bit, isb_store_candidate.self_tag} - age[E3_SOURCE];
    fence_older = fence_to_store != '0 && fence_to_store < AGE_HALF_RANGE;
  end

  // doc: docs/Cache/module_spec/json/completion_controller.json#events#e3_fence_accept
  // An ordinary read reserves ROB completion even while BE stalls writeback.
  // SC is serialized against both ROB-only sources by admission and ISB.
  assign e3_fence_accept_fire =
      !(|writeback_winner) && fence_valid && (!store_valid || fence_older);

  // doc: docs/Cache/module_spec/json/completion_controller.json#events#isb_store_accept
  assign isb_store_accept_fire = !(|writeback_winner) && !e3_fence_accept_fire && store_valid;

  // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output.out_static_info.lsu_be_rob_done_valid
  assign writeback_accepted = lsu_be_writeback_valid && be_lsu_writeback_ready;

  // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output.out_static_info.lsu_be_rob_done_valid
  assign lsu_be_rob_done_valid = writeback_accepted || e3_fence_accept_fire || isb_store_accept_fire;

  // doc: docs/Cache/module_spec/json/completion_controller.json#interface#output.out_static_info.lsu_be_rob_done_tag
  assign lsu_be_rob_done_tag = writeback_accepted ? lsu_be_writeback_pld.lsu_be_writeback_tag
      : (e3_fence_accept_fire ? e3_candidate.self_tag
         : (isb_store_accept_fire ? isb_store_candidate.self_tag : params_pkg::ROB_TAG_W'(0)));

  // doc: docs/Cache/module_spec/json/completion_controller.json#events#e3_load_accept
  assign e3_load_accept_fire = be_lsu_writeback_ready && writeback_winner[E3_SOURCE]
      && e3_candidate.kind == COMPLETION_KIND_LOAD;

  // doc: docs/Cache/module_spec/json/completion_controller.json#events#e3_amo_accept
  assign e3_amo_accept_fire = be_lsu_writeback_ready && writeback_winner[E3_SOURCE]
      && e3_candidate.kind == COMPLETION_KIND_AMO;

  // doc: docs/Cache/module_spec/json/completion_controller.json#events#e3_lr_accept
  assign e3_lr_accept_fire = be_lsu_writeback_ready && writeback_winner[E3_SOURCE]
      && e3_candidate.kind == COMPLETION_KIND_LR;

  // doc: docs/Cache/module_spec/json/completion_controller.json#events#e3_exception_accept
  assign e3_exception_accept_fire = lsu_be_exception_valid;

  // doc: docs/Cache/module_spec/json/completion_controller.json#events#e4_accept
  assign e4_accept_fire = be_lsu_writeback_ready && writeback_winner[E4_SOURCE];

  // doc: docs/Cache/module_spec/json/completion_controller.json#events#lq_accept
  assign lq_accept_fire = be_lsu_writeback_ready && writeback_winner[LQ_SOURCE];

  // doc: docs/Cache/module_spec/json/completion_controller.json#events#isb_sc_accept
  assign isb_sc_accept_fire = writeback_accepted && sc_writeback_winner;

  // doc: docs/Cache/module_spec/json/completion_controller.json#events#e3_bypass_seen
  assign e3_bypass_seen_fire = bypass_winner[E3_SOURCE];

  // doc: docs/Cache/module_spec/json/completion_controller.json#events#e4_bypass_seen
  assign e4_bypass_seen_fire = bypass_winner[E4_SOURCE];

  // doc: docs/Cache/module_spec/json/completion_controller.json#events#lq_bypass_seen
  assign lq_bypass_seen_fire = bypass_winner[LQ_SOURCE];

  // doc: docs/Cache/module_spec/json/completion_controller.json#events#isb_sc_bypass_seen
  assign isb_sc_bypass_seen_fire = sc_bypass_winner;

endmodule : completion_controller
