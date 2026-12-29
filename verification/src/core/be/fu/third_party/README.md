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
