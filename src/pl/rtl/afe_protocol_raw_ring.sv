`timescale 1ns / 1ps

// Fixed-width PROTOCOL_RAW publication ring for AFE_PL_ABI_V2.
//
// This block has no physical I/O.  ADDT and STDT records are independent
// ingress events.  If they are presented in the same cycle, both slots are
// reserved and committed atomically.  Their common batch ID records logical
// simultaneity; the ADDT-then-STDT publication sequence is only a deterministic
// merge rule and is not evidence of physical edge order.
module afe_protocol_raw_ring #(
    parameter integer SLOT_COUNT         = 8,
    parameter integer RECORD_WORDS       = 64,
    parameter integer WORD_WIDTH         = 32,
    parameter integer GENERATION_WIDTH   = 32,
    parameter integer INCARNATION_WIDTH  = 32,
    parameter integer SEQUENCE_WIDTH     = 64,
    parameter integer BATCH_WIDTH        = 32,
    parameter integer SLOT_INDEX_WIDTH   = (SLOT_COUNT <= 2) ? 1 : $clog2(SLOT_COUNT),
    parameter integer WORD_INDEX_WIDTH   = (RECORD_WORDS <= 2) ? 1 : $clog2(RECORD_WORDS)
) (
    input  wire                              clk,
    input  wire                              reset_n,
    input  wire                              ring_reset,
    input  wire                              fault_clear,

    // Generation is supplied by an authority outside the reset domain.  The
    // ring remains unusable after reset until a strictly newer, non-zero value
    // is installed.  A full FPGA reload must therefore be paired with a
    // persistent external epoch authority; this local monotonic latch protects
    // ordinary async reset_n and ring_reset events.
    input  wire                              generation_set_valid,
    input  wire [GENERATION_WIDTH-1:0]       generation_set_value,
    output logic                             generation_set_ready,
    output logic                             generation_set_accepted,
    output logic                             generation_set_rejected,
    output wire                              generation_active,

    input  wire                              addt_valid,
    input  wire [RECORD_WORDS*WORD_WIDTH-1:0] addt_record,
    output logic                             addt_ready,
    output logic                             addt_accepted,

    input  wire                              stdt_valid,
    input  wire [RECORD_WORDS*WORD_WIDTH-1:0] stdt_record,
    output logic                             stdt_ready,
    output logic                             stdt_accepted,

    output logic [$clog2(SLOT_COUNT+1)-1:0]  free_slots,
    output wire                              write_in_progress,
    output logic [GENERATION_WIDTH-1:0]       ring_generation,
    output logic                             overflow_pulse,
    output logic                             protocol_fault_pulse,
    output logic                             fault_request,

    // Oldest committed record is offered by publication sequence.  Payload
    // words remain inaccessible until the exact offer token is claimed.
    output logic                             ps_offer_valid,
    output logic [SLOT_INDEX_WIDTH-1:0]       ps_offer_slot,
    output logic [GENERATION_WIDTH-1:0]       ps_offer_generation,
    output logic [INCARNATION_WIDTH-1:0]      ps_offer_incarnation,
    output logic [SEQUENCE_WIDTH-1:0]         ps_offer_sequence,
    output logic                             ps_offer_source_stdt,
    output logic [BATCH_WIDTH-1:0]            ps_offer_batch_id,

    input  wire                              ps_claim_valid,
    input  wire [SLOT_INDEX_WIDTH-1:0]        ps_claim_slot,
    input  wire [GENERATION_WIDTH-1:0]        ps_claim_generation,
    input  wire [INCARNATION_WIDTH-1:0]       ps_claim_incarnation,
    input  wire [SEQUENCE_WIDTH-1:0]          ps_claim_sequence,
    output logic                             ps_claim_accepted,

    input  wire                              ps_read_valid,
    input  wire [SLOT_INDEX_WIDTH-1:0]        ps_read_slot,
    input  wire [WORD_INDEX_WIDTH-1:0]        ps_read_word_index,
    input  wire [GENERATION_WIDTH-1:0]        ps_read_generation,
    input  wire [INCARNATION_WIDTH-1:0]       ps_read_incarnation,
    input  wire [SEQUENCE_WIDTH-1:0]          ps_read_sequence,
    output logic                             ps_read_data_valid,
    output logic [WORD_WIDTH-1:0]             ps_read_data,

    input  wire                              ps_release_valid,
    input  wire [SLOT_INDEX_WIDTH-1:0]        ps_release_slot,
    input  wire [GENERATION_WIDTH-1:0]        ps_release_generation,
    input  wire [INCARNATION_WIDTH-1:0]       ps_release_incarnation,
    input  wire [SEQUENCE_WIDTH-1:0]          ps_release_sequence,
    output logic                             ps_release_accepted
);
    localparam logic [1:0] SLOT_FREE       = 2'd0;
    localparam logic [1:0] SLOT_PL_WRITING = 2'd1;
    localparam logic [1:0] SLOT_COMMITTED  = 2'd2;
    localparam logic [1:0] SLOT_PS_OWNED   = 2'd3;

    localparam logic [INCARNATION_WIDTH-1:0] INCARNATION_MAX = {INCARNATION_WIDTH{1'b1}};
    localparam logic [SEQUENCE_WIDTH-1:0]    SEQUENCE_MAX    = {SEQUENCE_WIDTH{1'b1}};

    // Normative afe_pl_abi_v2_raw_event_t fields (256 bytes, little-endian
    // 32-bit words).  Ingress values at these exact offsets are normalized so
    // a committed body cannot contradict the publication side metadata.
    // Slot incarnation is intentionally token-only: the canonical raw-event
    // body has no incarnation field, and reserved/reset-generation bytes must
    // not be repurposed.
    localparam integer RAW_EVENT_WORDS          = 64;
    localparam integer BODY_MAGIC_WORD          = 0;  // byte 0
    localparam integer BODY_SIZE_MAJOR_WORD     = 1;  // bytes 4..7
    localparam integer BODY_KIND_WORD           = 2;  // event_kind byte 10
    localparam integer BODY_SEQUENCE_LOW_WORD   = 4;  // byte 16
    localparam integer BODY_SEQUENCE_HIGH_WORD  = 5;  // byte 20
    localparam integer BODY_GENERATION_WORD     = 6;  // byte 24
    localparam integer BODY_BATCH_WORD          = 61; // byte 244
    localparam integer BODY_RESERVED_WORD_0     = 62; // bytes 248..251
    localparam integer BODY_RESERVED_WORD_1     = 63; // bytes 252..255
    localparam logic [WORD_WIDTH-1:0] BODY_MAGIC = 32'h32573D52;
    localparam logic [WORD_WIDTH-1:0] BODY_SIZE_MAJOR = 32'h00020100;
    localparam logic [7:0] EVENT_KIND_ADDT = 8'h01;
    localparam logic [7:0] EVENT_KIND_STDT = 8'h02;
    localparam integer TOTAL_BODY_WORDS = SLOT_COUNT * RECORD_WORDS;
    localparam integer BODY_ADDRESS_WIDTH = (TOTAL_BODY_WORDS <= 2) ? 1 : $clog2(TOTAL_BODY_WORDS);

    logic [1:0]                        slot_state [0:SLOT_COUNT-1];
    (* ram_style = "block" *) logic [WORD_WIDTH-1:0] record_mem [0:TOTAL_BODY_WORDS-1];
    logic [GENERATION_WIDTH-1:0]       slot_generation [0:SLOT_COUNT-1];
    logic [INCARNATION_WIDTH-1:0]      slot_incarnation [0:SLOT_COUNT-1];
    logic [SEQUENCE_WIDTH-1:0]         slot_sequence [0:SLOT_COUNT-1];
    logic                              slot_source_stdt [0:SLOT_COUNT-1];
    logic [BATCH_WIDTH-1:0]            slot_batch_id [0:SLOT_COUNT-1];

    logic [SLOT_INDEX_WIDTH-1:0]       allocation_cursor;
    logic [SEQUENCE_WIDTH-1:0]         next_publication_sequence;
    logic [BATCH_WIDTH-1:0]            next_batch_id;
    logic                              generation_valid;
    logic [GENERATION_WIDTH-1:0]       last_accepted_generation = {GENERATION_WIDTH{1'b0}};

    logic                              pending_write;
    logic                              pending_pair;
    logic [SLOT_INDEX_WIDTH-1:0]       pending_slot_addt;
    logic [SLOT_INDEX_WIDTH-1:0]       pending_slot_stdt;
    logic [WORD_INDEX_WIDTH-1:0]       pending_word_index;
    logic                              pending_stdt_phase;
    logic [RECORD_WORDS*WORD_WIDTH-1:0] staged_addt_record;
    logic [RECORD_WORDS*WORD_WIDTH-1:0] staged_stdt_record;
    logic [SLOT_INDEX_WIDTH-1:0]       active_write_slot;
    logic [BODY_ADDRESS_WIDTH-1:0]     active_write_address;
    logic [WORD_WIDTH-1:0]             active_ingress_data;
    logic [WORD_WIDTH-1:0]             active_write_data;
    logic                              ps_operation_conflict;
    logic                              interface_operational;
    logic                              cycle_protocol_known;
    logic                              malformed_protocol_input;
    logic                              ingress_controls_known;
    logic                              ingress_payload_known;
    logic                              generation_request_known;
    logic                              fault_clear_known;
    logic                              ps_request_controls_known;
    logic                              ps_claim_tuple_known;
    logic                              ps_read_tuple_known;
    logic                              ps_release_tuple_known;
    logic                              ps_read_authorized;
    logic [BODY_ADDRESS_WIDTH-1:0]     ps_read_address;
    logic                              ps_read_data_valid_reg;

    logic [SLOT_INDEX_WIDTH-1:0]       first_free_slot;
    logic [SLOT_INDEX_WIDTH-1:0]       second_free_slot;
    logic                              first_free_found;
    logic                              second_free_found;
    logic [$clog2(SLOT_COUNT+1)-1:0]   free_count_comb;
    logic                              request_present;
    logic                              pair_request;
    logic                              capacity_ok;
    logic                              identity_ok;
    logic                              accept_bundle;
    logic                              capacity_fault;
    logic                              generation_candidate_fresh;

    integer free_scan_index;
    integer offer_scan_index;
    integer physical_index;
    integer reset_index;

    assign interface_operational =
        (reset_n === 1'b1) && (ring_reset === 1'b0) &&
        (generation_valid === 1'b1) && (fault_request === 1'b0);
    assign write_in_progress = (reset_n === 1'b1) &&
                               (ring_reset === 1'b0) && pending_write;
    assign generation_active = (reset_n === 1'b1) &&
                               (ring_reset === 1'b0) && generation_valid;
    // Invalid read cycles expose no valid word.  The data bus itself is a
    // don't-care while valid is low; masking valid asynchronously ensures an
    // asserted reset invalidates an outstanding read indication immediately.
    assign ps_read_data_valid = (reset_n === 1'b1) &&
                                (ring_reset === 1'b0) &&
                                (fault_request === 1'b0) &&
                                (ps_read_data_valid_reg === 1'b1);
    // PS operations are deliberately not independently arbitrated.  More
    // than one request in a cycle is a protocol violation even when the
    // requests name different slots; every operation in that bundle fails.
    assign ps_operation_conflict =
        ((ps_claim_valid === 1'b1) && (ps_read_valid === 1'b1)) ||
        ((ps_claim_valid === 1'b1) && (ps_release_valid === 1'b1)) ||
        ((ps_read_valid === 1'b1) && (ps_release_valid === 1'b1));
    assign generation_set_ready =
        (reset_n === 1'b1) && (ring_reset === 1'b0) &&
        (fault_request === 1'b0) && (generation_valid === 1'b0) &&
        (pending_write === 1'b0) && (free_count_comb == SLOT_COUNT) &&
        generation_request_known;
    assign generation_candidate_fresh =
        generation_request_known &&
        (generation_set_value != {GENERATION_WIDTH{1'b0}}) &&
        (generation_set_value > last_accepted_generation);

    // Four-state request qualification.  An inactive payload/token bus may be
    // X/Z, but every asserted request must carry a fully known image and tuple.
    // Case equality alone is insufficient because X===X would otherwise pass.
    always_comb begin
        ingress_controls_known =
            ((addt_valid === 1'b0) || (addt_valid === 1'b1)) &&
            ((stdt_valid === 1'b0) || (stdt_valid === 1'b1));
        ingress_payload_known =
            ((addt_valid !== 1'b1) || ((^addt_record) !== 1'bx)) &&
            ((stdt_valid !== 1'b1) || ((^stdt_record) !== 1'bx));
        generation_request_known =
            ((generation_set_valid === 1'b0) ||
             (generation_set_valid === 1'b1)) &&
            ((generation_set_valid !== 1'b1) ||
             ((^generation_set_value) !== 1'bx));
        fault_clear_known =
            (fault_clear === 1'b0) || (fault_clear === 1'b1);
        ps_request_controls_known =
            ((ps_claim_valid === 1'b0) || (ps_claim_valid === 1'b1)) &&
            ((ps_read_valid === 1'b0) || (ps_read_valid === 1'b1)) &&
            ((ps_release_valid === 1'b0) || (ps_release_valid === 1'b1));
        ps_claim_tuple_known =
            ((ps_claim_valid !== 1'b1) ||
             (((^ps_claim_slot) !== 1'bx) &&
              ((^ps_claim_generation) !== 1'bx) &&
              ((^ps_claim_incarnation) !== 1'bx) &&
              ((^ps_claim_sequence) !== 1'bx)));
        ps_read_tuple_known =
            ((ps_read_valid !== 1'b1) ||
             (((^ps_read_slot) !== 1'bx) &&
              ((^ps_read_word_index) !== 1'bx) &&
              ((^ps_read_generation) !== 1'bx) &&
              ((^ps_read_incarnation) !== 1'bx) &&
              ((^ps_read_sequence) !== 1'bx)));
        ps_release_tuple_known =
            ((ps_release_valid !== 1'b1) ||
             (((^ps_release_slot) !== 1'bx) &&
              ((^ps_release_generation) !== 1'bx) &&
              ((^ps_release_incarnation) !== 1'bx) &&
              ((^ps_release_sequence) !== 1'bx)));

        cycle_protocol_known = ingress_controls_known && ingress_payload_known &&
            generation_request_known && fault_clear_known &&
            ps_request_controls_known &&
            ps_claim_tuple_known && ps_read_tuple_known &&
            ps_release_tuple_known;
        malformed_protocol_input =
            (reset_n === 1'b1) && (ring_reset === 1'b0) &&
            !cycle_protocol_known;
    end

    // Search from the rotating allocation cursor.  Incarnation MAX is retired
    // permanently until hardware reset, preventing token alias on wrap.
    always_comb begin
        first_free_slot  = {SLOT_INDEX_WIDTH{1'b0}};
        second_free_slot = {SLOT_INDEX_WIDTH{1'b0}};
        first_free_found = 1'b0;
        second_free_found = 1'b0;
        free_count_comb = {$clog2(SLOT_COUNT+1){1'b0}};

        for (free_scan_index = 0; free_scan_index < SLOT_COUNT; free_scan_index = free_scan_index + 1) begin
            physical_index = allocation_cursor + free_scan_index;
            if (physical_index >= SLOT_COUNT)
                physical_index = physical_index - SLOT_COUNT;

            if ((slot_state[physical_index] == SLOT_FREE) &&
                (slot_incarnation[physical_index] != INCARNATION_MAX)) begin
                free_count_comb = free_count_comb + 1'b1;
                if (!first_free_found) begin
                    first_free_slot = physical_index[SLOT_INDEX_WIDTH-1:0];
                    first_free_found = 1'b1;
                end else if (!second_free_found) begin
                    second_free_slot = physical_index[SLOT_INDEX_WIDTH-1:0];
                    second_free_found = 1'b1;
                end
            end
        end
    end

    // The body memory has one synchronous write port.  A complete record (or
    // atomic pair) stays PL_WRITING while its 64 words are copied.  Header
    // words are generated from the authoritative side metadata; untrusted
    // ingress header values never enter committed storage.
    always_comb begin
        active_write_slot = pending_stdt_phase ? pending_slot_stdt : pending_slot_addt;
        active_write_address = (active_write_slot * RECORD_WORDS) + pending_word_index;
        active_ingress_data = slot_source_stdt[active_write_slot] ?
                              staged_stdt_record[pending_word_index*WORD_WIDTH +: WORD_WIDTH] :
                              staged_addt_record[pending_word_index*WORD_WIDTH +: WORD_WIDTH];
        active_write_data = active_ingress_data;

        case (pending_word_index)
            BODY_MAGIC_WORD:
                active_write_data = BODY_MAGIC;
            BODY_SIZE_MAJOR_WORD:
                active_write_data = BODY_SIZE_MAJOR;
            BODY_KIND_WORD:
                // ABI minor is 0 in bits 15:0; validity_code at byte 11 is
                // ingress metadata and remains unchanged.
                active_write_data = {
                    active_ingress_data[31:24],
                    slot_source_stdt[active_write_slot] ? EVENT_KIND_STDT : EVENT_KIND_ADDT,
                    16'h0000
                };
            BODY_SEQUENCE_LOW_WORD:
                active_write_data = slot_sequence[active_write_slot];
            BODY_SEQUENCE_HIGH_WORD:
                active_write_data = slot_sequence[active_write_slot] >> WORD_WIDTH;
            BODY_GENERATION_WORD:
                active_write_data = slot_generation[active_write_slot];
            BODY_BATCH_WORD:
                active_write_data = slot_batch_id[active_write_slot];
            BODY_RESERVED_WORD_0,
            BODY_RESERVED_WORD_1:
                active_write_data = {WORD_WIDTH{1'b0}};
            default:
                active_write_data = active_ingress_data;
        endcase
    end

    always_ff @(posedge clk) begin
        if ((reset_n === 1'b1) && (ring_reset === 1'b0) &&
            (pending_write === 1'b1))
            record_mem[active_write_address] <= active_write_data;
    end

    // Exact-token authorization is resolved before the synchronous RAM read.
    // Keeping this read port outside the asynchronously-reset control process
    // permits a true simple-dual-port block-RAM implementation.  Payload data
    // is meaningful only when ps_read_data_valid is asserted.
    always_comb begin
        ps_read_authorized = 1'b0;
        ps_read_address = {BODY_ADDRESS_WIDTH{1'b0}};

        if (interface_operational && cycle_protocol_known &&
            !ps_operation_conflict && (ps_read_valid === 1'b1) &&
            ps_read_tuple_known &&
            (ps_read_slot < SLOT_COUNT) && (ps_read_word_index < RECORD_WORDS)) begin
            ps_read_address = (ps_read_slot * RECORD_WORDS) + ps_read_word_index;
            if ((slot_state[ps_read_slot] === SLOT_PS_OWNED) &&
                (slot_generation[ps_read_slot] === ps_read_generation) &&
                (slot_incarnation[ps_read_slot] === ps_read_incarnation) &&
                (slot_sequence[ps_read_slot] === ps_read_sequence) &&
                (ps_read_generation === ring_generation))
                ps_read_authorized = 1'b1;
        end
    end

    always_ff @(posedge clk) begin
        if (ps_read_authorized)
            ps_read_data <= record_mem[ps_read_address];
    end

    // Valid is reset independently from the memory data port.  This prevents
    // a pre-reset valid indication from reappearing during reset_n release,
    // while retaining a BRAM-compatible unreset read-data register.
    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n)
            ps_read_data_valid_reg <= 1'b0;
        else if ((reset_n !== 1'b1) || (ring_reset !== 1'b0) ||
                 (fault_request !== 1'b0))
            ps_read_data_valid_reg <= 1'b0;
        else
            ps_read_data_valid_reg <= ps_read_authorized;
    end

    // Snapshot ingress buses atomically at the accepted handshake.  Separate
    // ADDT/STDT banks avoid a record-wide ingress selector; the 32-bit RAM
    // write port selects one indexed word per cycle.  Staging storage is not
    // reset because pending_write is its validity bit.
    always_ff @(posedge clk) begin
        if ((reset_n === 1'b1) && (ring_reset === 1'b0) &&
            (accept_bundle === 1'b1)) begin
            if (addt_valid === 1'b1)
                staged_addt_record <= addt_record;
            if (stdt_valid === 1'b1)
                staged_stdt_record <= stdt_record;
        end
    end

    // Deliberately outside the async-reset process: an ordinary reset_n pulse
    // must not erase knowledge of the last accepted generation.  A complete
    // FPGA reload still requires the documented persistent external authority.
    always_ff @(posedge clk) begin
        if ((generation_set_valid === 1'b1) &&
            (generation_set_ready === 1'b1) &&
            (generation_candidate_fresh === 1'b1))
            last_accepted_generation <= generation_set_value;
    end

    always_comb begin
        request_present = (addt_valid === 1'b1) ||
                          (stdt_valid === 1'b1);
        pair_request = (addt_valid === 1'b1) &&
                       (stdt_valid === 1'b1);
        capacity_ok = pair_request ? second_free_found : first_free_found;

        // Sequence zero is reserved as exhausted.  A pair also needs room for
        // two strictly increasing sequence values.
        identity_ok = interface_operational && cycle_protocol_known &&
                      (next_batch_id != {BATCH_WIDTH{1'b0}}) &&
                      (next_publication_sequence != {SEQUENCE_WIDTH{1'b0}}) &&
                      (!pair_request || (next_publication_sequence != SEQUENCE_MAX));

        accept_bundle = (pending_write === 1'b0) && request_present &&
                        capacity_ok && identity_ok;
        capacity_fault = (pending_write === 1'b0) && request_present &&
                         cycle_protocol_known && !capacity_ok;

        addt_ready = 1'b0;
        stdt_ready = 1'b0;
        if ((pending_write === 1'b0) && identity_ok) begin
            case ({addt_valid, stdt_valid})
                2'b10: addt_ready = first_free_found;
                2'b01: stdt_ready = first_free_found;
                2'b11: begin
                    addt_ready = second_free_found;
                    stdt_ready = second_free_found;
                end
                default: begin
                    addt_ready = first_free_found;
                    stdt_ready = first_free_found;
                end
            endcase
        end
    end

    assign free_slots = free_count_comb;

    // Publication offer is ordered only by event sequence, independently of
    // physical slot position and wrap.
    always_comb begin
        ps_offer_valid       = 1'b0;
        ps_offer_slot        = {SLOT_INDEX_WIDTH{1'b0}};
        ps_offer_generation  = {GENERATION_WIDTH{1'b0}};
        ps_offer_incarnation = {INCARNATION_WIDTH{1'b0}};
        ps_offer_sequence    = {SEQUENCE_WIDTH{1'b0}};
        ps_offer_source_stdt = 1'b0;
        ps_offer_batch_id    = {BATCH_WIDTH{1'b0}};

        if (interface_operational && cycle_protocol_known) begin
            for (offer_scan_index = 0; offer_scan_index < SLOT_COUNT; offer_scan_index = offer_scan_index + 1) begin
                if ((slot_state[offer_scan_index] === SLOT_COMMITTED) &&
                    (!ps_offer_valid || (slot_sequence[offer_scan_index] < ps_offer_sequence))) begin
                    ps_offer_valid       = 1'b1;
                    ps_offer_slot        = offer_scan_index[SLOT_INDEX_WIDTH-1:0];
                    ps_offer_generation  = slot_generation[offer_scan_index];
                    ps_offer_incarnation = slot_incarnation[offer_scan_index];
                    ps_offer_sequence    = slot_sequence[offer_scan_index];
                    ps_offer_source_stdt = slot_source_stdt[offer_scan_index];
                    ps_offer_batch_id    = slot_batch_id[offer_scan_index];
                end
            end
        end
    end

    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            ring_generation          <= {GENERATION_WIDTH{1'b0}};
            generation_valid         <= 1'b0;
            allocation_cursor        <= {SLOT_INDEX_WIDTH{1'b0}};
            // Publication sequence is monotonic within a generation.  Async
            // reset may restart it only because a strictly newer external
            // generation is mandatory before any subsequent publication.
            next_publication_sequence <= {{(SEQUENCE_WIDTH-1){1'b0}}, 1'b1};
            next_batch_id            <= {{(BATCH_WIDTH-1){1'b0}}, 1'b1};
            pending_write            <= 1'b0;
            pending_pair             <= 1'b0;
            pending_slot_addt        <= {SLOT_INDEX_WIDTH{1'b0}};
            pending_slot_stdt        <= {SLOT_INDEX_WIDTH{1'b0}};
            pending_word_index       <= {WORD_INDEX_WIDTH{1'b0}};
            pending_stdt_phase       <= 1'b0;
            addt_accepted            <= 1'b0;
            stdt_accepted            <= 1'b0;
            generation_set_accepted <= 1'b0;
            generation_set_rejected <= 1'b0;
            overflow_pulse           <= 1'b0;
            protocol_fault_pulse     <= 1'b0;
            fault_request            <= 1'b0;
            ps_claim_accepted        <= 1'b0;
            ps_release_accepted      <= 1'b0;

            for (reset_index = 0; reset_index < SLOT_COUNT; reset_index = reset_index + 1) begin
                slot_state[reset_index]       <= SLOT_FREE;
                slot_generation[reset_index]  <= {GENERATION_WIDTH{1'b0}};
                slot_incarnation[reset_index] <= {INCARNATION_WIDTH{1'b0}};
                slot_sequence[reset_index]    <= {SEQUENCE_WIDTH{1'b0}};
                slot_source_stdt[reset_index] <= 1'b0;
                slot_batch_id[reset_index]    <= {BATCH_WIDTH{1'b0}};
            end
        end else begin
            addt_accepted        <= 1'b0;
            stdt_accepted        <= 1'b0;
            generation_set_accepted <= 1'b0;
            generation_set_rejected <= 1'b0;
            overflow_pulse       <= 1'b0;
            protocol_fault_pulse <= 1'b0;
            ps_claim_accepted    <= 1'b0;
            ps_release_accepted  <= 1'b0;

            if (fault_clear === 1'b1)
                fault_request <= 1'b0;

            if (ring_reset === 1'b1) begin
                // Reset has priority over commit, claim, read and release.  It
                // destroys every ownership token and cancels an in-flight pair
                // without rolling the publication sequence backwards.
                pending_write <= 1'b0;
                pending_pair  <= 1'b0;
                pending_word_index <= {WORD_INDEX_WIDTH{1'b0}};
                pending_stdt_phase <= 1'b0;
                allocation_cursor <= {SLOT_INDEX_WIDTH{1'b0}};
                fault_request <= 1'b0;
                generation_valid <= 1'b0;

                for (reset_index = 0; reset_index < SLOT_COUNT; reset_index = reset_index + 1)
                    slot_state[reset_index] <= SLOT_FREE;

            end else if ((reset_n !== 1'b1) || (ring_reset !== 1'b0)) begin
                // X/Z on a reset control is treated as destructive reset, not
                // as deassertion.  A new external generation is mandatory.
                pending_write <= 1'b0;
                pending_pair  <= 1'b0;
                pending_word_index <= {WORD_INDEX_WIDTH{1'b0}};
                pending_stdt_phase <= 1'b0;
                allocation_cursor <= {SLOT_INDEX_WIDTH{1'b0}};
                generation_valid <= 1'b0;
                protocol_fault_pulse <= 1'b1;
                fault_request <= 1'b1;
                for (reset_index = 0; reset_index < SLOT_COUNT; reset_index = reset_index + 1)
                    slot_state[reset_index] <= SLOT_FREE;

            end else begin
                if (malformed_protocol_input) begin
                    protocol_fault_pulse <= 1'b1;
                    fault_request        <= 1'b1;
                end

                if ((generation_set_valid === 1'b1) &&
                    (generation_set_ready === 1'b1)) begin
                    if (generation_candidate_fresh === 1'b1) begin
                        ring_generation <= generation_set_value;
                        generation_valid <= 1'b1;
                        generation_set_accepted <= 1'b1;
                    end else begin
                        generation_set_rejected <= 1'b1;
                        protocol_fault_pulse <= 1'b1;
                        fault_request <= 1'b1;
                    end
                end

                if (capacity_fault) begin
                    overflow_pulse <= 1'b1;
                    fault_request  <= 1'b1;
                end

                if ((pending_write === 1'b0) && request_present &&
                    cycle_protocol_known && capacity_ok && !identity_ok) begin
                    protocol_fault_pulse <= 1'b1;
                    fault_request        <= 1'b1;
                end

                // One memory word is written per cycle by the independent RAM
                // process.  A pair is committed only after both complete body
                // images have been written.
                if (pending_write === 1'b1) begin
                    if (pending_word_index == RECORD_WORDS-1) begin
                        if (pending_pair && !pending_stdt_phase) begin
                            pending_stdt_phase <= 1'b1;
                            pending_word_index <= {WORD_INDEX_WIDTH{1'b0}};
                        end else begin
                            slot_state[pending_slot_addt] <= SLOT_COMMITTED;
                            if (pending_pair)
                                slot_state[pending_slot_stdt] <= SLOT_COMMITTED;
                            pending_write <= 1'b0;
                            pending_pair  <= 1'b0;
                            pending_stdt_phase <= 1'b0;
                            pending_word_index <= {WORD_INDEX_WIDTH{1'b0}};
                        end
                    end else begin
                        pending_word_index <= pending_word_index + 1'b1;
                    end
                end

                if (accept_bundle === 1'b1) begin
                    pending_write <= 1'b1;
                    pending_pair  <= pair_request;
                    pending_word_index <= {WORD_INDEX_WIDTH{1'b0}};
                    pending_stdt_phase <= 1'b0;
                    addt_accepted <= (addt_valid === 1'b1);
                    stdt_accepted <= (stdt_valid === 1'b1);

                    if (addt_valid === 1'b1) begin
                        pending_slot_addt <= first_free_slot;
                        slot_state[first_free_slot] <= SLOT_PL_WRITING;
                        slot_generation[first_free_slot] <= ring_generation;
                        slot_incarnation[first_free_slot] <= slot_incarnation[first_free_slot] + 1'b1;
                        slot_sequence[first_free_slot] <= next_publication_sequence;
                        slot_source_stdt[first_free_slot] <= 1'b0;
                        slot_batch_id[first_free_slot] <= next_batch_id;
                    end else begin
                        // A lone STDT event uses the first slot and the same
                        // first sequence value.
                        pending_slot_addt <= first_free_slot;
                        slot_state[first_free_slot] <= SLOT_PL_WRITING;
                        slot_generation[first_free_slot] <= ring_generation;
                        slot_incarnation[first_free_slot] <= slot_incarnation[first_free_slot] + 1'b1;
                        slot_sequence[first_free_slot] <= next_publication_sequence;
                        slot_source_stdt[first_free_slot] <= 1'b1;
                        slot_batch_id[first_free_slot] <= next_batch_id;
                    end

                    if (pair_request) begin
                        pending_slot_stdt <= second_free_slot;
                        slot_state[second_free_slot] <= SLOT_PL_WRITING;
                        slot_generation[second_free_slot] <= ring_generation;
                        slot_incarnation[second_free_slot] <= slot_incarnation[second_free_slot] + 1'b1;
                        slot_sequence[second_free_slot] <= next_publication_sequence + 1'b1;
                        slot_source_stdt[second_free_slot] <= 1'b1;
                        slot_batch_id[second_free_slot] <= next_batch_id;
                    end

                    if (pair_request)
                        next_publication_sequence <= next_publication_sequence + 2'd2;
                    else
                        next_publication_sequence <= next_publication_sequence + 1'b1;
                    next_batch_id <= next_batch_id + 1'b1;

                    if (pair_request) begin
                        if (second_free_slot == SLOT_COUNT-1)
                            allocation_cursor <= {SLOT_INDEX_WIDTH{1'b0}};
                        else
                            allocation_cursor <= second_free_slot + 1'b1;
                    end else begin
                        if (first_free_slot == SLOT_COUNT-1)
                            allocation_cursor <= {SLOT_INDEX_WIDTH{1'b0}};
                        else
                            allocation_cursor <= first_free_slot + 1'b1;
                    end
                end

                if (malformed_protocol_input) begin
                    // The first malformed member rejects the complete PS
                    // operation bundle; no subset may change ownership.
                    ps_claim_accepted <= 1'b0;
                    ps_release_accepted <= 1'b0;
                end else if (ps_operation_conflict) begin
                    protocol_fault_pulse <= 1'b1;
                    fault_request        <= 1'b1;
                end else begin
                    if (ps_claim_valid === 1'b1) begin
                        if (interface_operational && ps_claim_tuple_known &&
                            (ps_claim_slot < SLOT_COUNT) &&
                            (slot_state[ps_claim_slot] === SLOT_COMMITTED) &&
                            (slot_generation[ps_claim_slot] === ps_claim_generation) &&
                            (slot_incarnation[ps_claim_slot] === ps_claim_incarnation) &&
                            (slot_sequence[ps_claim_slot] === ps_claim_sequence) &&
                            (ps_claim_generation === ring_generation)) begin
                            slot_state[ps_claim_slot] <= SLOT_PS_OWNED;
                            ps_claim_accepted <= 1'b1;
                        end else begin
                            protocol_fault_pulse <= 1'b1;
                            fault_request        <= 1'b1;
                        end
                    end

                    if (ps_read_valid === 1'b1) begin
                        if (!ps_read_authorized) begin
                            protocol_fault_pulse <= 1'b1;
                            fault_request        <= 1'b1;
                        end
                    end

                    if (ps_release_valid === 1'b1) begin
                        if (interface_operational && ps_release_tuple_known &&
                            (ps_release_slot < SLOT_COUNT) &&
                            (slot_state[ps_release_slot] === SLOT_PS_OWNED) &&
                            (slot_generation[ps_release_slot] === ps_release_generation) &&
                            (slot_incarnation[ps_release_slot] === ps_release_incarnation) &&
                            (slot_sequence[ps_release_slot] === ps_release_sequence) &&
                            (ps_release_generation === ring_generation)) begin
                            slot_state[ps_release_slot] <= SLOT_FREE;
                            ps_release_accepted <= 1'b1;
                        end else begin
                            protocol_fault_pulse <= 1'b1;
                            fault_request        <= 1'b1;
                        end
                    end
                end
            end
        end
    end

    initial begin
        if (SLOT_COUNT < 2)
            $error("afe_protocol_raw_ring requires SLOT_COUNT >= 2");
        if (RECORD_WORDS != RAW_EVENT_WORDS)
            $error("afe_protocol_raw_ring requires the canonical 256-byte raw-event body");
        if (WORD_WIDTH != 32)
            $error("afe_protocol_raw_ring normative body ABI requires 32-bit words");
        if ((GENERATION_WIDTH < 2) || (INCARNATION_WIDTH < 2) ||
            (SEQUENCE_WIDTH < 3) || (BATCH_WIDTH < 2))
            $error("afe_protocol_raw_ring identity widths are too small");
        if ((GENERATION_WIDTH > WORD_WIDTH) || (INCARNATION_WIDTH > WORD_WIDTH) ||
            (BATCH_WIDTH > WORD_WIDTH) || (SEQUENCE_WIDTH > (2*WORD_WIDTH)))
            $error("afe_protocol_raw_ring identity does not fit normative header words");
    end
endmodule
