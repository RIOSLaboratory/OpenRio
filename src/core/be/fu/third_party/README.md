# BE FU third-party operators

This directory contains the minimal extracted open-source operator bodies used
by the BE functional units.  Only the files actually compiled into the core are
kept here.

## CVA6 integer multiplier (MUL replacement)

- **Upstream repository:** OpenHW Group CVA6,
  `https://github.com/openhwgroup/cva6`
- **Upstream commit:** `bc70d82da186048a64b95060fb22f388895a2909`
- **Upstream source:** `core/multiplier.sv` (166 lines, SHA-256
  `f54116064f357c9ed34ead67a85153337df3c75ab2275a3d4ba08a7c7f264ef2`)
- **License:** Solderpad Hardware License v0.51 (SHL-0.51), see
  `http://solderpad.org/licenses/SHL-0.51`.  The original copyright/license
  header is retained verbatim at the top of `cva6_multiplier.sv`.
- **Files in this directory:**
  - `cva6_multiplier_pkg.sv` — minimal local `fu_op` enumeration containing
    only the RV64M multiply operations needed by the extracted unit.
  - `cva6_multiplier.sv` — extracted multiplier body.
- **Changes made for OpenRio:**
  1. Module renamed `multiplier` -> `cva6_multiplier` and placed in this
     `third_party/` directory.
  2. Removed the `ariane_pkg` / `config_pkg::cva6_cfg_t` configuration
     dependency.  `CVA6Cfg.XLEN` / `CVA6Cfg.TRANS_ID_BITS` became parameters
     `XLEN` (default 64) and `TRANS_ID_BITS` (default 1); `IS_XLEN64` is the
     constant expression `(XLEN == 64)`.
  3. Removed the optional RVB carry-less-multiply branch (`CLMUL`, `CLMULH`,
     `CLMULR` and `clmul*` registers); the BE MUL unit only needs RV64M
     `MUL`, `MULH`, `MULHU`, `MULHSU`, `MULW`.
  4. The signed/unsigned sign correction, single-cycle multiply expression,
     result mux and the one-entry output pipeline register are preserved
     unchanged from the upstream body.  No arithmetic or pipeline semantics
     were changed.
- **Integration:** `src/core/be/fu/mul_simple.sv` converts the BE `exe_subop`
  values combinationally to `cva6_multiplier_pkg::fu_op`, drives
  `mult_valid_i` with its own `issue_accept`, ties `trans_id_i` to zero, and
  uses the original two-count completion scheduler to keep the external
  `publish_offset=3` / issue-spacing contract unchanged.

## CVA6 serial divider (DIV replacement)

- **Upstream repository:** OpenHW Group CVA6,
  `https://github.com/openhwgroup/cva6`
- **Upstream commit:** `bc70d82da186048a64b95060fb22f388895a2909`
- **Upstream source:** `core/serdiv.sv` (SHA-256
  `7b4d4b0be7512ec025fd3f4cec4e140e2f4466115237dd244fabc6b2095425f6`)
- **License:** Solderpad Hardware License v0.51 (SHL-0.51), see
  `http://solderpad.org/licenses/SHL-0.51`.  The original 2018 ETH Zurich /
  University of Bologna copyright and license header is retained verbatim at
  the top of `cva6_serdiv.sv`.
- **Files in this directory:**
  - `cva6_serdiv.sv` — extracted 64-bit serial divider/remainder body.
- **Dependencies reused from existing third-party files:** `lzc` for leading
  zero count and `cf_math_pkg` are already provided by the CVFPU
  `common_cells` subset (`cvfpu/src/common_cells/src/lzc.sv`,
  `cvfpu/src/common_cells/src/cf_math_pkg.sv`) and are not duplicated here.
- **Changes made for OpenRio:**
  1. Module renamed `serdiv` -> `cva6_serdiv` and placed in this
     `third_party/` directory.
  2. Removed the `ariane_pkg` / `config_pkg` / `CVA6Cfg` configuration
     dependency.  `CVA6Cfg.XLEN` and `CVA6Cfg.TRANS_ID_BITS` became the
     parameters `WIDTH` (default 64) and `TRANS_ID_BITS` (default 1).
  3. Added the `STABLE_HANDSHAKE` parameter from the same upstream source
     revision (default `0`, matching CVA6); OpenRio instantiates it with `1`
     so the BE wrapper uses an ordinary valid&&ready input handshake.
  4. No divider algorithm, iteration count, result muxing or FSM behaviour
     was changed.  Only comments were added to record provenance.
