// [This file] Counter checks that pay for the environment-provided mcycle/cycle.
//
// docs/COSIM_COUNTERS.md hands the DUT's retired mcycle/cycle value to the
// reference right before it steps an instruction that reads one, because a
// step-accurate model cannot derive time and an unaligned counter used to block
// every other comparison. That deliberately removes the cycle counter from the
// cosim comparison, so the counter itself is checked here instead -- purely
// against the RTL, with no model value involved:
//
//   * mcycle_q advances by exactly one every cycle (the architectural
//     definition of "cycles"); the only exception is a committed CSR write of
//     0xB00, which the RTL applies after the increment on the same edge;
//   * minstret_q advances by the number of instructions committed on that edge
//     (commit_count). minstret is architectural, so cosim still compares it;
//     this check catches the counter drifting even when no testcase reads it;
//   * mcountinhibit is not implemented (the counters never freeze), so no test
//     can hide a drift behind it.
//
// Cycle==mcycle and instret==minstret need no assertion: the read mux returns
// mcycle_q/minstret_q for both addresses (system_instruction_handler.sv, the
// ADDR_CYCLE / ADDR_INSTRET arms).
//
// The core reset is `rstn & v5_boot_ready`, not the TB's rstn: between the two
// the counters are legitimately frozen, so both properties are gated by the
// core's own reset pin.
//
// Run them by building with NO_SYNTHESIS=1 VERILATOR_EXTRA_FLAGS=--assert.

`ifndef ORBE_CORE_COUNTER_CHECKS_SVH
`define ORBE_CORE_COUNTER_CHECKS_SVH

  // $past is only meaningful from the second cycle after the core leaves reset.
  bit counter_checks_armed;
  always_ff @(posedge clk)
    counter_checks_armed <= u_core.rst_n;

  // mcycle += 1 every cycle, unless a committed write of mcycle lands here.
  property p_mcycle_steps_every_cycle;
    @(posedge clk) disable iff (!u_core.rst_n || !counter_checks_armed)
      (`BE_SCOPE.u_system_instruction_handler.mcycle_q ==
       $past(`BE_SCOPE.u_system_instruction_handler.mcycle_q) + 64'd1)
      || $past(`BE_SCOPE.u_system_instruction_handler.apply_fire &&
               (`BE_SCOPE.u_system_instruction_handler.stage_addr_q == 12'hB00));
  endproperty

  assert property (p_mcycle_steps_every_cycle)
    else $fatal(1, "[CORE_COUNTERS] mcycle_q changed by something other than +1 (not a written cycle)");

  // minstret += commit_count every cycle, unless a committed write lands here.
  property p_minstret_tracks_commits;
    @(posedge clk) disable iff (!u_core.rst_n || !counter_checks_armed)
      (`BE_SCOPE.u_system_instruction_handler.minstret_q ==
       $past(`BE_SCOPE.u_system_instruction_handler.minstret_q) +
       $past(64'(`BE_SCOPE.commit_count)))
      || $past(`BE_SCOPE.u_system_instruction_handler.apply_fire &&
               (`BE_SCOPE.u_system_instruction_handler.stage_addr_q == 12'hB02));
  endproperty

  assert property (p_minstret_tracks_commits)
    else $fatal(1, "[CORE_COUNTERS] minstret_q did not advance by the retire count (not a written cycle)");

`endif
