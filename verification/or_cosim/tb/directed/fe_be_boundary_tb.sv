// Boundary test of the integrated FE and BE. Inject entries before the FE IB.
module fe_be_boundary_tb;
  timeunit 1ns;
  timeprecision 1ps;
  import fe_be_interface_pkg::*;
  bit clk, rst_n, push, msip;
  logic [fe_pkg::SLOT_NUM-1:0] slots;
  fe_pkg::fe_ib_entry_t [fe_pkg::SLOT_NUM-1:0] entries;
  localparam logic [63:0] PC = 64'h80001000;
  always #5 clk = !clk;

  or_core_top dut (
    .clk, .rst_n, .boot_pc(PC), .hart_id('0),
    .mip_meip('0), .mip_mtip('0), .mip_msip(msip), .mip_seip('0),
    .pma_base('{default:'0}), .pma_mask('{default:'0}), .pma_attr('{default:'0}),
    .noc_req_rdy('0), .noc_wdat_rdy('0), .noc_resp_vld('0), .noc_resp_tag('0),
    .noc_resp_write('0), .noc_resp_data('0), .noc_resp_err('0),
    .io_req_rdy('0), .io_resp_vld('0), .io_resp_src('0), .io_resp_rdata('0)
  );

  task automatic tick;
    @(posedge clk); @(negedge clk);
  endtask

  task automatic check(input logic ok, input string what);
    if (ok !== 1'b1) $fatal(1, "%s", what);
  endtask

  task automatic reset_core;
    push = 0; slots = '0; entries = '0; rst_n = 0; msip=0;
    #1ps;
    check(dut.u_fe.u_ib.count_q == 0 &&
          dut.fe_be_vld == 0, "async reset must clear the FE offer before the clock edge");
    tick(); rst_n = 1;
  endtask

  task automatic enqueue(input logic [fe_pkg::SLOT_NUM-1:0] valid);
    slots = valid; push = 1; tick(); push = 0; slots = '0; #1ps;
  endtask

  function automatic fe_pkg::fe_ib_entry_t entry(input logic [63:0] pc, input logic [31:0] instruction);
    fe_pkg::fe_ib_entry_t item;
    item = '0;
    item.payload.pc = pc;
    item.payload.inst_bits = instruction;
    item.payload.inst_expanded = instruction;
    item.payload.opnd.rs1 = instruction[19:15];
    item.payload.opnd.rs2 = instruction[24:20];
    item.payload.opnd.rd = instruction[11:7];
    return item;
  endfunction

  task automatic check_fault_lane(input int lane, input logic [63:0] pc, tval,
                                  input fe_excp_cause_t cause);
    check(dut.u_backend.head_IB_Payload[lane].pc == pc &&
          dut.u_backend.head_IB_Payload[lane].fetch_excp_vld &&
          dut.u_backend.head_IB_Payload[lane].fetch_excp_cause == 5'(cause) &&
          dut.u_backend.head_IB_Payload[lane].fetch_excp_tval == tval, "fault identity at dispatch");
  endtask

  task automatic check_exception(input bit younger);
    logic [63:0] tval, fault_pc;
    fe_excp_cause_t cause;
    reset_core();
    // An older multiply goes to G1, leaving G0 for a younger fetch fault.
    entries[0] = entry(PC, younger ? 32'h020000b3 : 32'h00000013);
    if (younger) begin
      entries[0].payload.opnd.use_rs1 = 1;
      entries[0].payload.opnd.use_rs2 = 1;
      entries[0].payload.opnd.use_rd = 1;
    end
    entries[1] = entry(PC+4, 32'h00000013);
    fault_pc = entries[younger].payload.pc;
    tval = fault_pc + 2;
    cause = younger ? 4'd12 : 4'd1;
    entries[younger].payload.fetch_excp_vld = 1;
    entries[younger].exception = '{valid:1'b1, cause:cause, tval:tval};
    enqueue(fe_pkg::SLOT_NUM'(3));
    check(dut.fe_be_vld == (younger ? 2'b11 : 2'b01), "FE offers through the first fault");
    check_fault_lane(int'(younger), fault_pc, tval, cause);
    if (younger) begin
      check(dut.u_backend.alloc_valid[0] && dut.u_backend.alloc_valid[1],
            "older multiply and younger fetch fault must dispatch together");
      check(!dut.u_backend.head_IB_Payload[0].fetch_excp_vld &&
            dut.u_backend.head_IB_Payload[0].fetch_excp_cause == 0 &&
            dut.u_backend.head_IB_Payload[0].fetch_excp_tval == 0, "older lane inherited a younger fault");
    end
    for (int i=0; i<8; i++) begin
      for (int lane=0; lane<2; lane++) begin
        if (dut.u_backend.alloc_valid[lane] && dut.u_backend.ib_pc[lane] == fault_pc) begin
          check_fault_lane(lane, fault_pc, tval, cause);
          tick();
          $display("PASS fetch exception offered in lane %0d, dispatched in lane %0d",younger,lane);
          return;
        end
      end
      tick();
    end
    $fatal(1,"Faulting instruction did not dispatch");
  endtask

  task automatic check_dual;
    reset_core();
    entries[0] = entry(PC,   32'h00100093); // addi x1,x0,1
    entries[1] = entry(PC+4, 32'h00200113); // addi x2,x0,2
    foreach (entries[i]) if (i<2) begin
      entries[i].payload.opnd.use_rd = 1;
      entries[i].payload.opnd.use_rs1 = 1;
    end
    enqueue(fe_pkg::SLOT_NUM'(3));
    check(dut.fe_be_vld == 2'b11 && dut.be_fe_ready == 2'b11 &&
          dut.u_fe.u_ib.n_pop == 2 && dut.u_backend.alloc_valid[0] && dut.u_backend.alloc_valid[1],
          "two independent ALUs must dispatch together");
    tick(); check(dut.u_fe.u_ib.count_q == 0,"dual dispatch must release both FE entries");
    $display("PASS dual dispatch PC=%h,%h", PC, PC+4);
  endtask

  task automatic check_stalled_prefix;
    int stalled_edges;
    reset_core();
    entries[0] = entry(PC,   32'h34002073); // csrrs x0,mscratch,x0 (serial)
    entries[1] = entry(PC+4, 32'h00000013);
    entries[2] = entry(PC+8, 32'h00000013);
    entries[2].payload.fetch_excp_vld = 1;
    entries[2].exception = '{valid:1'b1, cause:4'd12, tval:PC+10};
    enqueue(fe_pkg::SLOT_NUM'(7));
    check(dut.u_backend.alloc_valid[0] && !dut.u_backend.alloc_valid[1], "CSR must dispatch alone");
    tick();
    stalled_edges = 0;
    while (dut.be_fe_ready[0] == 0 && stalled_edges < 32) begin
      check(dut.fe_be_vld == 2'b11 && dut.u_backend.sit_serial_inflight_valid &&
            dut.u_fe.u_ib.n_pop == 0 && dut.u_fe.u_ib.count_q == 2 &&
            dut.fe_be_payload[0] == entries[1].payload && dut.fe_be_payload[1] == entries[2].payload &&
            dut.fe_exception == entries[2].exception, "backpressure changed the offered pair");
      stalled_edges++;
      tick();
    end
    // The older ALU uses G0; the younger fetch exception also needs G0.
    check(stalled_edges >= 2 && dut.be_fe_ready == 2'b01 &&
          dut.u_backend.alloc_valid[0] && !dut.u_backend.alloc_valid[1],
          "only the older lane may dispatch after serial backpressure");
    tick();
    check(dut.fe_be_vld == 2'b01 && dut.u_fe.u_ib.count_q == 1 && dut.u_backend.alloc_valid[0],
          "younger instruction must now dispatch from lane 0");
    check_fault_lane(0,PC+8,PC+10,4'd12);
    tick(); check(dut.fe_be_vld==0,"surviving entry was not released");
    $display("PASS %0d serial backpressure edges, one-lane dispatch, fault advanced once",stalled_edges);
  endtask

  task automatic check_wfi;
    bit saw_wfi_dispatch, saw_serial_stall;
    reset_core();
    entries[0] = entry(PC,   32'h30446073); // csrsi mie,8: enable MSIP locally
    entries[1] = entry(PC+4, 32'h10500073); // wfi
    entries[2] = entry(PC+8, 32'h00100093); // younger, must stay in the FE until cleared
    enqueue(fe_pkg::SLOT_NUM'(7));
    for (int i=0; i<80 && !dut.be_wfi_wait; i++) begin
      check(!dut.u_backend.alloc_valid[1], "a serial instruction dispatched with a younger lane");
      if (dut.u_backend.alloc_valid[0] && dut.u_backend.ib_pc[0]==PC+4) saw_wfi_dispatch=1;
      if (saw_wfi_dispatch && dut.fe_be_vld[0] && dut.fe_be_payload[0].pc==PC+8) begin
        check(dut.u_backend.sit_serial_inflight_valid && dut.be_fe_ready==0 &&
              dut.u_fe.u_ib.n_pop==0,"younger instruction escaped serial interlock");
        saw_serial_stall=1;
      end
      tick();
    end
    check(saw_wfi_dispatch && dut.be_wfi_wait && dut.fe_be_vld[0] &&
          dut.fe_be_payload[0].pc==PC+8 && dut.be_fe_ready==0 && dut.u_fe.u_ib.count_q==1,
          "WFI must stall the younger FE head before sleep entry");
    tick();
    check(dut.u_fe.sleep_flush && dut.u_fe.clear_ib && dut.fe_be_vld==0 &&
          dut.u_fe.u_ib.count_q==1,"sleep entry masks delivery before clearing the queue");
    tick();
    check(dut.u_fe.u_ib.count_q==0 && !dut.u_fe.sleep_flush,"sleep clears the held entry once");
    repeat (3) begin
      check(dut.u_fe.sleep_ongoing && !dut.u_fe.s0_to_s1 && !dut.u_fe.sleep_flush &&
            !dut.u_backend.alloc_valid[0],"dispatch or fetch during sleep");
      tick();
    end
    msip=1; #1ps;
    check(dut.be_redirect_valid && dut.global_flush_late && dut.be_sfence_vma &&
          dut.be_redirect_pc==PC+8 && !dut.u_backend.alloc_valid[0],"WFI retirement/wake");
    tick();
    check(!dut.u_fe.sleep_ongoing && dut.u_fe.m_redirect && dut.u_fe.m_sfence &&
          dut.u_fe.fetch_pc==PC+8 && dut.u_fe.s0_to_s1,"wake must refetch WFI+4");
    msip=0;
    $display("PASS WFI solo dispatch, held younger PC=%h, sleep clear and refetch; pre-wait stall=%b",PC+8,saw_serial_stall);
  endtask
  task automatic check_branch(input logic [31:0] inst, input br_type_t expected_type,
                              input bit call_hint, input bit ret_hint);
    reset_core();
    entries[0] = entry(PC, inst);
    entries[0].payload.opnd.use_rd = inst[6:0] != 7'h63;
    entries[0].payload.opnd.use_rs1 = inst[6:0] != 7'h6f;
    entries[0].payload.opnd.use_rs2 = inst[6:0] == 7'h63;
    entries[0].payload.pred_taken = 1;
    entries[0].payload.pred_target_pc = inst[6:0] == 7'h67 ? 0 : PC+4;
    enqueue(fe_pkg::SLOT_NUM'(1));
    for (int i=0; i<64; i++) begin
      if (dut.be_cbr_valid) begin
        check(dut.be_cbr_pc == PC && dut.be_cbr_taken &&
              dut.be_cbr_target == entries[0].payload.pred_target_pc, "wrong committed control flow");
        check(dut.u_fe.be_commit_br_type == expected_type &&
              dut.u_fe.be_commit_br_is_call == call_hint && dut.u_fe.be_commit_br_is_ret == ret_hint,
              $sformatf("inst=%h got type=%0d call=%b ret=%b",inst,dut.br_type,dut.be_cbr_is_call,dut.be_cbr_is_ret));
        tick();
        check(dut.u_fe.m_commit && dut.u_fe.m_commit_data.br_type == expected_type &&
              dut.u_fe.m_commit_data.pc == PC, "FE did not sample BE commit on its original edge");
        $display("PASS commit inst=%h type=%0d call=%b ret=%b",inst,expected_type,call_hint,ret_hint);
        return;
      end
      tick();
    end
    $fatal(1, "instruction %h never committed", inst);
  endtask

  initial begin
    force dut.u_fe.u_ib.push = push;
    force dut.u_fe.u_ib.candidate_valid = slots;
    force dut.u_fe.u_ib.candidate = entries;
    tick();
    check($bits(instr_lanes_t) == 450 && $bits(fe_exception_t) == 69, "public boundary widths");
    check_exception(0); check_exception(1);
    check_dual(); check_stalled_prefix(); check_wfi();
    check_branch(32'h00000263, BR_COND,    0, 0); // beq x0,x0,+4
    check_branch(32'h0040006f, BR_JAL,     0, 0); // jal x0,+4
    check_branch(32'h004000ef, BR_CALL,    1, 0); // jal x1,+4
    check_branch(32'h00000067, BR_IND,     0, 0); // jalr x0,0(x0)
    check_branch(32'h00008067, BR_RET,     0, 1); // jalr x0,0(x1)
    check_branch(32'h000000e7, BR_INDCALL, 1, 0); // jalr x1,0(x0)
    check_branch(32'h000082e7, BR_POPPUSH, 1, 1); // jalr x5,0(x1)
    $display("PASS direct FE-BE boundary");
    $finish;
  end
endmodule
