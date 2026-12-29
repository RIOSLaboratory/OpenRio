// Testbench-only monitor for the rising edge shared by FE dequeue and BE dispatch.
module fe_dispatch_checker (
  input logic clk, rst_n, clear_ib, serial_inflight,
  input fe_be_interface_pkg::lane_mask_t valid, ready, taken,
  input fe_be_interface_pkg::instr_lanes_t payload,
  input logic [fe_pkg::IB_COUNT_W-1:0] n_pop,
  input logic [$clog2(fe_pkg::IB_DEPTH)-1:0] head,
  input logic scb_alloc [or_be_types_pkg::ISSUE_WIDTH],
  input logic pc_write [or_be_types_pkg::ISSUE_WIDTH],
  input logic isq_write [or_be_types_pkg::NUM_LANES],
  input logic [or_be_types_pkg::TAG_W-1:0] tags [or_be_types_pkg::ISSUE_WIDTH],
  input logic [63:0] stored_pc [or_be_types_pkg::ROB_DEPTH]
);
  timeunit 1ns;
  timeprecision 1ps;
  int unsigned edges, single_edges, dual_edges, blocked_offers, serial_blocks;
  always @(posedge clk) if (rst_n) begin
    logic [1:0] fire;
    logic [$bits(head)-1:0] next_head;
    logic [or_be_types_pkg::TAG_W-1:0] tag [2];
    logic [63:0] pc [2];
    int unsigned writes;
    fire = valid & ready;
    writes = 0;
    foreach (isq_write[g]) writes += int'(isq_write[g]);
    if (fire == 2'b10 || taken !== fire ||
        {scb_alloc[1],scb_alloc[0]} !== fire || {pc_write[1],pc_write[0]} !== fire ||
        n_pop !== fe_pkg::IB_COUNT_W'($countones(fire)) || writes != $countones(fire) ||
        ((clear_ib || serial_inflight) && fire != 0))
      $fatal(1,"FE/dispatch edge %0d: valid=%b ready=%b taken=%b BE=%b%b pop=%0d ISQ writes=%0d",
             edges,valid,ready,taken,scb_alloc[1],scb_alloc[0],n_pop,writes);
    next_head = clear_ib ? '0 : head + $bits(head)'($countones(fire));
    foreach (pc[lane]) begin
      tag[lane] = tags[lane];
      pc[lane] = payload[lane].pc;
    end
    edges++;
    single_edges += int'(fire == 2'b01);
    dual_edges += int'(fire == 2'b11);
    blocked_offers += int'(valid != 0 && fire == 0);
    serial_blocks += int'(valid != 0 && serial_inflight);
    if ($test$plusargs("TRACE_FE_DISPATCH"))
      $display("FE_EDGE %0d valid=%b ready=%b FE=%b BE=%b%b head=%0d pop=%0d pc0=%h pc1=%h serial=%b clear=%b",
               edges,valid,ready,taken,scb_alloc[1],scb_alloc[0],head,n_pop,pc[0],pc[1],serial_inflight,clear_ib);
    #1ps;
    if (rst_n) begin
      if (head !== next_head) $fatal(1,"FE head after edge %0d = %0d, expected %0d",edges,head,next_head);
      foreach (pc[lane]) if (fire[lane] && stored_pc[tag[lane]] !== pc[lane])
        $fatal(1,"FE/BE PC mismatch on edge %0d lane %0d tag %0d",edges,lane,tag[lane]);
    end
  end
  final $display("FE_DISPATCH_CHECK edges=%0d single=%0d dual=%0d blocked=%0d serial_blocked=%0d",
                 edges,single_edges,dual_edges,blocked_offers,serial_blocks);
endmodule

bind or_core_top fe_dispatch_checker check_fe_dispatch (
  .clk, .rst_n, .clear_ib(u_fe.clear_ib), .serial_inflight(u_backend.sit_serial_inflight_valid),
  .valid(fe_be_vld), .ready(be_fe_ready), .taken(u_fe.u_ib.taken), .payload(fe_be_payload),
  .n_pop(u_fe.u_ib.n_pop), .head(u_fe.u_ib.head_q),
  .scb_alloc(u_backend.u_CompletionScoreboard.accept), .pc_write(u_backend.u_PC_File.accept),
  .isq_write(u_backend.dl_isq_wr_en), .tags(u_backend.u_PC_File.self_tag),
  .stored_pc(u_backend.u_PC_File.entry_inst_pc)
);
