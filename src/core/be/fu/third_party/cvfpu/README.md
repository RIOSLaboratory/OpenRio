# CVFPU (FPnew) third-party subset for `fpu_simple`

This directory contains the minimal CVFPU/FPnew sources used by
`src/core/be/fu/fpu_simple.sv` for the RV64D configuration
(`Width=64`, `EnableVectors=0`, `EnableNanBox=1`, `FpFmtMask=RVF|RVD`,
`IntFmtMask=INT32|INT64`, `DivSqrtSel=THMULTI`, `PipeRegs=1`,
`PipeConfig=BEFORE`).

## Provenance

- Upstream repository: <https://github.com/openhwgroup/cvfpu.git>
- Upstream commit: `355c388ed0899643d41194aed22d3bd2c09e84b3`
  (`2026-07-24T12:01:59+02:00`, "Merge pull request #175 from
  IhsaneTahir/fix/div-sqrt")
- Upstream common_cells dependency: `pulp-platform/common_cells`
  version `1.21.0` (Bender.yml); only `include/common_cells/registers.svh`,
  `src/cf_math_pkg.sv`, `src/lzc.sv`, `src/rr_arb_tree.sv` are copied here.
- Upstream DivSqrt vendor: OpenC910 `ct_vfdsu_*` sources, selected by
  `DivSqrtSel=THMULTI`; `gated_clk_cell.v` is the E906 clock-cell file
  referenced by the upstream `Bender.yml`/`src_files.yml`.
- Every copied source file and license file matches upstream, except one
  non-ASCII section-sign character in a `cf_math_pkg.sv` comment that was
  normalized to `?`. No RTL content was edited. Only the directory layout was flattened to
  keep this repository self-contained, and unused files/divsqrt variants
  (`fpnew_divsqrt_th_32.sv`, `fpnew_divsqrt_multi.sv`,
  `fpnew_fma_multi.sv`, E906 `pa_fdsu_*`/`pa_fpu_*`) were omitted.

## Licenses

- FPnew (`src/fpnew_*.sv`): Solderpad Hardware License v0.51
  (`LICENSE.solderpad`); see also `README.license.md` from upstream.
- T-Head OpenC910 `ct_vfdsu_*` and E906 `gated_clk_cell.v`: Apache
  License 2.0 (`LICENSE.apache`).
- common_cells `lzc.sv`, `rr_arb_tree.sv`, `registers.svh`: Solderpad
  Hardware License v0.51 (headers retained in each file).

## File list

### FPnew (`src/`)

- `src/fpnew_pkg.sv`
- `src/fpnew_top.sv`
- `src/fpnew_opgroup_block.sv`
- `src/fpnew_opgroup_fmt_slice.sv`
- `src/fpnew_opgroup_multifmt_slice.sv`
- `src/fpnew_fma.sv`
- `src/fpnew_noncomp.sv`
- `src/fpnew_cast_multi.sv`
- `src/fpnew_rounding.sv`
- `src/fpnew_classifier.sv`
- `src/fpnew_divsqrt_th_64_multi.sv`

### common_cells subset (`src/common_cells/`)

- `src/common_cells/include/common_cells/registers.svh`
- `src/common_cells/src/cf_math_pkg.sv`
- `src/common_cells/src/lzc.sv`
- `src/common_cells/src/rr_arb_tree.sv`

### OpenC910 THMULTI DivSqrt

`vendor/openc910/C910_RTL_FACTORY/gen_rtl/vfdsu/rtl/`:

- `ct_vfdsu_ctrl.v`
- `ct_vfdsu_double.v`
- `ct_vfdsu_ff1.v`
- `ct_vfdsu_pack.v`
- `ct_vfdsu_prepare.v`
- `ct_vfdsu_round.v`
- `ct_vfdsu_scalar_dp.v`
- `ct_vfdsu_srt.v`
- `ct_vfdsu_srt_radix16_bound_table.v`
- `ct_vfdsu_srt_radix16_with_sqrt.v`
- `ct_vfdsu_top.v`

### Clock cell

- `vendor/opene906/E906_RTL_FACTORY/gen_rtl/clk/rtl/gated_clk_cell.v`

## Integration

The two `core.f` copies (under `src/core/core.f` and
`verification/core-cosim/src/core/core.f`) add
`+incdir+be/fu/third_party/cvfpu/src/common_cells/include` and compile
`src/common_cells/src/cf_math_pkg.sv` before `lzc.sv`/`rr_arb_tree.sv`
and the rest of the CVFPU files before `be/fu/fpu_simple.sv`.
`fpu_simple.sv` instantiates
`fpnew_top` with the configuration documented at the top of this file.
