// TAG_COMPARE：IC_WAYS 路 tag 与 PA tag 的组合比较器，ICache 私有子模块（uarch_in/TAG_COMPARE.md）。
module TAG_COMPARE #(
  parameter int IC_WAYS  = fe_pkg::IC_WAYS,
  parameter int IC_WAY_W = fe_pkg::IC_WAY_W,
  parameter int IC_TAG_W = fe_pkg::IC_TAG_W
) (
  // In Static Info
  input  logic [IC_WAYS-1:0][IC_TAG_W-1:0] way_tag,
  input  logic [IC_WAYS-1:0]               way_vld,
  input  logic [IC_TAG_W-1:0]              pa_tag,
  // Out Static Info
  output logic                             hit,
  output logic [IC_WAY_W-1:0]              hit_way
);

  logic [IC_WAYS-1:0] hit_w;

  for (genvar w = 0; w < IC_WAYS; w++) begin : g_way
    assign hit_w[w] = way_vld[w] & (way_tag[w] == pa_tag);
  end

  assign hit = |hit_w;

  // first_hit：按列出顺序取第一个置位的编号，其余取最大编号
  always_comb begin
    hit_way = IC_WAY_W'(IC_WAYS - 1);
    for (int w = IC_WAYS - 2; w >= 0; w--) begin
      if (hit_w[w]) hit_way = IC_WAY_W'(w);
    end
  end

endmodule
