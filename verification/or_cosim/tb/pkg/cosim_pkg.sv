// [This file] Reference backend and commit-order adapter
class cosim_commit_ticket;
  longint unsigned sequence_id;
  longint unsigned cycle;
  longint unsigned pc;
  longint unsigned rob_idx;
  int unsigned lane;
  longint unsigned ref_pc;
  longint unsigned result;
  longint unsigned ref_result;
  longint unsigned redirect_pc;
  longint unsigned ref_redirect_pc;
  bit redirect_valid;
  bit ref_redirect_valid;
  int unsigned recovery_kind;
  int unsigned ref_recovery_kind;
  int unsigned rd_idx;
  int unsigned ref_rd_idx;
  bit rd_is_fp;
  bit ref_rd_is_fp;
  bit rd_write_enable;
  longint unsigned fflags;
  longint signed mnemonic;

  function new();
    sequence_id = 0;
    cycle = 0;
    lane = 0;
    pc = 0;
    rob_idx = 0;
    ref_pc = 0;
    result = 0;
    ref_result = 0;
    redirect_pc = 0;
    ref_redirect_pc = 0;
    redirect_valid = 0;
    ref_redirect_valid = 0;
    recovery_kind = 0;
    ref_recovery_kind = 0;
    rd_idx = 0;
    ref_rd_idx = 0;
    rd_is_fp = 0;
    ref_rd_is_fp = 0;
    rd_write_enable = 0;
    fflags = 0;
    mnemonic = 0;
  endfunction
endclass

// Reference backend abstraction. A future Spike backend can implement this
// contract without changing the commit-order adapter.
virtual class cosim_reference_backend;
  virtual task initialize(input string cfg_path, input string elf_path);
  endtask

  virtual task step_one(output longint unsigned pc_before);
  endtask

  // Apply an interrupt the DUT took. `expected_vector` is the DUT's redirect
  // target; returns 0 when the reference took nothing or landed elsewhere.
  virtual function bit take_interrupt(input longint unsigned expected_vector);
    return 1'b0;
  endfunction

  virtual function bit is_to_exit();
    return 1'b0;
  endfunction

  virtual function bit is_good();
    return 1'b0;
  endfunction

  pure virtual function longint unsigned get_pc();
  pure virtual function byte unsigned get_priv();

  virtual function longint unsigned get_gpr(input int unsigned index);
    return 0;
  endfunction

  virtual function longint unsigned get_fpr(input int unsigned index);
    return 0;
  endfunction

  virtual function longint unsigned get_csr(input int unsigned csr_addr);
    return 0;
  endfunction

  // Environment-provided cycle counters (mcycle/cycle only). Returns 0 when the
  // value was accepted by the model. Backends that cannot be told a counter
  // value keep the strict behaviour and let the comparison fail.
  // Scope and compensating checks: docs/COSIM_COUNTERS.md
  virtual function int set_counter_csr(input int unsigned csr_addr,
                                       input longint unsigned value);
    return ISA_COSIM_API_FAIL;
  endfunction

  virtual task shutdown();
  endtask
endclass

class isa_step_cosim_backend extends cosim_reference_backend;
  localparam int unsigned MODEL_CORE_ID = 0;

  be_config cfg;
  bit model_created;

  function new(be_config cfg);
    if (cfg == null)
      be_reporter::fatal_static("[COSIM] isa_step backend requires be_config");
    this.cfg = cfg;
    model_created = 1'b0;
  endfunction

  task automatic check_rc(input string operation, input int rc);
    if (rc != ISA_COSIM_API_PASS)
      cfg.reporter.fatal($sformatf("[COSIM] %s failed rc=%0d", operation, rc));
  endtask

  task initialize(input string cfg_path, input string elf_path);
    int rc;

    if (model_created)
      cfg.reporter.fatal("[COSIM] duplicate reference model initialization");
    rc = isa_cosim_dpi_create(1, cfg.cosim_reference_rob_size);
    check_rc("create", rc);
    model_created = 1'b1;

    rc = isa_cosim_dpi_load_config(cfg_path);
    check_rc("load_config", rc);
    rc = isa_cosim_dpi_load_elf(elf_path);
    check_rc("load_elf", rc);
    isa_cosim_dpi_add_arg(elf_path);
    rc = isa_cosim_dpi_finalize_config();
    check_rc("finalize_config", rc);
    if (isa_cosim_dpi_is_config_ready() == 0)
      cfg.reporter.fatal("[COSIM] reference model is not config-ready after finalize");
    cfg.print_tb(2, $sformatf("[COSIM] isa_step reference initialized elf=%s", elf_path));
  endtask

  task step_one(output longint unsigned pc_before);
    if (!model_created)
      cfg.reporter.fatal("[COSIM] step requested before reference model creation");
    pc_before = isa_cosim_dpi_get_committed_pc(MODEL_CORE_ID);
    isa_cosim_dpi_step(1);
  endtask

  // Interrupt delivery does not retire an instruction: the reference must take
  // it without consuming a step, so that the next commit (the handler at the
  // vector) is compared against the right instruction.
  function bit take_interrupt(input longint unsigned expected_vector);
    longint unsigned next_pc;
    byte unsigned    redirect;
    int              rc;
    if (!model_created) begin
      cfg.reporter.fatal("[COSIM] take_interrupt before reference model creation");
      return 1'b0;
    end
