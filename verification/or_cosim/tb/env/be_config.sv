// [This file] plusargs configuration
class be_config;
  localparam int unsigned DEFAULT_ISSUE_WIDTH = 2;
  int unsigned issue_width;
  int unsigned verbosity;
  string test_name;
  int unsigned timeout_cycles;
  int unsigned smoke_wait_cycles;
  int unsigned cache_load_return_delay_cycles;
  int unsigned cache_store_done_delay_cycles;
  int unsigned reporter_error_fatal_threshold;
  bit cosim_enable;
  int unsigned cosim_level;
  string cosim_backend;
  int unsigned cosim_reference_rob_size;
  // Set by the cache agent as it leaves run().  The BE worker is the only producer of
  // the model-phase counter that the cache agent blocks on every cycle, so the BE
  // worker must outlive it: returning first would leave the counter frozen and the
  // cache agent waiting forever, which in turn keeps the fork/join in be_tb_top from
  // ever completing.
  bit cosim_ob_log; // Per-commit text only; observation/comparison remain active.
  // Environment-provided cycle counters (mcycle/cycle), see docs/COSIM_COUNTERS.md.
  bit counter_inject_en;
  // Route-2 counter-store fix (see docs/COSIM_COUNTERS.md).  The reference is
  // advanced one instruction per commit, but a store's model memory write runs
  // at drain time, which can precede the commit of the older instruction that
  // produced its data.  When that producer read mcycle/cycle, model memory keeps
  // a value the DUT never had.  The environment already hands the DUT's retired
  // counter value to the model; this closes the remaining gap by writing the
  // DUT's own store bytes into model memory, but only for bytes that equal one
  // of those injected values.  Every application is logged.
  bit                counter_store_fix_en;
  longint unsigned   injected_counter_vals[$];
  int unsigned       counter_store_total;
  bit cache_finished;
  // Set while the cache agent has host-owned loads whose model execution is
  // deferred until the golden HTIF response is visible.  The BE worker must not
  // mark those LSU entries executed (and so must not advance younger model
  // instructions) until the cache agent flushes the queue at a later posedge.
  bit htif_defer_pending;
  // Set by the BE worker once every rob it still had in flight after the model exit has
  // committed.  At that point nothing downstream of the LSU is needed any more, so the
  // cache agent may withdraw even if the DUT is still running (riscv-tests end in a
  // `write_tohost` spin loop, which a real core never leaves on its own).
  bit be_exit_commits_done;
  be_reporter reporter;

  function new();
    issue_width = DEFAULT_ISSUE_WIDTH;
    verbosity = 1;
    test_name = "elf";
    timeout_cycles = 2000000;
    smoke_wait_cycles = 1000;
    cache_load_return_delay_cycles = 0;
    cache_store_done_delay_cycles = 0;
    // [R9] Default 1: the first divergence (the checker's [AT COMMIT] summary is counted via mismatch_pair) is fatal.
    // Previously default 0 (unlimited); the first rtl_v1 run kept erroring until timeout: 88,198 PC_MISMATCH, 2.25M log lines.
    // To see later behavior, lift it with +ERROR_LIMIT=0. The agent kind has 216 cases with zero errors, unaffected.
    reporter_error_fatal_threshold = 1;
    cosim_enable = 1'b0;
    cosim_level = 1;
    cosim_backend = "isa_step";
    cosim_reference_rob_size = 16;
    cosim_ob_log = 1'b1;
    // Environment-provided cycle counters: the checker feeds the DUT's retired
    // mcycle/cycle value into the reference before it steps a read of one. A
    // step-accurate model cannot derive time, and an unaligned mcycle used to
    // block every other comparison. Scope, whitelist and the compensating RTL
    // checks: docs/COSIM_COUNTERS.md and tb/top/core_counter_checks.svh.
    // +NO_COUNTER_INJECT=1 restores the strict behaviour (negative control).
    counter_inject_en = 1'b1;
    counter_store_fix_en = 1'b1;
    counter_store_total = 0;
    cache_finished = 1'b0;
    htif_defer_pending = 1'b0;
    be_exit_commits_done = 1'b0;
    reporter = new("BE_TB", verbosity);
  endfunction

  function void print_fe(int unsigned level, string message);
    reporter.print(level, message);
  endfunction

  function void print_be(int unsigned level, string message);
    reporter.print(level, message);
  endfunction

  function void print_cache(int unsigned level, string message);
    reporter.print(level, message);
  endfunction

  function void print_tb(int unsigned level, string message);
    reporter.print(level, message);
  endfunction

  function void apply_plusargs();
    int value;
    string value_string;

    if ($value$plusargs("VERBOSITY=%d", value)) verbosity = value;
    if ($value$plusargs("TEST=%s", value_string)) test_name = value_string;
    if ($value$plusargs("SIM_TIMEOUT_CYCLES=%d", value)) timeout_cycles = value;
    if ($value$plusargs("SMOKE_WAIT_CYCLES=%d", value))
      smoke_wait_cycles = value;
    if ($value$plusargs("CACHE_LOAD_RETURN_DELAY_CYCLES=%d", value)) begin
      if (value < 0)
        reporter.fatal($sformatf("CACHE_LOAD_RETURN_DELAY_CYCLES must be non-negative; got %0d",
                                 value));
      else
        cache_load_return_delay_cycles = value;
    end
    if ($value$plusargs("CACHE_STORE_DONE_DELAY_CYCLES=%d", value)) begin
      if (value < 0)
        reporter.fatal($sformatf("CACHE_STORE_DONE_DELAY_CYCLES must be non-negative; got %0d",
                                 value));
      else
        cache_store_done_delay_cycles = value;
    end
    if ($value$plusargs("ISSUE_WIDTH=%d", value)) issue_width = value;
    if ($value$plusargs("ERROR_LIMIT=%d", value)) begin
      if (value < 0)
        reporter.fatal($sformatf("ERROR_LIMIT must be non-negative; got %0d",
                                 value));
      else
        reporter_error_fatal_threshold = value;
    end
    if ($value$plusargs("COSIM_OB_LOG=%d", value)) cosim_ob_log = (value != 0);
    if ($test$plusargs("NO_COUNTER_INJECT")) counter_inject_en = 1'b0;
    if ($test$plusargs("NO_COUNTER_STORE_FIX")) counter_store_fix_en = 1'b0;
    if ($value$plusargs("COSIM_ENABLE=%d", value)) cosim_enable = (value != 0);
    if ($value$plusargs("COSIM_LEVEL=%d", value)) cosim_level = value;
    if ($value$plusargs("COSIM_BACKEND=%s", value_string)) cosim_backend = value_string;
    if ($value$plusargs("COSIM_REFERENCE_ROB_SIZE=%d", value)) begin
      if (value < 1)
        reporter.fatal($sformatf(
            "COSIM_REFERENCE_ROB_SIZE must be non-zero; got %0d", value));
      else
        cosim_reference_rob_size = value;
    end

  endfunction

  function void validate_verbosity(string name, int unsigned value);
    if ((value < 1) || (value > 3))
      reporter.fatal($sformatf("%s must be 1, 2, or 3; got %0d", name, value));
  endfunction

  function void validate(int unsigned compiled_issue_width);
    validate_verbosity("verbosity", verbosity);
    if (issue_width != compiled_issue_width)
      reporter.fatal($sformatf("issue_width=%0d does not match compiled issue width=%0d",
                               issue_width, compiled_issue_width));
    if (smoke_wait_cycles == 0)
      reporter.fatal("smoke_wait_cycles must be non-zero");
    if (timeout_cycles == 0)
      reporter.fatal("timeout_cycles must be non-zero");
    if (cosim_reference_rob_size == 0)
      reporter.fatal("cosim_reference_rob_size must be non-zero");
    if ((cosim_level < 1) || (cosim_level > 2))
      reporter.fatal($sformatf("COSIM_LEVEL must be 1 or 2; got %0d", cosim_level));
    if (cosim_enable && (test_name != "elf"))
      reporter.fatal("COSIM_ENABLE requires TEST=elf");
    if (cosim_enable && (cosim_backend != "isa_step"))
      reporter.fatal($sformatf("unsupported COSIM_BACKEND=%s; use isa_step", cosim_backend));
    reporter.configure(verbosity, 1'b1, reporter_error_fatal_threshold);
  endfunction

  function void print();
    print_tb(1, "---------------- BE verification config ----------------");
    print_tb(1, $sformatf("test=%s issue_width=%0d timeout_cycles=%0d smoke_wait_cycles=%0d cache_load_return_delay_cycles=%0d cache_store_done_delay_cycles=%0d reporter_error_fatal_threshold=%0d cosim_enable=%0b cosim_level=%0d cosim_backend=%s cosim_reference_rob_size=%0d",
                          test_name, issue_width, timeout_cycles, smoke_wait_cycles,
                          cache_load_return_delay_cycles, cache_store_done_delay_cycles,
                          reporter_error_fatal_threshold,
                          cosim_enable, cosim_level, cosim_backend,
                          cosim_reference_rob_size));
    print_tb(1, $sformatf("verbosity: global=%0d", verbosity));
    print_tb(1, "----------------------------------------------------------");
  endfunction
endclass
