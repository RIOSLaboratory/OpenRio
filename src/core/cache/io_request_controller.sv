// Selects the oldest pending ordered IO operation and routes device read responses.
module io_request_controller (
  input  logic                                                load_io_done_fire,
  input  logic                                                rst_n,
  input  logic                                                load_pending_valid,
  input  schema_pkg::io_request_controller__load_pending_t    load_pending,
  input  logic                                                store_pending_valid,
  input  schema_pkg::io_request_controller__store_pending_t   store_pending,
  input  logic                                                load_valid,
  input  schema_pkg::io_request_controller__load_candidate_t  load_candidate,
  input  logic                                                store_valid,
  input  schema_pkg::io_request_controller__store_candidate_t store_candidate,
  input  logic                                                load_wait_valid,
  input  logic [1:0]                                          load_wait_id,
  input  logic                                                io_lsu_req_rdy,
  input  logic                                                io_lsu_resp_vld,
  input  logic [63:0]                                         io_lsu_resp_rdata,
  input  logic                                                load_pending_after_done_valid,
  input  schema_pkg::io_request_controller__load_pending_t    load_pending_after_done,
  output logic                                                load_accept_fire,
  output logic                                                store_accept_fire,
  output logic                                                load_io_p2_fire,
  output schema_pkg::lq__load_io_p2_payload_t                 load_io_p2_payload,
  output logic                                                lsu_io_req_vld,
  output logic [55:0]                                         lsu_io_req_pa,
  output logic [63:0]                                         lsu_io_req_wdata,
  output logic [2:0]                                          lsu_io_req_type,
  output logic [7:0]                                          lsu_io_req_mask
);

  schema_pkg::io_request_controller__load_pending_t oldest_load;
  logic load_head_seen;
  logic load_before_store;
  logic send_load;
  logic send_store;

  // doc: docs/Cache/module_spec/json/io_request_controller.json#interface#output.out_static_info.lsu_io_req_vld
  // An IO load that completed to BE this cycle no longer blocks the selected
  // pending head. A head that is still awaiting authorization still orders IO.
  assign oldest_load = load_io_done_fire ? load_pending_after_done : load_pending;

  // doc: docs/Cache/module_spec/json/io_request_controller.json#interface#output.out_static_info.lsu_io_req_vld
  assign load_head_seen = load_io_done_fire ? load_pending_after_done_valid : load_pending_valid;

  // doc: docs/Cache/module_spec/json/io_request_controller.json#interface#output.out_static_info.lsu_io_req_vld
  assign load_before_store = !oldest_load.older_isb_mask[store_pending.isb_id];

  // doc: docs/Cache/module_spec/json/io_request_controller.json#interface#output.out_static_info.lsu_io_req_vld
  assign send_load = rst_n && !load_wait_valid && load_head_seen && load_valid
      && load_candidate.lq_id == oldest_load.lq_id
      && (!store_pending_valid || load_before_store);

  // doc: docs/Cache/module_spec/json/io_request_controller.json#interface#output.out_static_info.lsu_io_req_vld
  assign send_store = rst_n && !load_wait_valid && store_pending_valid && store_valid
      && store_candidate.isb_id == store_pending.isb_id
      && (!load_head_seen || !load_before_store);

  // doc: docs/Cache/module_spec/json/io_request_controller.json#interface#output.out_static_info.lsu_io_req_vld
  assign lsu_io_req_vld = send_load || send_store;

  // doc: docs/Cache/module_spec/json/io_request_controller.json#interface#output.out_static_info.lsu_io_req_pa
  assign lsu_io_req_pa = send_load ? load_candidate.pa : (send_store ? store_candidate.pa : 56'd0);

  // doc: docs/Cache/module_spec/json/io_request_controller.json#interface#output.out_static_info.lsu_io_req_wdata
  assign lsu_io_req_wdata = send_store ? store_candidate.data : 64'd0;

  // doc: docs/Cache/module_spec/json/io_request_controller.json#interface#output.out_static_info.lsu_io_req_type
  assign lsu_io_req_type = send_store ? params_pkg::IO_REQ_WRITE : params_pkg::IO_REQ_READ;

  // doc: docs/Cache/module_spec/json/io_request_controller.json#interface#output.out_static_info.lsu_io_req_mask
  assign lsu_io_req_mask = send_load ? load_candidate.mask : (send_store ? store_candidate.mask : 8'd0);

  // doc: docs/Cache/module_spec/json/io_request_controller.json#events#load_accept
  assign load_accept_fire = send_load && io_lsu_req_rdy;

  // doc: docs/Cache/module_spec/json/io_request_controller.json#events#store_accept
  assign store_accept_fire = send_store && io_lsu_req_rdy;

  // doc: docs/Cache/module_spec/json/io_request_controller.json#events#load_io_p2
  // Accept a response for an in-flight read or a zero-latency response to a
  // read accepted this cycle. Writes complete on request acceptance itself.
  assign load_io_p2_fire = rst_n && io_lsu_resp_vld && (load_wait_valid || load_accept_fire);

  // doc: docs/Cache/module_spec/json/io_request_controller.json#events#load_io_p2
  assign load_io_p2_payload = '{
    lq_id: load_wait_valid ? load_wait_id : load_candidate.lq_id,
    data: io_lsu_resp_rdata
  };

endmodule : io_request_controller
