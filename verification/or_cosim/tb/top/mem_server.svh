  // ------------------------------------------------------------ line memory server
  // Everything behind or_core_top's single memory port.  This is a line server,
  // not a NoC model: one outstanding read (refill / fetch / page-table walk) and
  // one outstanding write (dirty-line writeback).  Reads are answered from the
  // cache agent's D-side service, i.e. from the golden memory model.
  //
  // Writebacks are handed to that same service through dc_raw_vif.evict_*, not
  // compared here: the cache agent then checks the whole line byte-for-byte
  // against model memory.  That is what keeps the WMB / dirty-line contract
  // alive, so never short-circuit this path.
  //
  // Nothing in this file checks fabric protocol (AHB/NoC are out of scope); it
  // only has to be a well-behaved memory.  Since it is single-outstanding per
  // direction it also back-pressures the core's NoC arbiter on every miss.
  typedef enum logic [1:0] {MS_RD_IDLE, MS_RD_REQ, MS_RD_WAIT, MS_RD_RESP} ms_rd_state_e;
  typedef enum logic [1:0] {MS_WR_IDLE, MS_WR_CMD,  MS_WR_EVICT, MS_WR_RESP} ms_wr_state_e;

  ms_rd_state_e         ms_rd_state_q;
  ms_wr_state_e         ms_wr_state_q;
  logic [NOC_TAG_W-1:0] ms_rd_tag_q, ms_wr_tag_q;
  logic [49:0]          ms_rd_line_q, ms_wr_line_q;
  logic [511:0]         ms_rd_data_q, ms_wr_data_q;
  logic                 ms_rd_err_q;

  logic ms_rd_free, ms_wr_free;
  logic mem_idle;
  assign ms_rd_free = (ms_rd_state_q == MS_RD_IDLE);
  assign ms_wr_free = (ms_wr_state_q == MS_WR_IDLE);
  assign mem_idle   = ms_rd_free && ms_wr_free;

  // A command is accepted when its own direction is idle.  Commands carry no
  // ordering requirement here: NoC_arb already keeps a line read away from a
  // line it is still writing back.
  assign noc_req_rdy  = dc_rstn && (noc_req_write ? ms_wr_free : ms_rd_free);
  assign noc_wdat_rdy = dc_rstn && (ms_wr_state_q == MS_WR_CMD);

  // Read path: line request -> D-side read -> one-cycle line response.
  assign dc_raw_vif.l2_req_vld     = (ms_rd_state_q == MS_RD_REQ);
  assign dc_raw_vif.l2_req_id      = '0;   // single outstanding read, id is unused
  assign dc_raw_vif.l2_req_pa_line = ms_rd_line_q;
  assign dc_raw_vif.l2_req_ready   = dc_mem_vif.l2_req_ready;

  // Writeback path: command + line data -> eviction compare in the cache agent.
  assign dc_raw_vif.evict_vld      = (ms_wr_state_q == MS_WR_EVICT);
  assign dc_raw_vif.evict_pa_line  = ms_wr_line_q;
  assign dc_raw_vif.evict_data     = ms_wr_data_q;
  assign dc_raw_vif.evict_ready    = dc_mem_vif.evict_ready;

  // One shared response port.  A read answer wins a collision; a pending
  // writeback response waits under its own state and is presented next cycle.
  assign noc_resp_vld   = dc_rstn && ((ms_rd_state_q == MS_RD_RESP) || (ms_wr_state_q == MS_WR_RESP));
  assign noc_resp_tag   = (ms_rd_state_q == MS_RD_RESP) ? ms_rd_tag_q : ms_wr_tag_q;
  assign noc_resp_write = (ms_rd_state_q != MS_RD_RESP);
  assign noc_resp_data  = ms_rd_data_q;
  assign noc_resp_err   = (ms_rd_state_q == MS_RD_RESP) && ms_rd_err_q;

  always_ff @(posedge clk) begin
    if (!dc_rstn) begin
      ms_rd_state_q <= MS_RD_IDLE;
      ms_wr_state_q <= MS_WR_IDLE;
      ms_rd_tag_q   <= '0;
      ms_wr_tag_q   <= '0;
      ms_rd_line_q  <= '0;
      ms_wr_line_q  <= '0;
      ms_rd_data_q  <= '0;
      ms_wr_data_q  <= '0;
      ms_rd_err_q   <= 1'b0;
    end else begin
      case (ms_rd_state_q)
        MS_RD_IDLE: if (noc_req_vld && noc_req_rdy && !noc_req_write) begin
                      ms_rd_tag_q  <= noc_req_tag;
                      ms_rd_line_q <= noc_req_pa_line;
                      ms_rd_state_q <= MS_RD_REQ;
                    end
        MS_RD_REQ:  if (dc_mem_vif.l2_req_ready) ms_rd_state_q <= MS_RD_WAIT;
        MS_RD_WAIT: if (dc_mem_vif.l2_resp) begin
                      ms_rd_data_q <= dc_mem_vif.l2_resp_data;
                      ms_rd_err_q  <= dc_mem_vif.l2_resp_err;
                      ms_rd_state_q <= MS_RD_RESP;
                    end
        MS_RD_RESP: ms_rd_state_q <= MS_RD_IDLE;
        default:    ms_rd_state_q <= MS_RD_IDLE;
      endcase

      case (ms_wr_state_q)
        MS_WR_IDLE: if (noc_req_vld && noc_req_rdy && noc_req_write) begin
                      ms_wr_tag_q  <= noc_req_tag;
                      ms_wr_line_q <= noc_req_pa_line;
                      ms_wr_state_q <= MS_WR_CMD;
                    end
        MS_WR_CMD:  if (noc_wdat_vld && noc_wdat_rdy) begin
                      ms_wr_data_q  <= noc_wdat_data;
                      ms_wr_state_q <= MS_WR_EVICT;
                    end
        MS_WR_EVICT: if (dc_mem_vif.evict_ready) ms_wr_state_q <= MS_WR_RESP;
        MS_WR_RESP: if (ms_rd_state_q != MS_RD_RESP) ms_wr_state_q <= MS_WR_IDLE;
        default:    ms_wr_state_q <= MS_WR_IDLE;
      endcase

      // A refill that the model cannot serve means the image is incomplete:
      // fail here instead of silently handing the cache a zero line.
      if ((ms_rd_state_q == MS_RD_RESP) && ms_rd_err_q)
        $fatal(1, "line server: read pa_line=0x%0h has no model data", ms_rd_line_q);
    end
  end