`ifdef ORBE_DUT_RTL_CORE
    isa_cosim_dpi_check_interrupt();
`endif
    rc = isa_cosim_dpi_take_interrupt(MODEL_CORE_ID, next_pc, redirect);
    if (rc != ISA_COSIM_API_PASS) begin
      cfg.reporter.fatal($sformatf("[COSIM] take_interrupt rc=%0d", rc));
      return 1'b0;
    end
    if (redirect == 8'h0) begin
      cfg.reporter.fatal($sformatf(
          "Reference interrupt ineligible at pc=%h mstatus=%h mie=%h mip=%h",
          get_pc(), get_csr('h300), get_csr('h304), get_csr('h344)));
      return 1'b0;
    end
    if (next_pc != expected_vector) begin
      cfg.reporter.fatal($sformatf(
          "[COSIM][RECOVERY_INTERRUPT] vector mismatch dut=0x%016h ref=0x%016h",
          expected_vector, next_pc));
      return 1'b0;
    end
    cfg.print_tb(2, $sformatf(
        "[COSIM][RECOVERY_INTERRUPT] reference took the interrupt, vector=0x%016h",
        next_pc));
    return 1'b1;
  endfunction

  function bit is_to_exit();
    return isa_cosim_dpi_is_to_exit() != 0;
  endfunction

  function bit is_good();
    return isa_cosim_dpi_is_good() != 0;
  endfunction

  function longint unsigned get_pc();
    return isa_cosim_dpi_get_committed_pc(MODEL_CORE_ID);
  endfunction

  function byte unsigned get_priv();
    return isa_cosim_dpi_get_priv(MODEL_CORE_ID);
  endfunction

  function longint unsigned get_gpr(input int unsigned index);
    shortint unsigned api_index;
    api_index = index[15:0];
    return isa_cosim_dpi_get_gpr(MODEL_CORE_ID, api_index);
  endfunction

  function longint unsigned get_fpr(input int unsigned index);
    shortint unsigned api_index;
    api_index = index[15:0];
    return isa_cosim_dpi_get_fpr(MODEL_CORE_ID, api_index);
  endfunction

  function longint unsigned get_csr(input int unsigned csr_addr);
    shortint unsigned api_addr;
    api_addr = csr_addr[15:0];
    return isa_cosim_dpi_get_csr(MODEL_CORE_ID, api_addr);
  endfunction

  function int set_counter_csr(input int unsigned csr_addr,
                               input longint unsigned value);
    return isa_cosim_dpi_set_counter_csr(MODEL_CORE_ID, csr_addr, value);
  endfunction

  task shutdown();
    if (model_created) begin
      isa_cosim_dpi_destroy();
      model_created = 1'b0;
    end
  endtask
endclass

class cosim_commit_order_adapter;
  mailbox #(cosim_commit_event_t) commit_events;
  mailbox #(cosim_arch_state_event_t) arch_state_events;
  be_config cfg;
  longint unsigned cycle_count;
  longint unsigned sequence_count;
  bit initialized;
  bit dut_exit_consumed;
  cosim_commit_event_t pending_mem_store_events[$];
  cosim_commit_event_t committed_events[$];
  string pending_mismatch_diff;
  string pending_mismatch_label;
  cosim_commit_event_t pending_mismatch_context;
  bit pending_mismatch_valid;
  bit pending_level2_mismatch;
  string pending_level2_label;

  function new(mailbox #(cosim_commit_event_t) commit_events,
               mailbox #(cosim_arch_state_event_t) arch_state_events,
               be_config cfg);
    if (commit_events == null)
      be_reporter::fatal_static("[COSIM] commit adapter requires event mailbox");
    if (arch_state_events == null)
      be_reporter::fatal_static("[COSIM] commit adapter requires architectural state mailbox");
    if (cfg == null)
      be_reporter::fatal_static("[COSIM] commit adapter requires be_config");
    this.commit_events = commit_events;
    this.arch_state_events = arch_state_events;
    this.cfg = cfg;
    cycle_count = 0;
    sequence_count = 0;
    dut_exit_consumed = 1'b0;
    pending_mismatch_diff = "";
    pending_mismatch_label = "AT COMMIT";
    pending_mismatch_context = '0;
    pending_mismatch_valid = 1'b0;
    pending_level2_mismatch = 1'b0;
    pending_level2_label = "AT COMMIT";
    initialized = 1'b0;
  endfunction

  task initialize();
    cycle_count = 0;
    sequence_count = 0;
    dut_exit_consumed = 1'b0;
    pending_mem_store_events.delete();
    committed_events.delete();
    pending_mismatch_diff = "";
    pending_mismatch_label = "AT COMMIT";
    pending_mismatch_context = '0;
    pending_mismatch_valid = 1'b0;
    pending_level2_mismatch = 1'b0;
    pending_level2_label = "AT COMMIT";
    initialized = 1'b1;
  endtask

  task automatic queue_mismatch(string label, string diff,
                                cosim_commit_event_t ctx);
    if (!pending_mismatch_valid) begin
      pending_mismatch_label = label;
      pending_mismatch_context = ctx;
      pending_mismatch_valid = 1'b1;
    end
    pending_mismatch_diff = {pending_mismatch_diff, diff};
  endtask

  task automatic emit_pending_mismatch();
    string mnemonic;
    if (!pending_mismatch_valid)
      return;
`ifdef ORBE_EXTERNAL_MNEMONICS
    mnemonic = isa_dpi_mnemonic_name(pending_mismatch_context.mnemonic);
`else
    mnemonic = "unknown";
`endif
    cfg.reporter.mismatch_pair($sformatf("[COSIM] [%s] cycle=%0d; %s",
        pending_mismatch_label, cycle_count, pending_mismatch_diff),
      $sformatf("[COSIM] [%s] mnemonic=%s; commit_fflags=0x%0h (RTL OBSERVATION ONLY, NOT COMPARED WITH REF)",
        pending_mismatch_label, mnemonic, pending_mismatch_context.fflags));
    pending_mismatch_diff = "";
    pending_mismatch_valid = 1'b0;
  endtask

  function automatic bit events_match(cosim_commit_event_t left,
                                       cosim_commit_event_t right);
    return (left.pc == right.pc) && (left.rob_idx == right.rob_idx);
  endfunction

  task automatic consume_pending_mem_store(cosim_commit_event_t commit_event);
    for (int index = pending_mem_store_events.size() - 1;
         index >= 0; index--) begin
      if (events_match(pending_mem_store_events[index], commit_event)) begin
        pending_mem_store_events.delete(index);
        return;
      end
    end
  endtask

  function automatic bit commit_was_seen(cosim_commit_event_t mem_event);
    for (int index = 0; index < committed_events.size(); index++)
      if (events_match(committed_events[index], mem_event))
        return 1'b1;
    return 1'b0;
  endfunction

  task automatic step_terminal_mem_store(cosim_reference_backend reference,
                                         cosim_commit_event_t mem_event);
    cosim_commit_ticket ticket;
    longint unsigned ref_pc;

    reference.step_one(ref_pc);
    ticket = new();
    ticket.sequence_id = sequence_count++;
    ticket.cycle = cycle_count;
    ticket.lane = 0;
    ticket.pc = mem_event.pc;
    ticket.rob_idx = mem_event.rob_idx;
    ticket.ref_pc = ref_pc;
    compare_ticket(ticket);
  endtask

  task automatic compare_ticket(cosim_commit_ticket ticket);
    string diff;
    string mnemonic;
    diff = "";
    if (post_terminal_compare_off) return;
    if ($test$plusargs("COUNTER_TRACE") &&
        ticket.pc >= 64'h800013b2 && ticket.pc <= 64'h800013c8)
      cfg.reporter.diagnostic($sformatf(
          "[COUNTER_TRACE] pc=%h dut_res=%h ref_res=%h counter_ticket=%b",
          ticket.pc, ticket.result, ticket.ref_result, counter_read_ticket));
    if (ticket.pc !== ticket.ref_pc)
      cfg.reporter.diagnostic($sformatf(
          "[COSIM][PC_MISMATCH] seq=%0d cycle=%0d lane=%0d rob=%0d rtl_pc=0x%016h ref_pc=0x%016h",
          ticket.sequence_id, ticket.cycle, ticket.lane, ticket.rob_idx,
          ticket.pc, ticket.ref_pc));
    if (ticket.pc !== ticket.ref_pc)
      diff = {diff, $sformatf("pc=0x%016h (dut), 0x%016h (ref); ",
                              ticket.pc, ticket.ref_pc)};
    if (ticket.rd_write_enable && ticket.rd_is_fp != ticket.ref_rd_is_fp)
      diff = {diff, $sformatf("rd_is_fp=%0b (dut), %0b (ref); ",
                              ticket.rd_is_fp, ticket.ref_rd_is_fp)};
    if (ticket.rd_write_enable && ticket.rd_idx != ticket.ref_rd_idx)
      diff = {diff, $sformatf("rd_idx=%0d (dut), %0d (ref); ",
                              ticket.rd_idx, ticket.ref_rd_idx)};
    // An environment-provided counter (mcycle/cycle) is not reproducible by a
    // step-accurate model, so its speculative rd value is not compared. The
    // architectural writeback is still compared: the injected value reaches the
    // model's GPR before retire, and compare_arch_state checks every register.
    if (ticket.rd_write_enable &&
        ticket.rd_idx == commit_rd_idx && ticket.rd_is_fp == commit_rd_is_fp &&
        ticket.result !== commit_rd_val) begin
      diff = {diff, $sformatf("commit_result=0x%016h (dut), 0x%016h (model at commit); ",
                              ticket.result, commit_rd_val)};
    end else if (ticket.rd_write_enable && !counter_read_ticket &&
                 !(ticket.rd_idx == commit_rd_idx && ticket.rd_is_fp == commit_rd_is_fp) &&
                 ticket.result !== ticket.ref_result) begin
      diff = {diff, $sformatf("commit_result=0x%016h (dut), 0x%016h (ref); ",
                              ticket.result, ticket.ref_result)};
    end
    if (ticket.redirect_valid && ticket.redirect_pc !== ticket.ref_redirect_pc)
      diff = {diff, $sformatf("redirect_pc=0x%016h (dut), 0x%016h (ref); ",
                              ticket.redirect_pc, ticket.ref_redirect_pc)};
    if (ticket.redirect_valid && ticket.recovery_kind !== ticket.ref_recovery_kind)
      diff = {diff, $sformatf("recovery_kind=%0d (dut), %0d (ref); ",
                              ticket.recovery_kind, ticket.ref_recovery_kind)};
    if (diff != "") begin
`ifdef ORBE_EXTERNAL_MNEMONICS
      mnemonic = isa_dpi_mnemonic_name(ticket.mnemonic);
`else
      mnemonic = "unknown";
`endif
      begin
        cosim_commit_event_t ctx;
        ctx = '0;
        ctx.mnemonic = ticket.mnemonic;
        ctx.fflags = ticket.fflags;
        queue_mismatch("AT COMMIT", diff, ctx);
      end
    end else begin
      cfg.print_tb(3, $sformatf(
          "[COSIM][COMMIT] seq=%0d cycle=%0d lane=%0d rob=%0d pc=0x%016h",
          ticket.sequence_id, ticket.cycle, ticket.lane, ticket.rob_idx,
          ticket.pc));
    end
  endtask

  task automatic compare_arch_state(
      cosim_reference_backend reference,
      cosim_arch_state_event_t state_event);
    logic [63:0] ref_value;
    int unsigned csr_addr;
    int unsigned csr_count;
    string diff;
    string mnemonic;
    cosim_commit_event_t context_event;
    diff = "";

    if (state_event.int_arf[0] !== 64'd0)
      cfg.reporter.diagnostic($sformatf(
          "[COSIM][INT_ARF_X0_MISMATCH] cycle=%0d dut=0x%016h expected=0x0000000000000000",
          cycle_count, state_event.int_arf[0]));
    if (state_event.int_arf[0] !== 64'd0)
      diff = {diff, $sformatf("arf_x0=0x%016h (dut), 0x0000000000000000 (ref); ", state_event.int_arf[0])};

    for (int index = 1; index < COSIM_ARF_REG_NUM; index++) begin
      ref_value = reference.get_gpr(index);
      if (state_event.int_arf[index] !== ref_value)
        cfg.reporter.diagnostic($sformatf(
            "[COSIM][INT_ARF_MISMATCH] cycle=%0d reg=x%0d dut=0x%016h ref=0x%016h",
            cycle_count, index, state_event.int_arf[index], ref_value));
      if (state_event.int_arf[index] !== ref_value)
        diff = {diff, $sformatf("arf_x%0d=0x%016h (dut), 0x%016h (ref); ", index, state_event.int_arf[index], ref_value)};
    end

    for (int index = 0; index < COSIM_ARF_REG_NUM; index++) begin
      ref_value = reference.get_fpr(index);
      if (state_event.fp_arf[index] !== ref_value)
        cfg.reporter.diagnostic($sformatf(
            "[COSIM][FP_ARF_MISMATCH] cycle=%0d reg=f%0d dut=0x%016h ref=0x%016h",
            cycle_count, index, state_event.fp_arf[index], ref_value));
      if (state_event.fp_arf[index] !== ref_value)
        diff = {diff, $sformatf("arf_f%0d=0x%016h (dut), 0x%016h (ref); ", index, state_event.fp_arf[index], ref_value)};
    end

    if (state_event.csr_valid !== 1'b0 &&
        state_event.csr_valid !== 1'b1)
      cfg.reporter.fatal("[COSIM] csr_valid is X/Z in architectural state event");

    csr_count = 0;
    if (state_event.csr_valid === 1'b1) begin
      for (int index = 0; index < COSIM_CSR_STATE_NUM; index++) begin
        if (state_event.csr_state_valid[index] !== 1'b0 &&
            state_event.csr_state_valid[index] !== 1'b1)
          cfg.reporter.fatal($sformatf(
              "[COSIM] csr_state_valid[%0d] is X/Z", index));
        if (state_event.csr_state_valid[index] !== 1'b1)
          continue;

        if (^state_event.csr_state_addr[index] === 1'bx ||
            ^state_event.csr_state[index] === 1'bx)
          cfg.reporter.fatal($sformatf(
              "[COSIM] valid CSR entry contains X/Z index=%0d", index));

        for (int previous = 0; previous < index; previous++) begin
          if (state_event.csr_state_valid[previous] === 1'b1 &&
              state_event.csr_state_addr[previous] ==
                  state_event.csr_state_addr[index])
            cfg.reporter.fatal($sformatf(
                "[COSIM] duplicate CSR address addr=0x%03h entries=%0d,%0d",
                state_event.csr_state_addr[index], previous, index));
        end

        csr_addr = state_event.csr_state_addr[index];
        ref_value = reference.get_csr(csr_addr);
        if (state_event.csr_state[index] !== ref_value)
          cfg.reporter.diagnostic($sformatf(
              "[COSIM][CSR_MISMATCH] cycle=%0d addr=0x%03h dut=0x%016h ref=0x%016h",
              cycle_count, state_event.csr_state_addr[index],
              state_event.csr_state[index], ref_value));
        csr_count++;
      end
    end

    if (state_event.csr_event_valid !== 1'b0 &&
        state_event.csr_event_valid !== 1'b1)
      cfg.reporter.fatal("[COSIM] csr_event_valid is X/Z in architectural state event");
    if (state_event.csr_event_valid === 1'b1) begin
      if (^state_event.csr_event_addr === 1'bx ||
          ^state_event.csr_event_wdata === 1'bx ||
          ^state_event.csr_event_rdata === 1'bx)
        cfg.reporter.fatal("[COSIM] valid CSR event contains X/Z");
      cfg.print_tb(3, $sformatf(
          "[COSIM][CSR_EVENT] cycle=%0d addr=0x%03h wdata=0x%016h rdata=0x%016h",
          cycle_count, state_event.csr_event_addr,
          state_event.csr_event_wdata, state_event.csr_event_rdata));
    end

    cfg.print_tb(3, $sformatf(
        "[COSIM][ARCH_STATE] cycle=%0d int_arf=%0d fp_arf=%0d csr_valid=%0b csr_entries=%0d",
        cycle_count, COSIM_ARF_REG_NUM, COSIM_ARF_REG_NUM,
        state_event.csr_valid, csr_count));
    if (diff != "") begin
      context_event = '0;
      if (committed_events.size() != 0)
        context_event = committed_events[committed_events.size()-1];
`ifdef ORBE_EXTERNAL_MNEMONICS
      mnemonic = isa_dpi_mnemonic_name(context_event.mnemonic);
`else
      mnemonic = "unknown";
`endif
      queue_mismatch("AT COMMIT", diff, context_event);
    end
  endtask

`ifdef ORBE_DUT_RTL_CORE
  // Environment-provided cycle counters. See docs/COSIM_COUNTERS.md.
  //
  // The reference advances one instruction per DUT commit: it derives the
  // retirement count exactly but has no notion of time, so mcycle/cycle would
  // differ on every read and bury every other comparison. We therefore hand the
  // DUT's retired value to the model just before the model executes the reading
  // instruction. ev.result is the DUT's rd writeback for this instruction, i.e.
  // the counter value sampled in the execute stage, so the three-cycle gap
  // between execute and commit needs no fudge factor here.
  //
  // Guard rails:
  //   * only SYSTEM-format CSR reads of 0xB00 (mcycle) / 0xC00 (cycle); the model
  //     refuses every other address as well (defence in depth);
  //   * only when rd != x0, so a discarded read cannot overwrite the model's
  //     counter with a don't-care value;
  //   * +NO_COUNTER_INJECT=1 disables the channel (negative control).
  task automatic inject_counter_csr(cosim_reference_backend reference,
                                    cosim_commit_event_t ev);
    logic [31:0] inst;
    logic [11:0] csr_addr;
    int rc;
    if (!cfg.counter_inject_en) return;
    inst = ev.expanded_inst;
    if (inst[6:0] != 7'b1110011) return;      // SYSTEM opcode only
    if (inst[14:12] == 3'b000) return;        // ECALL/EBREAK/MRET/SRET/WFI
    if (!ev.rd_write_enable) return;          // rd == x0: no architectural read
    csr_addr = inst[31:20];
    if (csr_addr != 12'hB00 && csr_addr != 12'hC00) return;
    if ($test$plusargs("COUNTER_TRACE"))
      cfg.reporter.diagnostic($sformatf(
          "[COUNTER_TRACE] before pc=%h inst=%h result=%h model_mcycle=%h",
          ev.pc, inst, ev.result, reference.get_csr(12'hB00)));
    rc = reference.set_counter_csr(csr_addr, ev.result);
    if ($test$plusargs("COUNTER_TRACE"))
      cfg.reporter.diagnostic($sformatf(
          "[COUNTER_TRACE] after  pc=%h model_mcycle=%h",
          ev.pc, reference.get_csr(12'hB00)));
    if (rc != ISA_COSIM_API_PASS)
      cfg.reporter.fatal($sformatf(
          "[COSIM][COUNTER_INJECT] csr=0x%03h value=0x%016h rejected rc=%0d",
          csr_addr, ev.result, rc));
    counter_injected++;
    // Route-2 bookkeeping: remember every value this environment handed to the
    // model, so the dside store path can recognise a store of that value.
    if (cfg.injected_counter_vals.size() >= 64) cfg.injected_counter_vals.pop_front();
    cfg.injected_counter_vals.push_back(ev.result);
    counter_read_ticket = 1'b1;
  endtask

  longint unsigned counter_injected;
  // Set for the single ticket whose instruction reads an environment-provided
  // counter. See docs/COSIM_COUNTERS.md.
  bit counter_read_ticket;

  // Debug snapshot of the model at the last commit step (temporary).

  // The model executes an instruction when the DUT commits it, so its
  // architectural destination register right after the step is the value that
  // instruction wrote. The write-back-time snapshot in ref_result is taken
  // before that step and can be stale (e.g. a result that consumes a
  // counter read the model only sees at commit).
  longint unsigned commit_rd_val;
  int unsigned     commit_rd_idx;
  bit              commit_rd_is_fp;

  // Once the program's terminal tohost store commits, the DUT runs the exit
  // code (poll fromhost / spin). That code is not architectural behaviour and
  // the HTIF answer becomes visible to the DUT one poll later than to the
  // step model, so comparing it would flag a timing artefact, not a bug.
  bit              terminal_store_drained;
  longint unsigned terminal_store_pc;
  int unsigned     terminal_store_rob;
  bit              post_terminal_compare_off;

  // Read operands before the ISA step, then check the actual next PC after it.
  // This also handles branches whose taken target equals their fall-through PC.
  task automatic step_core_commit(cosim_reference_backend reference,
                                  cosim_commit_event_t ev, output longint unsigned pc);
    logic [31:0] inst;
    logic [6:0] op;
    bit link_rd, link_rs, taken;
    longint unsigned lhs, rhs;
    core_training_t expected;
    inst = ev.expanded_inst;
    op = inst[6:0];
    if (post_terminal_compare_off) begin
      reference.step_one(pc);
      return;
    end
    if (!(op inside {7'h63, 7'h67, 7'h6f})) begin
      reference.step_one(pc);
      return;
    end
    taken = 1;
    if (op == 7'h63) begin
      lhs = reference.get_gpr(inst[19:15]);
      rhs = reference.get_gpr(inst[24:20]);
      case (inst[14:12])
        3'h0: taken = lhs == rhs;
        3'h1: taken = lhs != rhs;
        3'h4: taken = $signed(lhs) < $signed(rhs);
        3'h5: taken = $signed(lhs) >= $signed(rhs);
        3'h6: taken = lhs < rhs;
        3'h7: taken = lhs >= rhs;
        default: cfg.reporter.fatal("Reserved conditional branch retired");
      endcase
    end
    reference.step_one(pc);
    link_rd = inst[11:7] inside {5'd1, 5'd5};
    link_rs = inst[19:15] inside {5'd1, 5'd5};
    expected.valid = 1;
    expected.pc = pc;
    expected.target = reference.get_pc();
    expected.taken = taken;
    expected.is_rvc = ev.is_rvc;
    expected.is_call = op != 7'h63 && link_rd;
    expected.is_ret = op == 7'h67 && link_rs && (!link_rd || inst[11:7] != inst[19:15]);
    case (op)
      7'h63: expected.kind = fe_pkg::BR_COND;
      7'h6f: expected.kind = link_rd ? fe_pkg::BR_CALL : fe_pkg::BR_JAL;
      default: case ({expected.is_call,expected.is_ret})
        2'b11: expected.kind = fe_pkg::BR_POPPUSH;
        2'b10: expected.kind = fe_pkg::BR_INDCALL;
        2'b01: expected.kind = fe_pkg::BR_RET;
        2'b00: expected.kind = fe_pkg::BR_IND;
      endcase
    endcase
    if (ev.training !== expected)
      cfg.reporter.fatal($sformatf(
          "[CORE_TRAINING] inst=%h dut/ref pc=%h/%h target=%h/%h kind=%d/%d taken=%b/%b rvc=%b/%b call=%b/%b ret=%b/%b",
          inst, ev.training.pc, expected.pc, ev.training.target, expected.target,
          ev.training.kind, expected.kind, ev.training.taken, expected.taken,
          ev.training.is_rvc, expected.is_rvc, ev.training.is_call, expected.is_call,
          ev.training.is_ret, expected.is_ret));
    checked_branches++;
  endtask

  longint unsigned checked_branches;
`endif

  // One summary line for the environment-provided counter channel, printed at
  // the end of the run by cosim_agent.finish_model(). A zero count is printed
  // too: it is the evidence that a run did not need the hook.
  task report_counter_injection();
`ifdef ORBE_DUT_RTL_CORE
    $display("[COSIM][COUNTER_INJECT] enabled=%0b injected=%0d",
             cfg.counter_inject_en, counter_injected);
`else
    $display("[COSIM][COUNTER_INJECT] enabled=0 injected=0");
`endif
  endtask

  task check_cycle(cosim_reference_backend reference);
    cosim_commit_ticket ticket;
    cosim_commit_event_t commit_event;
    cosim_arch_state_event_t state_event;
    longint unsigned ref_pc;
    bit cycle_end_seen;
    bit had_level1_mismatch;

    if (!initialized)
      cfg.reporter.fatal("[COSIM] check_cycle called before adapter initialization");
    if (reference == null)
      cfg.reporter.fatal("[COSIM] check_cycle requires a reference backend");
    dut_exit_consumed = 1'b0;

    // The architectural-state mailbox is the synchronization point for one
    // BE sampling cycle. Blocking here avoids sampling before BE has started
    // its first cycle, and also prevents a commit event from being paired
    // with the previous cycle's state snapshot.
    arch_state_events.get(state_event);

    cycle_end_seen = 1'b0;
    while (!cycle_end_seen) begin
      // BE places the cycle delimiter before publishing the corresponding
      // state snapshot. Blocking get therefore cannot race the producer, and
      // future-cycle events remain in the mailbox for the next snapshot.
      commit_events.get(commit_event);
      if (commit_event.level2_mismatch) begin
        pending_level2_mismatch = 1'b1;
        pending_level2_label = (commit_event.exception_valid &&
                                !commit_event.commit_valid)
            ? "NO COMMIT" : "AT COMMIT";
      end
      if ((commit_event.kind == COSIM_EVENT_RECOVERY) &&
          (commit_event.recovery_kind == ORBE_RECOVERY_INTERRUPT)) begin
        // Interrupt delivery. Nothing retires and there is no faulting pc, so
        // there is nothing to compare and no step to make up. The independent
        // reference only has to take the same interrupt, otherwise every commit
        // that follows (the handler at the vector) lines up against the wrong
        // instruction.
`ifdef ORBE_DUT_RTL_CORE
        if (commit_event.pc !== reference.get_pc())
          cfg.reporter.fatal($sformatf("Interrupt at incorrect boundary epc=%h", commit_event.pc));
`endif
        if (!reference.take_interrupt(commit_event.ref_redirect_pc))
          cfg.reporter.fatal($sformatf(
              "[COSIM][RECOVERY_INTERRUPT] cycle=%0d: reference did not take the interrupt the DUT took (dut redirect_pc=0x%016h)",
              cycle_count, commit_event.ref_redirect_pc));
      end else if (commit_event.kind == COSIM_EVENT_COMMIT) begin
        //cfg.print_tb(1, $sformatf(
        //    "[COSIM][EVENT_RX] cycle=%0d group=%0d rob=%0d ref_result=0x%016h ref_rd_idx=%0d ref_rd_fp=%0d ref_recovery_kind=%0d ref_redirect_pc=0x%016h",
        //    cycle_count, commit_event.group, commit_event.rob_idx,
        //    commit_event.ref_result, commit_event.ref_rd_idx,
        //    commit_event.ref_rd_is_fp, commit_event.ref_recovery_kind,
        //    commit_event.ref_redirect_pc));
        // BE publishes events in architectural group order. The independent
        // model advances exactly once for each valid commit event.
        if (terminal_store_drained &&
            (commit_event.pc == terminal_store_pc) &&
            (commit_event.rob_idx == terminal_store_rob))
          post_terminal_compare_off = 1'b1;
        ticket = new();
        counter_read_ticket = 1'b0;
        ticket.sequence_id = sequence_count++;
        ticket.cycle = cycle_count;
        ticket.lane = commit_event.group;
        ticket.pc = commit_event.pc;
        ticket.rob_idx = commit_event.rob_idx;
        ticket.result = commit_event.result;
        ticket.rd_idx = commit_event.rd_idx;
        ticket.rd_is_fp = commit_event.rd_is_fp;
        ticket.rd_write_enable = commit_event.rd_write_enable;
        ticket.fflags = commit_event.fflags;
        ticket.mnemonic = commit_event.mnemonic;
        ticket.ref_result = commit_event.ref_result;
        ticket.ref_rd_idx = commit_event.ref_rd_idx;
        ticket.ref_rd_is_fp = commit_event.ref_rd_is_fp;
        ticket.redirect_valid = commit_event.redirect_valid;
        ticket.redirect_pc = commit_event.redirect_pc;
        ticket.recovery_kind = commit_event.recovery_kind;
        ticket.ref_redirect_pc = commit_event.ref_redirect_pc;
        ticket.ref_recovery_kind = commit_event.ref_recovery_kind;
`ifdef ORBE_DUT_RTL_CORE
        inject_counter_csr(reference, commit_event);
        step_core_commit(reference, commit_event, ref_pc);
        // The model executes a memory instruction when the DUT retires it, but
        // ref_result is sampled at DUT writeback (see be_agent), so for an
        // instruction whose rd comes from a memory access ref_result can be
        // stale. Compare the rd against the model's register at commit time.
        commit_rd_idx   = ticket.rd_idx;
        commit_rd_is_fp = ticket.rd_is_fp;
        commit_rd_val   = ticket.rd_is_fp ? reference.get_fpr(ticket.rd_idx)
                                          : reference.get_gpr(ticket.rd_idx);
`else
        reference.step_one(ref_pc);
`endif
        ticket.ref_pc = ref_pc;
        compare_ticket(ticket);
        committed_events.push_back(commit_event);
        consume_pending_mem_store(commit_event);
      end else if (commit_event.kind == COSIM_EVENT_MEM_STORE) begin
        // A memory store is normally an observation attached to an ordinary
        // ROB commit and must not advance the reference twice. A terminal
        // tohost store can set model exit before its ROB commit is observable,
        // so that event consumes the missing reference step.
        cfg.print_tb(3, $sformatf(
            "[COSIM][MEM_STORE] order=%0d vaddr=0x%016h data=0x%016h mask=0x%02h pc=0x%016h rob=%0d terminal=%0b",
            commit_event.order, commit_event.vaddr, commit_event.data,
            commit_event.mask, commit_event.pc, commit_event.rob_idx,
            commit_event.terminal));
        if (commit_event.terminal) begin
          terminal_store_drained = 1'b1;
          terminal_store_pc      = commit_event.pc;
          terminal_store_rob     = commit_event.rob_idx;
        end
        if (!commit_was_seen(commit_event))
          pending_mem_store_events.push_back(commit_event);
      end else if (commit_event.kind == COSIM_EVENT_DUT_EXIT) begin
        // The shared model can report exit immediately after storeCommit and
        // before the corresponding ROB commit pulse is observable. Any
        // memory store still unmatched here is therefore the terminal store
        // that must advance the independent reference exactly once.
        while (pending_mem_store_events.size() != 0) begin
          cosim_commit_event_t terminal_store;
          terminal_store = pending_mem_store_events.pop_front();
          step_terminal_mem_store(reference, terminal_store);
        end
        if (!reference.is_to_exit())
          cfg.reporter.fatal($sformatf(
              "[COSIM] DUT exited but reference did not reach tohost after %0d commit tickets",
              sequence_count));
        dut_exit_consumed = 1'b1;
      end else if (commit_event.kind == COSIM_EVENT_RECOVERY) begin
        string diff;
        string mnemonic;
        string event_label;
        diff = "";
        // An exception with no RTL commit pulse still consumes one
        // architectural instruction in the independent reference.  Advance
        // it here so the faulting PC is compared and the following commit
        // remains aligned.  A same-cycle commit+redirect was already stepped
        // by its COSIM_EVENT_COMMIT and must not step again.
        if (commit_event.exception_valid && !commit_event.commit_valid) begin
          reference.step_one(ref_pc);
          commit_event.ref_pc = ref_pc;
        end
`ifdef ORBE_DUT_RTL_CORE
        if (commit_event.exception_valid) begin
          int cause_csr;
          cause_csr = reference.get_priv() == 3 ? 'h342 : 'h142;
          if (reference.get_csr(cause_csr) !== 64'(commit_event.exception_cause) ||
              reference.get_csr(cause_csr+1) !== commit_event.exception_tval ||
              reference.get_pc() !== commit_event.redirect_pc)
            cfg.reporter.fatal($sformatf("Trap mismatch epc=%h cause=%h tval=%h vector=%h",
                commit_event.pc, commit_event.exception_cause, commit_event.exception_tval,
                commit_event.redirect_pc));
        end
`endif
        if (commit_event.pc !== commit_event.ref_pc)
          diff = {diff, $sformatf("pc=0x%016h (dut), 0x%016h (ref); ",
                                  commit_event.pc, commit_event.ref_pc)};
        if (commit_event.exception_valid &&
            commit_event.exception_cause !== commit_event.ref_exception_cause)
          diff = {diff, $sformatf("exception_cause=0x%016h (dut), 0x%016h (ref); ",
                                  commit_event.exception_cause,
                                  commit_event.ref_exception_cause)};
        if (commit_event.exception_valid &&
            commit_event.exception_tval !== commit_event.ref_exception_tval)
          diff = {diff, $sformatf("exception_tval=0x%016h (dut), 0x%016h (ref); ",
                                  commit_event.exception_tval,
                                  commit_event.ref_exception_tval)};
        if (commit_event.redirect_valid &&
            commit_event.redirect_pc !== commit_event.ref_redirect_pc)
          diff = {diff, $sformatf("redirect_pc=0x%016h (dut), 0x%016h (ref); ",
                                  commit_event.redirect_pc,
                                  commit_event.ref_redirect_pc)};
        if (commit_event.redirect_valid &&
            commit_event.recovery_kind !== commit_event.ref_recovery_kind)
          diff = {diff, $sformatf("recovery_kind=%0d (dut), %0d (ref); ",
                                  commit_event.recovery_kind,
                                  commit_event.ref_recovery_kind)};
        if (diff != "") begin
          event_label = (commit_event.exception_valid && !commit_event.commit_valid)
              ? "NO COMMIT" : "AT COMMIT";
`ifdef ORBE_EXTERNAL_MNEMONICS
          mnemonic = isa_dpi_mnemonic_name(commit_event.mnemonic);
`else
          mnemonic = "unknown";
`endif
          queue_mismatch(event_label, diff, commit_event);
        end
      end else if (commit_event.kind == COSIM_EVENT_CYCLE_END) begin
        cycle_end_seen = 1'b1;
      end else begin
        cfg.reporter.fatal($sformatf(
            "[COSIM] unsupported observation event kind=%0d",
            commit_event.kind));
      end
    end

    // All commit events are now from the same sampled cycle, so compare the
    // DUT snapshot against the reference after advancing it for those commits.
    compare_arch_state(reference, state_event);
    had_level1_mismatch = pending_mismatch_valid;
    emit_pending_mismatch();
    if (pending_level2_mismatch) begin
      if (!had_level1_mismatch)
        cfg.reporter.diagnostic($sformatf(
            "[COSIM] [%s] cycle=%0d; Level-1 fields match; Level-2 mismatch pending",
            pending_level2_label, cycle_count));
      cfg.reporter.fatal($sformatf(
          "[COSIM][LEVEL2_MISMATCH] cycle=%0d; Level-1 and Level-2 logs emitted",
          cycle_count));
    end
    pending_level2_mismatch = 1'b0;
    pending_level2_label = "AT COMMIT";
    cycle_count++;
  endtask
endclass