- **Integration:** `src/core/be/fu/div_simple.sv` is a four-state wrapper
  (`IDLE/SEND/WAIT_RESULT/RESULT`) around `cva6_serdiv`.  It formats signed
  and unsigned `DIVW/DIVUW/REMW/REMUW` operands to 64 bits in the same way
  as CVA6 `core/mult.sv`, sign-extends W results back to XLEN, holds
  `request_valid`/`req_tag`/`req_result_data` in `ST_RESULT` until
  `winner_grant`, and uses `loser_hold` to keep `FU_ready` low while the
  completion request is retried.  Divider latency is variable and no longer
  the fixed 4-cycle `publish_offset` of the legacy combinational unit.

## CVFPU / FPnew (FPU replacement)

- **Upstream repository:** OpenHW Group CVFPU (`FPnew`),
  `https://github.com/openhwgroup/cvfpu`
- **Upstream commit:** `355c388ed0899643d41194aed22d3bd2c09e84b3`
  (`2026-07-24T12:01:59+02:00`, "Merge pull request #175 from
  IhsaneTahir/fix/div-sqrt")
- **Upstream sub-dependencies:**
  - `pulp-platform/common_cells` v1.21.0 subset:
    `include/common_cells/registers.svh`, `src/cf_math_pkg.sv`,
    `src/lzc.sv`, `src/rr_arb_tree.sv`.
  - DivSqrt: OpenC910 `ct_vfdsu_*` sources (selected by
    `DivSqrtSel=THMULTI`); clock cell `gated_clk_cell.v` from OpenE906.
- **License:** FPnew and common_cells files are under Solderpad Hardware
  License v0.51 (`cvfpu/LICENSE.solderpad`); T-Head OpenC910 `ct_vfdsu_*`
  and E906 `gated_clk_cell.v` are under Apache License 2.0
  (`cvfpu/LICENSE.apache`). The upstream `README.license.md` is retained.
- **Files in this directory:** `cvfpu/` contains the FPnew `src/fpnew_*.sv`
  subset (11 files), the common_cells subset (4 files), the OpenC910 THMULTI
  vendor files (11 `ct_vfdsu_*` files) and `gated_clk_cell.v`. The complete
  file list and upstream details are in `cvfpu/README.md`.
- **Configuration used by `fpu_simple`:** `Width=64`, `EnableVectors=0`,
  `EnableNanBox=1`, `FpFmtMask=RVF|RVD`, `IntFmtMask=INT32|INT64`,
  `DivSqrtSel=THMULTI`, `PipeRegs=1` (all groups), `PipeConfig=BEFORE`,
  `TagType=logic[TAG_W-1:0]`, `TrueSIMDClass=0`, `EnableSIMDMask=0`.
- **Changes made for OpenRio:** Directory layout was flattened; unused files
  and divsqrt variants (`fpnew_divsqrt_th_32.sv`, `fpnew_divsqrt_multi.sv`,
  `fpnew_fma_multi.sv`, E906 `pa_fdsu_*`/`pa_fpu_*`) were omitted; one
  non-ASCII section-sign character in a `cf_math_pkg.sv` comment was
  normalized to `?`. No RTL content was edited.
- **Integration:** `src/core/be/fu/fpu_simple.sv` instantiates `fpnew_top`
  inside a four-state handshake wrapper (`IDLE/SEND/WAIT_RESULT/RESULT`),
  registers the operation and operands, captures `result_o` and the five
  `status_o` flags (mapped to `{NV,DZ,OF,UF,NX}`), sign-extends F2I W
  results, and publishes `Result_valid`/`bypass_valid` from `ST_RESULT`.
  DIV/SQRT use the THMULTI iterative unit and therefore have multi-cycle,
  variable latency. The `core.f` copies add the CVFPU include directory and
  compile the common_cells and CVFPU files before `fpu_simple.sv`. See
  `cvfpu/README.md` for the exact file list and integration notes.
