// WFI permits clock gating after each transaction owner has drained.
module or_sleep_ctrl (
  input  logic be_wfi_wait,
  input  logic fe_idle,
  input  logic cache_idle,
  input  logic noc_idle,
  input  logic mmu_idle,
  output logic sleep
);
  assign sleep = be_wfi_wait && fe_idle && cache_idle && noc_idle && mmu_idle;
endmodule
