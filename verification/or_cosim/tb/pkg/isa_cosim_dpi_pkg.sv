// [This file] DPI boundary of the golden instance (second handle family)
// DPI declarations for the independent, step-driven cosim reference model.
// These functions intentionally use a separate C++ handle from isa_dpi_pkg.
package isa_cosim_dpi_pkg;
  localparam int ISA_COSIM_API_PASS = 0;
  localparam int ISA_COSIM_API_FAIL = -1;

  import "DPI-C" function int isa_cosim_dpi_create(
    input longint unsigned core_num,
    input longint unsigned rob_size
  );
  import "DPI-C" function void isa_cosim_dpi_destroy();

  import "DPI-C" function int isa_cosim_dpi_load_config(
    input string yaml_path
  );
  import "DPI-C" function int isa_cosim_dpi_load_elf(
    input string elf_path
  );
  import "DPI-C" function void isa_cosim_dpi_add_arg(
    input string arg
  );
  import "DPI-C" function int isa_cosim_dpi_finalize_config();
  import "DPI-C" function byte unsigned isa_cosim_dpi_is_config_ready();

  import "DPI-C" function void isa_cosim_dpi_step(
    input longint signed steps
  );
  // Take a pending interrupt on the golden instance. The reference is stepped
  // one instruction per DUT commit, so it cannot know when an interrupt is due;
  // the checker tells it when the DUT's recovery observation says so.
  import "DPI-C" function void isa_cosim_dpi_check_interrupt();
  import "DPI-C" function int isa_cosim_dpi_take_interrupt(
    input int unsigned model_core_id,
    output longint unsigned next_pc,
    output byte unsigned redirect
  );
  import "DPI-C" function byte unsigned isa_cosim_dpi_is_to_exit();
  import "DPI-C" function byte unsigned isa_cosim_dpi_is_good();

  import "DPI-C" function longint unsigned isa_cosim_dpi_get_gpr(
    input int unsigned model_core_id,
    input shortint unsigned index
  );

  import "DPI-C" function longint unsigned isa_cosim_dpi_get_fpr(
    input int unsigned model_core_id,
    input shortint unsigned index
  );

  import "DPI-C" function longint unsigned isa_cosim_dpi_get_csr(
    input int unsigned model_core_id,
    input shortint unsigned csr_index
  );

  import "DPI-C" function byte unsigned isa_cosim_dpi_get_priv(input int unsigned model_core_id);
  import "DPI-C" function longint unsigned isa_cosim_dpi_get_committed_pc(
    input int unsigned model_core_id
  );
  // Environment-provided cycle counters. The checker hands the DUT's retired
  // mcycle/cycle value to the model right before stepping a read of it; the
  // model refuses any other CSR address. This exists because a step-accurate
  // reference cannot derive time, and an unaligned mcycle used to block every
  // other comparison. Scope: docs/COSIM_COUNTERS.md
  import "DPI-C" function int isa_cosim_dpi_set_counter_csr(
    input int unsigned model_core_id,
    input int unsigned csr_addr,
    input longint unsigned value
  );
  // Drop the cosim reference's LR/SC reservation (mirrors the DUT's flush clear)
  import "DPI-C" function int isa_cosim_dpi_clear_mem_reserve(
    input int unsigned model_core_id
  );
  // 8-byte physical read of the golden instance (used by the TB-side HTIF host mirror)
  import "DPI-C" function longint unsigned isa_cosim_dpi_read_mem(
    input longint unsigned addr
  );
endpackage
