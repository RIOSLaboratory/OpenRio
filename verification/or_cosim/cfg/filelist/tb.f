+incdir+tb/env
+incdir+tb/interfaces
+incdir+tb/pkg
+incdir+tb/agents/initial
+incdir+tb/agents/be
+incdir+tb/agents/cosim
+incdir+tb/agents/cache
+incdir+tb/top

tb/pkg/orbe_be_dim_pkg.sv
tb/interfaces/ob_if.sv
tb/interfaces/ob_cosim_if.sv
tb/interfaces/lsu_if.sv
tb/interfaces/orbe_fe_if.sv
tb/pkg/isa_cosim_dpi_pkg.sv
tb/pkg/be_tb_pkg.sv

# The BFM / standalone checker / FE agent / NoC bridge that the removed DUT kinds
# needed are archived under verification/git history (removed 2026-11-30).  The whole-core
# testbench needs only the three agents included by be_tb_pkg.sv (be, cache, cosim).
tb/top/be_tb_top.sv
