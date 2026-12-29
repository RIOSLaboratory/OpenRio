module fence_writeback_tb;
  timeunit 1ns;
  timeprecision 1ps;
  bit clk, rst_n, issue_valid, resp_valid;
  bit io_ready, io_ack, ack_on_accept;
  logic io_valid, io_write, io_src, sleep;
  logic io_response;
  assign io_response = io_ack || (ack_on_accept && io_valid && io_ready);
  logic [2:0] req_tag, data_tag, resp_tag;
  logic req_valid, req_write, data_valid;
  logic [49:0] req_line;
  logic [511:0] write_data;
  schema_pkg::be_issue_t issue_payload;
  schema_pkg::tag_ram_write_t seed_tag;
  schema_pkg::data_ram_write_t seed_data;
  always #5 clk = !clk;

  or_core_top dut (
    .clk, .rst_n, .boot_pc('0), .mip_meip('0), .mip_mtip('0), .mip_msip('0),
    .mip_seip('0), .hart_id('0), .pma_base('{default:'0}),
    .pma_mask('{default:'0}), .pma_attr('{default:4'b1001}),
    .noc_req_vld(req_valid), .noc_req_write(req_write), .noc_req_rdy(1'b1),
    .noc_req_tag(req_tag), .noc_req_pa_line(req_line), .noc_wdat_vld(data_valid),
    .noc_wdat_rdy(1'b1), .noc_wdat_tag(data_tag), .noc_wdat_data(write_data),
    .noc_resp_vld(resp_valid), .noc_resp_write(1'b1), .noc_resp_err(1'b0),
    .noc_resp_tag(resp_tag), .noc_resp_data('0), .io_req_vld(io_valid), .io_req_rdy(io_ready),
    .io_req_src(io_src), .io_req_pa(), .io_req_wr(io_write), .io_req_size(), .io_req_priv(),
    .io_req_wdata(), .io_req_wstrb(), .io_resp_vld(io_response), .io_resp_src(1'b1),
    .io_resp_rdata('0), .sleep
  );

  task automatic tick;
    @(posedge clk);
    @(negedge clk);
  endtask

  task automatic check(input logic ok, input string message);
    if (ok !== 1'b1) $fatal(1, "%s (req_property=%h)", message, issue_payload.req_property);
  endtask

  // Seed the real cache RAMs through their write ports. The sweep, eviction
  // register, NoC handoff, pending wire and E2 release all run unforced.
  task automatic seed_dirty(input logic [5:0] set_index);
    seed_tag = '{set_index: set_index, way: 0, install: 1, tag: 44'h80000, valid: 1, dirty: 1};
    seed_data = '{set_index: set_index, way: 0, line: 512'(set_index)};
    force dut.u_cache.L1D_SRAM.write_tag_fire = 1;
    force dut.u_cache.L1D_SRAM.write_tag_payload = seed_tag;
    force dut.u_cache.L1D_SRAM.write_data_fire = 1;
    force dut.u_cache.L1D_SRAM.write_data_payload = seed_data;
    tick();
    release dut.u_cache.L1D_SRAM.write_tag_fire;
    release dut.u_cache.L1D_SRAM.write_tag_payload;
    release dut.u_cache.L1D_SRAM.write_data_fire;
    release dut.u_cache.L1D_SRAM.write_data_payload;
  endtask

  task automatic run_fence(input int opcode_bit, input string name, input bit dirty);
    logic [2:0] tags [2];
    logic [5:0] expected_set;
    int writes;
    rst_n = 0; issue_valid = 0; resp_valid = 0; issue_payload = '0;
    tick(); rst_n = 1;
    if (dirty) begin
      seed_dirty(6'd1);
      seed_dirty(6'd63);
      #1ps;
      check(sleep, "resident dirty lines alone must not block sleep");
    end
    issue_payload.req_property[opcode_bit] = 1;
    issue_valid = 1;
    #1ps; check(dut.lsu_be_issue_ready, "fence must be accepted by Cache E1");
    tick(); issue_valid = 0;
    #1ps; check(dut.u_cache.e2_start_sweep_fire, "fence must start the real L1D sweep");
    check(dut.u_cache.e2_invalidate_dtlb_fire == (opcode_bit == isa_pkg::REQ_SFENCE),
          "DTLB invalidation must match opcode");

    check(dut.noc_idle && !dut.cache_idle && !sleep,
          "Cache work before NoC handoff must block sleep");
    writes = 0;
    while (!dut.u_cache.l1d_sram_sweep_done) begin
      check(!dut.u_cache.e2_release_e1_e2_fire, "fence released before sweep end");
      if (req_valid && req_write) begin
        check(dirty && writes < 2, "unexpected writeback");
        expected_set = writes == 0 ? 6'd1 : 6'd63;
        check(req_line == {44'h80000, expected_set} && data_valid &&
              data_tag == req_tag && write_data == 512'(expected_set), "wrong evicted line/data");
        tags[writes] = req_tag;
        writes++;
      end
      tick();
    end
    check(!dut.u_cache.e2_evict_reg_valid && writes == (dirty ? 2 : 0),
          "sweep must hand off exactly the dirty lines");
    if (dirty) begin
      check(tags[0] != tags[1], "outstanding writes need distinct tags");
      // Return the last scan line first. One completion pulse cannot release E2.
      resp_tag = tags[1]; resp_valid = 1;
      #1ps; check(dut.NoC_arb.wb_complete && !dut.u_cache.e2_release_e1_e2_fire,
                  "younger completion released fence");
      tick(); resp_valid = 0;
      repeat (4) begin
        #1ps; check(dut.u_cache.E2.write_pending && !dut.u_cache.e2_release_e1_e2_fire,
                    "fence must wait for delayed final writeback");
        tick();
      end
      resp_tag = tags[0]; resp_valid = 1;
      #1ps; check(dut.NoC_arb.wb_complete && !dut.u_cache.e2_release_e1_e2_fire,
                  "final response must retire at the edge");
      tick(); resp_valid = 0;
    end
    #1ps; check(!dut.u_cache.E2.write_pending && dut.u_cache.e2_release_e1_e2_fire,
                "drained or clean fence must advance");
    tick();
    check(!dut.u_cache.l1d_sram_sweep_active, "sweep must finish after E2 advances");
    $display("PASS %s dirty_lines=%0d", name, writes);
  endtask

  task automatic run_io_drain(input bit immediate);
    rst_n = 0;
    issue_payload = '0;
    issue_valid = 0;
    io_ready = 0;
    io_ack = 0;
    ack_on_accept = immediate;
    tick();
    rst_n = 1;
    repeat (2) tick();
    check(sleep, "quiescent core at WFI must be able to sleep");

    issue_payload.self_tag = 3;
    issue_payload.mem_funct3 = 3'd2;
    issue_payload.req_property[isa_pkg::REQ_STORE] = 1;
    issue_payload.is_store = 1;
    issue_payload.st_br_resolve = 1;
    issue_payload.rs1_data = 64'h118000000;
    issue_payload.rs2_data = 1;
    issue_valid = 1;
    #1ps;
    check(dut.lsu_be_issue_ready && !sleep, "incoming IO store must block sleep");
    tick();
    issue_valid = 0;
    while (!io_valid) tick();
    check(io_write && io_src && dut.noc_idle && !dut.cache_idle && !sleep,
          "unaccepted DCache IO store must block sleep with NoC idle");
    io_ready = 1;
    tick();
    if (!immediate) begin
      repeat (8) tick();
      check(dut.u_cache.isb_empty && dut.noc_idle && !dut.cache_idle && !sleep,
            "accepted IO write must block sleep after the ISB drains");
      io_ack = 1;
      tick();
      io_ack = 0;
    end
    repeat (8) tick();
    check(dut.cache_idle && dut.noc_idle && sleep, "acknowledged IO store must drain");
    $display("PASS sleep drain, same-cycle IO acknowledgement=%0b", immediate);
  endtask

  initial begin
    // Isolate DCache and NoC ownership. Leave their idle signals and sleep unforced.
    force dut.be_wfi_wait = 1;
    force dut.fe_idle = 1;
    force dut.l2_req_vld = 0;
    force dut.fe_io_req_vld = 0;
    // Inject instructions at the BE/Cache boundary, independently of fetch.
    force dut.be_lsu_issue_valid = issue_valid;
    force dut.be_lsu_issue_pld = issue_payload;
    force dut.global_flush_late = 0;
    run_fence(isa_pkg::REQ_FENCE,   "FENCE",      1);
    run_fence(isa_pkg::REQ_FENCE,   "FENCE",      0);
    run_fence(isa_pkg::REQ_FENCE_I, "FENCE.I",    1);
    run_fence(isa_pkg::REQ_FENCE_I, "FENCE.I",    0);
    run_fence(isa_pkg::REQ_SFENCE,  "SFENCE.VMA", 1);
    run_fence(isa_pkg::REQ_SFENCE,  "SFENCE.VMA", 0);
    run_io_drain(0);
    run_io_drain(1);
    $finish;
  end
  initial #20000 $fatal(1, "fence sweep timed out");
endmodule
