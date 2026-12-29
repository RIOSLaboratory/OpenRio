// [This file] Implementation of the FE<->BE bus
package orbe_fe_types_pkg;

  localparam int unsigned ORBE_FE_LANES = 2;

  // FE -> BE raw instruction payload.
  typedef struct packed {
    logic [63:0] pc;
    logic [31:0] inst_bits;
    logic        is_compressed;
    logic        pred_taken;
    logic [63:0] pred_target_pc;
    logic        fetch_excp_vld;
  } orbe_fe_instr_pld_t;

  // One record per transfer, describing the single lane that reports a fetch
  // exception (FE-led split: the lane keeps only the `fetch_excp_vld` bit).
  typedef struct packed {
    logic        valid;
    logic [3:0]  cause;
    logic [63:0] tval;
  } orbe_fe_exception_t;

  // BE -> FE redirect payload.
  typedef struct packed {
    logic [63:0] redirect_pc;
    logic        interrupt_valid;
    logic        trap_valid;
  } orbe_fe_redirect_pld_t;

endpackage : orbe_fe_types_pkg


interface orbe_fe_if (
  input logic clk,
  input logic rst_n
);

  import orbe_fe_types_pkg::*;

  // Lane 0 is older; lane 1 is younger.  The interface is prefix-ordered:
  // lane 1 may fire only when lane 0 fires in the same cycle.
  logic [ORBE_FE_LANES-1:0] fe_be_instr_valid;
  orbe_fe_instr_pld_t       fe_be_instr_pld [ORBE_FE_LANES-1:0];
  orbe_fe_exception_t       fe_be_instr_excp;
  logic [ORBE_FE_LANES-1:0] be_fe_instr_ready;

  logic                  be_fe_redirect_valid;
  orbe_fe_redirect_pld_t be_fe_redirect_pld;

  modport dut (
    input  clk,
    input  rst_n,
    input  fe_be_instr_valid,
    input  fe_be_instr_pld,
    input  fe_be_instr_excp,
    output be_fe_instr_ready,
    output be_fe_redirect_valid,
    output be_fe_redirect_pld
  );

  modport tb (
    input  clk,
    input  rst_n,
    output fe_be_instr_valid,
    output fe_be_instr_pld,
    output fe_be_instr_excp,
    input  be_fe_instr_ready,
    input  be_fe_redirect_valid,
    input  be_fe_redirect_pld
  );


  // ---------------------------------------------------------------------
  // Split-payload contract (FE-led schema).
  // At most one lane per transfer reports a fetch exception, it must be the
  // youngest offered lane, and `fe_be_instr_excp` must agree with it.
  // Compiled in every flow: these live on the boundary, not in an agent
  // that is only instantiated for some DUT kinds.
  // ---------------------------------------------------------------------
  int unsigned excp_lane_cnt;

  always_comb begin
    excp_lane_cnt = 0;
    for (int i = 0; i < ORBE_FE_LANES; i++)
      if (fe_be_instr_valid[i] === 1'b1 && fe_be_instr_pld[i].fetch_excp_vld === 1'b1)
        excp_lane_cnt++;
  end

  property p_fe_ext_at_most_one_lane;
    @(posedge clk) disable iff (!rst_n) excp_lane_cnt <= 1;
  endproperty

  property p_fe_ext_sideband_agrees;
    @(posedge clk) disable iff (!rst_n)
      (excp_lane_cnt == 1) == (fe_be_instr_excp.valid === 1'b1);
  endproperty

  property p_fe_ext_is_youngest_lane;
    @(posedge clk) disable iff (!rst_n)
      fe_be_instr_pld[ORBE_FE_LANES-1].fetch_excp_vld !== 1'b1 ||
      fe_be_instr_valid[ORBE_FE_LANES-1] === 1'b1;
  endproperty

  assert property (p_fe_ext_at_most_one_lane)
    else $error("[FE-BE] more than one lane reports a fetch exception");
  assert property (p_fe_ext_sideband_agrees)
    else $error("[FE-BE] exception sideband valid=%0b disagrees with %0d exception lane(s)",
                fe_be_instr_excp.valid, excp_lane_cnt);
  assert property (p_fe_ext_is_youngest_lane)
    else $error("[FE-BE] fetch exception reported on a lane that is not the youngest valid lane");




endinterface : orbe_fe_if
