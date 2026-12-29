module wmb_allocation_controller (
    // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#interface#input
    input  logic                                                  cache_write_p1_fire,
    input  logic                                                  slot_available_if_no_pop,
    input  logic                                                  slot_available_if_pop,
    input  schema_pkg::wmb_allocation_controller__allocated_lines_t allocated_lines,
    input  logic                                                  read_valid,
    input  schema_pkg::wmb_allocation_controller__read_candidate_t  read_candidate,
    input  logic                                                  write_valid,
    input  schema_pkg::wmb_allocation_controller__write_candidate_t write_candidate,
    input  logic                                                  e3_valid,
    input  schema_pkg::wmb_allocation_controller__e3_candidate_t     e3_candidate,
    input  logic                                                  select_force_e3_pop,

    // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#interface#output
    output logic read_allocate_grant_fire,
    output logic write_allocate_grant_fire,
    output logic e3_allocate_grant_fire,
    output logic mshr_read_grant_if_no_pop,
    output logic mshr_write_grant_if_no_pop,
    output logic e3_grant_if_no_pop,
    output logic mshr_read_grant_if_pop,
    output logic mshr_write_grant_if_pop,
    output logic e3_grant_if_pop,
    output logic e3_grant_if_force_e3_pop
);
  localparam int unsigned NUM_SLOTS = params_pkg::N_WMB;

  logic [NUM_SLOTS-1:0] read_line_present;
  logic [NUM_SLOTS-1:0] write_line_present;
  logic [NUM_SLOTS-1:0] e3_line_present;
  logic read_eligible;
  logic write_eligible;
  logic e3_eligible;
  logic force_e3;

  // Both pop hypotheses inspect the pre-pop occupants. Even the old head
  // blocks another allocation for its line until the next cycle.
  for (genvar slot = 0; slot < NUM_SLOTS; slot++) begin : gen_line_matches
    // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#interface#output#out_static_info#mshr_read_grant_if_no_pop#where#line_present
    assign read_line_present[slot] = allocated_lines.entries[slot].valid &&
        (allocated_lines.entries[slot].pa_line == read_candidate.pa[55:6]);

    // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#interface#output#out_static_info#mshr_write_grant_if_no_pop#where#write_eligible
    assign write_line_present[slot] = allocated_lines.entries[slot].valid &&
        (allocated_lines.entries[slot].pa_line == write_candidate.pa[55:6]);

    // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#interface#output#out_static_info#e3_grant_if_no_pop#where#e3_eligible
    assign e3_line_present[slot] = allocated_lines.entries[slot].valid &&
        (allocated_lines.entries[slot].pa_line == e3_candidate.pa[55:6]);
  end

  // Keep the hypothetical grants independent of the actual E1 dequeue.
  // E1 reads the hypotheses before selecting which transaction to accept.
  // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#interface#output#out_static_info
  always_comb begin
    read_eligible = read_valid && !(|read_line_present);
    write_eligible = write_valid && !(|write_line_present);
    e3_eligible = e3_valid && !(|e3_line_present);

    mshr_read_grant_if_no_pop = slot_available_if_no_pop && read_eligible;
    mshr_write_grant_if_no_pop = slot_available_if_no_pop && !read_eligible && write_eligible;
    e3_grant_if_no_pop =
        slot_available_if_no_pop && !read_eligible && !write_eligible && e3_eligible;

    mshr_read_grant_if_pop = slot_available_if_pop && read_eligible;
    mshr_write_grant_if_pop = slot_available_if_pop && !read_eligible && write_eligible;
    e3_grant_if_pop =
        slot_available_if_pop && !read_eligible && !write_eligible && e3_eligible;

    e3_grant_if_force_e3_pop = slot_available_if_pop && e3_eligible;
  end

  // The accepted pop and E1's alternative select resolve the single winner.
  // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#events#read_allocate_grant#fire#where#force_e3
  assign force_e3 = cache_write_p1_fire && select_force_e3_pop;

  // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#events#read_allocate_grant
  assign read_allocate_grant_fire = !force_e3 &&
      (cache_write_p1_fire ? mshr_read_grant_if_pop : mshr_read_grant_if_no_pop);

  // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#events#write_allocate_grant
  assign write_allocate_grant_fire = !force_e3 &&
      (cache_write_p1_fire ? mshr_write_grant_if_pop : mshr_write_grant_if_no_pop);

  // doc: docs/Cache/module_spec/json/wmb_allocation_controller.json#events#e3_allocate_grant
  assign e3_allocate_grant_fire = force_e3 ? e3_grant_if_force_e3_pop :
      (cache_write_p1_fire ? e3_grant_if_pop : e3_grant_if_no_pop);
endmodule : wmb_allocation_controller
