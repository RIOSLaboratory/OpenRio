// Minimal local stand-in for the CVA6 `fu_op` values consumed by
// third_party/cva6_multiplier.sv.  Only the RV64M multiply operations are
// needed by the current BE `mul_simple` integration.
//
// Derived from CVA6 <https://github.com/openhwgroup/cva6> (Solderpad Hardware
// License v0.51); see third_party/README.md for provenance and exact changes.
package cva6_multiplier_pkg;

  typedef enum logic [2:0] {
    MUL,
    MULH,
    MULHU,
    MULHSU,
    MULW
  } fu_op;

endpackage
