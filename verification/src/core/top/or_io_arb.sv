// OR_IO_ARB: 核 IO 口的两路来源（FE 取指、LSU 访存）仲裁；从 or_core_top 原位搬出，逻辑不变。
module or_io_arb (
  // ---------------- LSU 侧
  input  logic        lsu_io_req_vld,
  input  logic [55:0] lsu_io_req_pa,
  input  logic [2:0]  lsu_io_req_type,

  input  logic [63:0] lsu_io_req_wdata,
  input  logic [7:0]  lsu_io_req_wstrb,
  input  logic [1:0]  lsu_io_req_priv,
  // ---------------- FE、BE 侧
  input  logic        fe_io_req_vld,
  input  logic [55:0] fe_io_req_pa,
  input  logic [1:0]  be_fetch_priv,
  // ---------------- 核 IO 口侧
  input  logic        io_req_rdy,
  input  logic        io_resp_vld,
  input  logic        io_resp_src,
  output logic        io_req_vld,
  output logic        io_req_src,
  output logic [55:0] io_req_pa,
  output logic        io_req_wr,
  output logic [1:0]  io_req_size,
  output logic [63:0] io_req_wdata,
  output logic [7:0]  io_req_wstrb,
  output logic [1:0]  io_req_priv,
  // ---------------- 回给两个来源
  output logic        lsu_io_req_rdy,
  output logic        fe_io_req_rdy,
  output logic        lsu_io_resp_vld,
  output logic        fe_io_resp_vld
);

  // IO 口仲裁（T4）：LSU 优先（它的请求只在不可缓存 load 成为 ROB 头、或 IO store 拿到授权以后才有）；
  // 每个来源最多一笔读等待应答，读应答按 io_resp_src 交回
  assign io_req_vld     = lsu_io_req_vld || fe_io_req_vld;
  assign io_req_src     = lsu_io_req_vld;
  assign io_req_pa      = lsu_io_req_vld ? lsu_io_req_pa : fe_io_req_pa;
  logic [1:0] lsu_io_req_size;
  always_comb begin
    case ($countones(lsu_io_req_wstrb))
      8: lsu_io_req_size = 3;
      4: lsu_io_req_size = 2;
      2: lsu_io_req_size = 1;
      default: lsu_io_req_size = 0;
    endcase
  end
  assign io_req_wr      = lsu_io_req_vld && lsu_io_req_type == 1;
  assign io_req_size    = lsu_io_req_vld ? lsu_io_req_size  : 2'd3;
  assign io_req_wdata   = lsu_io_req_vld ? lsu_io_req_wdata : 64'd0;
  assign io_req_wstrb   = lsu_io_req_vld ? lsu_io_req_wstrb : 8'd0;
  assign io_req_priv    = lsu_io_req_vld ? lsu_io_req_priv  : be_fetch_priv;
  assign lsu_io_req_rdy = io_req_rdy;
  assign fe_io_req_rdy  = io_req_rdy && !lsu_io_req_vld;
  assign lsu_io_resp_vld = io_resp_vld &&  io_resp_src;
  assign fe_io_resp_vld  = io_resp_vld && !io_resp_src;

endmodule
