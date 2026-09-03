`timescale 1ns / 1ps

module tb_afe_protocol_raw_ring;
    localparam integer SLOT_COUNT        = 4;
    localparam integer RECORD_WORDS      = 64;
    localparam integer WORD_WIDTH        = 32;
    localparam integer GENERATION_WIDTH  = 8;
    localparam integer INCARNATION_WIDTH = 8;
    localparam integer SEQUENCE_WIDTH    = 16;
    localparam integer BATCH_WIDTH       = 8;
    localparam integer SLOT_INDEX_WIDTH  = 2;
    localparam integer WORD_INDEX_WIDTH  = $clog2(RECORD_WORDS);
    localparam integer RECORD_BITS       = RECORD_WORDS * WORD_WIDTH;

    localparam logic [1:0] SLOT_FREE       = 2'd0;
    localparam logic [1:0] SLOT_PL_WRITING = 2'd1;
    localparam logic [1:0] SLOT_COMMITTED  = 2'd2;
    localparam logic [1:0] SLOT_PS_OWNED   = 2'd3;

    logic clk = 1'b0;
    logic reset_n = 1'b0;
    logic ring_reset = 1'b0;
    logic fault_clear = 1'b0;
    logic generation_set_valid = 1'b0;
    logic [GENERATION_WIDTH-1:0] generation_set_value = 0;
    wire generation_set_ready;
    wire generation_set_accepted;
    wire generation_set_rejected;
    wire generation_active;

    logic addt_valid = 1'b0;
    logic [RECORD_BITS-1:0] addt_record = {RECORD_BITS{1'b0}};
    wire addt_ready;
    wire addt_accepted;
    logic stdt_valid = 1'b0;
    logic [RECORD_BITS-1:0] stdt_record = {RECORD_BITS{1'b0}};
    wire stdt_ready;
    wire stdt_accepted;

    wire [$clog2(SLOT_COUNT+1)-1:0] free_slots;
    wire write_in_progress;
    wire [GENERATION_WIDTH-1:0] ring_generation;
    wire overflow_pulse;
    wire protocol_fault_pulse;
    wire fault_request;

    wire ps_offer_valid;
    wire [SLOT_INDEX_WIDTH-1:0] ps_offer_slot;
    wire [GENERATION_WIDTH-1:0] ps_offer_generation;
    wire [INCARNATION_WIDTH-1:0] ps_offer_incarnation;
    wire [SEQUENCE_WIDTH-1:0] ps_offer_sequence;
    wire ps_offer_source_stdt;
    wire [BATCH_WIDTH-1:0] ps_offer_batch_id;

    logic ps_claim_valid = 1'b0;
    logic [SLOT_INDEX_WIDTH-1:0] ps_claim_slot = 0;
    logic [GENERATION_WIDTH-1:0] ps_claim_generation = 0;
    logic [INCARNATION_WIDTH-1:0] ps_claim_incarnation = 0;
    logic [SEQUENCE_WIDTH-1:0] ps_claim_sequence = 0;
    wire ps_claim_accepted;

    logic ps_read_valid = 1'b0;
    logic [SLOT_INDEX_WIDTH-1:0] ps_read_slot = 0;
    logic [WORD_INDEX_WIDTH-1:0] ps_read_word_index = 0;
    logic [GENERATION_WIDTH-1:0] ps_read_generation = 0;
    logic [INCARNATION_WIDTH-1:0] ps_read_incarnation = 0;
    logic [SEQUENCE_WIDTH-1:0] ps_read_sequence = 0;
    wire ps_read_data_valid;
    wire [WORD_WIDTH-1:0] ps_read_data;

    logic ps_release_valid = 1'b0;
    logic [SLOT_INDEX_WIDTH-1:0] ps_release_slot = 0;
    logic [GENERATION_WIDTH-1:0] ps_release_generation = 0;
    logic [INCARNATION_WIDTH-1:0] ps_release_incarnation = 0;
    logic [SEQUENCE_WIDTH-1:0] ps_release_sequence = 0;
    wire ps_release_accepted;

    integer errors = 0;
    integer claims_seen = 0;
    logic [SEQUENCE_WIDTH-1:0] last_claimed_sequence = 0;
    logic [GENERATION_WIDTH-1:0] last_claimed_generation = 0;

    logic [SLOT_INDEX_WIDTH-1:0] token_slot;
    logic [GENERATION_WIDTH-1:0] token_generation;
    logic [INCARNATION_WIDTH-1:0] token_incarnation;
    logic [SEQUENCE_WIDTH-1:0] token_sequence;
    logic token_source_stdt;
    logic [BATCH_WIDTH-1:0] token_batch;

    logic [SLOT_INDEX_WIDTH-1:0] token2_slot;
    logic [GENERATION_WIDTH-1:0] token2_generation;
    logic [INCARNATION_WIDTH-1:0] token2_incarnation;
    logic [SEQUENCE_WIDTH-1:0] token2_sequence;
    logic token2_source_stdt;
    logic [BATCH_WIDTH-1:0] token2_batch;

    logic [SLOT_INDEX_WIDTH-1:0] ingress_slot_a;
    logic [SLOT_INDEX_WIDTH-1:0] ingress_slot_b;
    logic [SEQUENCE_WIDTH-1:0] seq_before;
    logic [GENERATION_WIDTH-1:0] generation_before;
    logic [INCARNATION_WIDTH-1:0] stale_incarnation;
    logic [SEQUENCE_WIDTH-1:0] stale_sequence;
    logic [GENERATION_WIDTH-1:0] stale_generation;
    logic [SLOT_INDEX_WIDTH-1:0] stale_slot;
    logic [WORD_WIDTH-1:0] immutable_w0;
    logic [WORD_WIDTH-1:0] immutable_w1;
    logic [WORD_WIDTH-1:0] immutable_w2;

    always #5 clk = ~clk;

    always @(posedge clk) begin
        if ((reset_n === 1'b1) && (ring_reset === 1'b0)) begin
            if ((^{generation_set_ready, generation_set_accepted,
                   generation_set_rejected, generation_active,
                   addt_ready, addt_accepted, stdt_ready, stdt_accepted,
                   free_slots, write_in_progress, ring_generation,
                   overflow_pulse, protocol_fault_pulse, fault_request,
                   ps_offer_valid, ps_offer_slot, ps_offer_generation,
                   ps_offer_incarnation, ps_offer_sequence,
                   ps_offer_source_stdt, ps_offer_batch_id,
                   ps_claim_accepted, ps_read_data_valid,
                   ps_release_accepted}) === 1'bx) begin
                $display("ERROR public control/metadata output became X/Z at t=%0t", $time);
                errors = errors + 1;
            end
            if ((ps_read_data_valid === 1'b1) &&
                ((^ps_read_data) === 1'bx)) begin
                $display("ERROR authorized payload read contains X/Z at t=%0t", $time);
                errors = errors + 1;
            end
        end
    end

    afe_protocol_raw_ring #(
        .SLOT_COUNT(SLOT_COUNT),
        .RECORD_WORDS(RECORD_WORDS),
        .WORD_WIDTH(WORD_WIDTH),
        .GENERATION_WIDTH(GENERATION_WIDTH),
        .INCARNATION_WIDTH(INCARNATION_WIDTH),
        .SEQUENCE_WIDTH(SEQUENCE_WIDTH),
        .BATCH_WIDTH(BATCH_WIDTH),
        .SLOT_INDEX_WIDTH(SLOT_INDEX_WIDTH),
        .WORD_INDEX_WIDTH(WORD_INDEX_WIDTH)
    ) dut (
        .clk(clk),
        .reset_n(reset_n),
        .ring_reset(ring_reset),
        .fault_clear(fault_clear),
        .generation_set_valid(generation_set_valid),
        .generation_set_value(generation_set_value),
        .generation_set_ready(generation_set_ready),
        .generation_set_accepted(generation_set_accepted),
        .generation_set_rejected(generation_set_rejected),
        .generation_active(generation_active),
        .addt_valid(addt_valid),
        .addt_record(addt_record),
        .addt_ready(addt_ready),
        .addt_accepted(addt_accepted),
        .stdt_valid(stdt_valid),
        .stdt_record(stdt_record),
        .stdt_ready(stdt_ready),
        .stdt_accepted(stdt_accepted),
        .free_slots(free_slots),
        .write_in_progress(write_in_progress),
        .ring_generation(ring_generation),
        .overflow_pulse(overflow_pulse),
        .protocol_fault_pulse(protocol_fault_pulse),
        .fault_request(fault_request),
        .ps_offer_valid(ps_offer_valid),
        .ps_offer_slot(ps_offer_slot),
        .ps_offer_generation(ps_offer_generation),
        .ps_offer_incarnation(ps_offer_incarnation),
        .ps_offer_sequence(ps_offer_sequence),
        .ps_offer_source_stdt(ps_offer_source_stdt),
        .ps_offer_batch_id(ps_offer_batch_id),
        .ps_claim_valid(ps_claim_valid),
        .ps_claim_slot(ps_claim_slot),
        .ps_claim_generation(ps_claim_generation),
        .ps_claim_incarnation(ps_claim_incarnation),
        .ps_claim_sequence(ps_claim_sequence),
        .ps_claim_accepted(ps_claim_accepted),
        .ps_read_valid(ps_read_valid),
        .ps_read_slot(ps_read_slot),
        .ps_read_word_index(ps_read_word_index),
        .ps_read_generation(ps_read_generation),
        .ps_read_incarnation(ps_read_incarnation),
        .ps_read_sequence(ps_read_sequence),
        .ps_read_data_valid(ps_read_data_valid),
        .ps_read_data(ps_read_data),
        .ps_release_valid(ps_release_valid),
        .ps_release_slot(ps_release_slot),
        .ps_release_generation(ps_release_generation),
        .ps_release_incarnation(ps_release_incarnation),
        .ps_release_sequence(ps_release_sequence),
        .ps_release_accepted(ps_release_accepted)
    );

    task automatic check_ok(input logic condition, input string label_text);
        begin
            // Four-state strict: X/Z is never a passing assertion.
            if (condition !== 1'b1) begin
                $display("ERROR %s at t=%0t", label_text, $time);
                errors = errors + 1;
            end
        end
    endtask

    function automatic integer count_slots(input logic [1:0] wanted_state);
        integer slot_number;
        begin
            count_slots = 0;
            for (slot_number = 0; slot_number < SLOT_COUNT; slot_number = slot_number + 1)
                if (dut.slot_state[slot_number] === wanted_state)
                    count_slots = count_slots + 1;
        end
    endfunction

    function automatic [RECORD_BITS-1:0] make_record(
        input logic [31:0] payload0,
        input logic [31:0] payload1,
        input logic [31:0] payload2
    );
        logic [RECORD_BITS-1:0] image;
        begin
            image = {RECORD_BITS{1'b0}};
            // Deliberately contradictory canonical identity fields.  The DUT
            // must normalize these exact ABI offsets while retaining bytes
            // that have no corresponding side metadata.
            image[0*WORD_WIDTH +: WORD_WIDTH] = 32'hDEADBEEF;
            image[1*WORD_WIDTH +: WORD_WIDTH] = 32'h000000FF;
            image[2*WORD_WIDTH +: WORD_WIDTH] = 32'hA5EEFFFF;
            image[3*WORD_WIDTH +: WORD_WIDTH] = 32'h000000DD;
            image[4*WORD_WIDTH +: WORD_WIDTH] = 32'hCCCCCCCC;
            image[5*WORD_WIDTH +: WORD_WIDTH] = 32'hBBBBBBBB;
            image[6*WORD_WIDTH +: WORD_WIDTH] = 32'h000000AA;
            image[7*WORD_WIDTH +: WORD_WIDTH] = 32'hFFFFFFFF;
            image[61*WORD_WIDTH +: WORD_WIDTH] = 32'hABABABAB;
            image[62*WORD_WIDTH +: WORD_WIDTH] = 32'h62626262;
            image[63*WORD_WIDTH +: WORD_WIDTH] = 32'h63636363;
            image[8*WORD_WIDTH +: WORD_WIDTH] = payload0;
            image[9*WORD_WIDTH +: WORD_WIDTH] = payload1;
            image[10*WORD_WIDTH +: WORD_WIDTH] = payload2;
            make_record = image;
        end
    endfunction

    task automatic clear_fault_state;
        begin
            @(negedge clk);
            fault_clear = 1'b1;
            @(posedge clk); #1;
            check_ok(!fault_request, "fault clear");
            fault_clear = 1'b0;
        end
    endtask

    task automatic install_generation(
        input logic [GENERATION_WIDTH-1:0] requested_generation,
        input logic expect_accept
    );
        begin
            @(negedge clk);
            generation_set_value = requested_generation;
            generation_set_valid = 1'b1;
            #1;
            check_ok(generation_set_ready, "generation authority handshake ready");
            @(posedge clk); #1;
            if (expect_accept) begin
                check_ok(generation_set_accepted && !generation_set_rejected,
                         "fresh generation accepted");
                check_ok(generation_active && (ring_generation == requested_generation),
                         "fresh generation activates ring");
            end else begin
                check_ok(!generation_set_accepted && generation_set_rejected,
                         "reused or wrapped generation rejected");
                check_ok(!generation_active && protocol_fault_pulse && fault_request,
                         "bad generation keeps ring fail closed");
            end
            generation_set_valid = 1'b0;
        end
    endtask

    task automatic pulse_ring_reset;
        logic [GENERATION_WIDTH-1:0] old_generation;
        begin
            old_generation = ring_generation;
            @(negedge clk);
            ring_reset = 1'b1;
            @(posedge clk); #1;
            ring_reset = 1'b0;
            check_ok(!generation_active, "ring reset invalidates generation");
            check_ok(free_slots == SLOT_COUNT, "ring reset frees all slots");
            check_ok(!write_in_progress && !ps_offer_valid, "ring reset clears pending and offers");
            check_ok(count_slots(SLOT_FREE) == SLOT_COUNT, "ring reset slot states");
            install_generation(old_generation + 1'b1, 1'b1);
        end
    endtask

    task automatic publish_single(
        input logic source_stdt,
        input logic [RECORD_BITS-1:0] record_value,
        output logic [SLOT_INDEX_WIDTH-1:0] written_slot
    );
        begin
            @(negedge clk);
            if (source_stdt) begin
                stdt_record = record_value;
                stdt_valid = 1'b1;
            end else begin
                addt_record = record_value;
                addt_valid = 1'b1;
            end
            #1;
            while (source_stdt ? !stdt_ready : !addt_ready)
                @(negedge clk);
            @(posedge clk); #1;
            check_ok(source_stdt ? stdt_accepted : addt_accepted, "single ingress accepted");
            written_slot = dut.pending_slot_addt;
            check_ok(dut.slot_state[written_slot] == SLOT_PL_WRITING, "single enters PL_WRITING");
            check_ok(!(ps_offer_valid && (ps_offer_slot == written_slot)),
                     "PL_WRITING slot is not offered");
            addt_valid = 1'b0;
            stdt_valid = 1'b0;
            addt_record = ~record_value;
            stdt_record = ~record_value;
            while (dut.slot_state[written_slot] != SLOT_COMMITTED) begin
                @(posedge clk); #1;
            end
            check_ok(dut.slot_state[written_slot] == SLOT_COMMITTED, "single commit");
        end
    endtask

    task automatic publish_pair(
        input logic [RECORD_BITS-1:0] addt_value,
        input logic [RECORD_BITS-1:0] stdt_value,
        output logic [SLOT_INDEX_WIDTH-1:0] addt_slot,
        output logic [SLOT_INDEX_WIDTH-1:0] stdt_slot
    );
        logic [BATCH_WIDTH-1:0] pair_batch;
        logic [SEQUENCE_WIDTH-1:0] addt_seq;
        begin
            @(negedge clk);
            addt_record = addt_value;
            stdt_record = stdt_value;
            addt_valid = 1'b1;
            stdt_valid = 1'b1;
            #1;
            while (!addt_ready || !stdt_ready)
                @(negedge clk);
            @(posedge clk); #1;
            check_ok(addt_accepted && stdt_accepted, "pair accepted atomically");
            addt_slot = dut.pending_slot_addt;
            stdt_slot = dut.pending_slot_stdt;
            check_ok(addt_slot != stdt_slot, "pair uses distinct slots");
            check_ok((dut.slot_state[addt_slot] == SLOT_PL_WRITING) &&
                     (dut.slot_state[stdt_slot] == SLOT_PL_WRITING), "pair enters PL_WRITING together");
            check_ok(!(ps_offer_valid &&
                       ((ps_offer_slot == addt_slot) || (ps_offer_slot == stdt_slot))),
                     "pair slots are hidden before common commit");
            pair_batch = dut.slot_batch_id[addt_slot];
            addt_seq = dut.slot_sequence[addt_slot];
            check_ok(dut.slot_batch_id[stdt_slot] == pair_batch, "pair common simultaneity batch");
            check_ok(!dut.slot_source_stdt[addt_slot] && dut.slot_source_stdt[stdt_slot],
                     "pair source tags ADDT then STDT");
            check_ok(dut.slot_sequence[stdt_slot] == addt_seq + 1'b1,
                     "pair deterministic ADDT then STDT sequence");
            addt_valid = 1'b0;
            stdt_valid = 1'b0;
            addt_record = ~addt_value;
            stdt_record = ~stdt_value;
            while ((dut.slot_state[addt_slot] != SLOT_COMMITTED) ||
                   (dut.slot_state[stdt_slot] != SLOT_COMMITTED)) begin
                @(posedge clk); #1;
            end
            check_ok((dut.slot_state[addt_slot] == SLOT_COMMITTED) &&
                     (dut.slot_state[stdt_slot] == SLOT_COMMITTED), "pair common commit");
        end
    endtask

    task automatic claim_head(
        output logic [SLOT_INDEX_WIDTH-1:0] claimed_slot,
        output logic [GENERATION_WIDTH-1:0] claimed_generation,
        output logic [INCARNATION_WIDTH-1:0] claimed_incarnation,
        output logic [SEQUENCE_WIDTH-1:0] claimed_sequence,
        output logic claimed_source_stdt,
        output logic [BATCH_WIDTH-1:0] claimed_batch
    );
        begin
            while (!ps_offer_valid)
                @(posedge clk);
            @(negedge clk);
            claimed_slot = ps_offer_slot;
            claimed_generation = ps_offer_generation;
            claimed_incarnation = ps_offer_incarnation;
            claimed_sequence = ps_offer_sequence;
            claimed_source_stdt = ps_offer_source_stdt;
            claimed_batch = ps_offer_batch_id;
            ps_claim_slot = claimed_slot;
            ps_claim_generation = claimed_generation;
            ps_claim_incarnation = claimed_incarnation;
            ps_claim_sequence = claimed_sequence;
            ps_claim_valid = 1'b1;
            @(posedge clk); #1;
            check_ok(ps_claim_accepted, "exact claim accepted");
            check_ok(dut.slot_state[claimed_slot] == SLOT_PS_OWNED, "claim enters PS_OWNED");
            if ((claims_seen != 0) && (claimed_generation == last_claimed_generation))
                check_ok(claimed_sequence > last_claimed_sequence,
                         "publication sequence monotonic within generation");
            else if (claims_seen != 0)
                check_ok(claimed_generation > last_claimed_generation,
                         "generation monotonic across async sequence restart");
            last_claimed_sequence = claimed_sequence;
            last_claimed_generation = claimed_generation;
            claims_seen = claims_seen + 1;
            ps_claim_valid = 1'b0;
        end
    endtask

    task automatic read_owned_word(
        input logic [SLOT_INDEX_WIDTH-1:0] owned_slot,
        input logic [GENERATION_WIDTH-1:0] owned_generation,
        input logic [INCARNATION_WIDTH-1:0] owned_incarnation,
        input logic [SEQUENCE_WIDTH-1:0] owned_sequence,
        input logic [WORD_INDEX_WIDTH-1:0] requested_word,
        input logic [WORD_WIDTH-1:0] expected_data
    );
        begin
            @(negedge clk);
            ps_read_slot = owned_slot;
            ps_read_generation = owned_generation;
            ps_read_incarnation = owned_incarnation;
            ps_read_sequence = owned_sequence;
            ps_read_word_index = requested_word;
            ps_read_valid = 1'b1;
            @(posedge clk); #1;
            check_ok(ps_read_data_valid, "owned read valid");
            check_ok(ps_read_data == expected_data, "owned read data");
            ps_read_valid = 1'b0;
        end
    endtask

    task automatic release_exact(
        input logic [SLOT_INDEX_WIDTH-1:0] owned_slot,
        input logic [GENERATION_WIDTH-1:0] owned_generation,
        input logic [INCARNATION_WIDTH-1:0] owned_incarnation,
        input logic [SEQUENCE_WIDTH-1:0] owned_sequence
    );
        begin
            @(negedge clk);
            ps_release_slot = owned_slot;
            ps_release_generation = owned_generation;
            ps_release_incarnation = owned_incarnation;
            ps_release_sequence = owned_sequence;
            ps_release_valid = 1'b1;
            @(posedge clk); #1;
            check_ok(ps_release_accepted, "exact release accepted");
            check_ok(dut.slot_state[owned_slot] == SLOT_FREE, "release enters FREE");
            ps_release_valid = 1'b0;
        end
    endtask

    task automatic release_rejected(
        input logic [SLOT_INDEX_WIDTH-1:0] owned_slot,
        input logic [GENERATION_WIDTH-1:0] supplied_generation,
        input logic [INCARNATION_WIDTH-1:0] supplied_incarnation,
        input logic [SEQUENCE_WIDTH-1:0] supplied_sequence,
        input logic [1:0] expected_state
    );
        begin
            @(negedge clk);
            ps_release_slot = owned_slot;
            ps_release_generation = supplied_generation;
            ps_release_incarnation = supplied_incarnation;
            ps_release_sequence = supplied_sequence;
            ps_release_valid = 1'b1;
            @(posedge clk); #1;
            check_ok(!ps_release_accepted, "wrong or stale release rejected");
            check_ok(protocol_fault_pulse && fault_request, "wrong release raises fault");
            check_ok(dut.slot_state[owned_slot] == expected_state, "wrong release leaves state unchanged");
            ps_release_valid = 1'b0;
        end
    endtask

    task automatic expect_ps_conflict(
        input logic request_claim,
        input logic request_read,
        input logic request_release,
        input string label_text
    );
        begin
            @(negedge clk);
            ps_claim_valid = request_claim;
            ps_read_valid = request_read;
            ps_release_valid = request_release;
            #1;
            check_ok(dut.ps_operation_conflict, {label_text, " conflict detected"});
            @(posedge clk); #1;
            check_ok(!ps_claim_accepted && !ps_read_data_valid && !ps_release_accepted,
                     {label_text, " accepts no operation"});
            check_ok(protocol_fault_pulse && fault_request,
                     {label_text, " raises protocol fault"});
            ps_claim_valid = 1'b0;
            ps_read_valid = 1'b0;
            ps_release_valid = 1'b0;
        end
    endtask

    task automatic drain_one;
        begin
            claim_head(token_slot, token_generation, token_incarnation,
                       token_sequence, token_source_stdt, token_batch);
            release_exact(token_slot, token_generation, token_incarnation, token_sequence);
        end
    endtask

    task automatic expect_malformed_ingress(input integer fault_kind);
        integer committed_before;
        logic [SEQUENCE_WIDTH-1:0] sequence_before;
        begin
            committed_before = count_slots(SLOT_COMMITTED);
            sequence_before = dut.next_publication_sequence;
            @(negedge clk);
            addt_record = make_record(32'hC101,32'hC102,32'hC103);
            stdt_record = make_record(32'hC201,32'hC202,32'hC203);
            addt_valid = 1'b0;
            stdt_valid = 1'b0;
            case (fault_kind)
                0: addt_valid = 1'bx;
                1: stdt_valid = 1'bz;
                2: begin
                    addt_valid = 1'b1;
                    addt_record[8*WORD_WIDTH] = 1'bx;
                end
                3: begin
                    addt_valid = 1'b1;
                    stdt_valid = 1'b1;
                    stdt_record[9*WORD_WIDTH] = 1'bz;
                end
                default: begin
                    addt_valid = 1'bx;
                    stdt_valid = 1'bz;
                end
            endcase
            #1;
            check_ok((addt_ready === 1'b0) && (stdt_ready === 1'b0),
                     "malformed ingress backpressured deterministically");
            @(posedge clk); #1;
            check_ok((addt_accepted === 1'b0) && (stdt_accepted === 1'b0) &&
                     (write_in_progress === 1'b0),
                     "malformed ingress accepts no producer");
            check_ok((protocol_fault_pulse === 1'b1) &&
                     (fault_request === 1'b1),
                     "malformed ingress latches protocol fault");
            check_ok((count_slots(SLOT_COMMITTED) == committed_before) &&
                     (count_slots(SLOT_PL_WRITING) == 0) &&
                     (dut.next_publication_sequence == sequence_before),
                     "malformed ingress changes no slot or sequence");
            @(negedge clk);
            addt_valid = 1'b0;
            stdt_valid = 1'b0;
            addt_record = {RECORD_BITS{1'b0}};
            stdt_record = {RECORD_BITS{1'b0}};
            clear_fault_state();
        end
    endtask

    task automatic expect_malformed_ps_request(
        input integer fault_kind,
        input logic [SLOT_INDEX_WIDTH-1:0] owned_slot,
        input logic [GENERATION_WIDTH-1:0] owned_generation,
        input logic [INCARNATION_WIDTH-1:0] owned_incarnation,
        input logic [SEQUENCE_WIDTH-1:0] owned_sequence
    );
        begin
            @(negedge clk);
            ps_claim_valid = 1'b0;
            ps_read_valid = 1'b0;
            ps_release_valid = 1'b0;
            ps_claim_slot = owned_slot;
            ps_claim_generation = owned_generation;
            ps_claim_incarnation = owned_incarnation;
            ps_claim_sequence = owned_sequence;
            ps_read_slot = owned_slot;
            ps_read_word_index = 8;
            ps_read_generation = owned_generation;
            ps_read_incarnation = owned_incarnation;
            ps_read_sequence = owned_sequence;
            ps_release_slot = owned_slot;
            ps_release_generation = owned_generation;
            ps_release_incarnation = owned_incarnation;
            ps_release_sequence = owned_sequence;
            case (fault_kind)
                0: begin
                    ps_claim_valid = 1'b1;
                    ps_claim_sequence = {SEQUENCE_WIDTH{1'bx}};
                end
                1: begin
                    ps_read_valid = 1'b1;
                    ps_read_generation = {GENERATION_WIDTH{1'bz}};
                end
                2: begin
                    ps_release_valid = 1'b1;
                    ps_release_incarnation = {INCARNATION_WIDTH{1'bx}};
                end
                3: ps_claim_valid = 1'bx;
                4: ps_read_valid = 1'bz;
                5: ps_release_valid = 1'bx;
                default: begin
                    ps_claim_valid = 1'bx;
                    ps_read_valid = 1'bz;
                end
            endcase
            #1;
            check_ok((ps_claim_accepted === 1'b0) &&
                     (ps_read_data_valid === 1'b0) &&
                     (ps_release_accepted === 1'b0),
                     "malformed PS request has no combinational authorization");
            @(posedge clk); #1;
            check_ok((protocol_fault_pulse === 1'b1) &&
                     (fault_request === 1'b1),
                     "malformed PS request latches protocol fault");
            check_ok(dut.slot_state[owned_slot] === SLOT_PS_OWNED,
                     "malformed PS request preserves consumer ownership");
            @(negedge clk);
            ps_claim_valid = 1'b0;
            ps_read_valid = 1'b0;
            ps_release_valid = 1'b0;
            clear_fault_state();
        end
    endtask

    initial begin
        $display("TEST afe_protocol_raw_ring start");
        repeat (4) @(posedge clk);
        @(negedge clk);
        reset_n = 1'b1;
        repeat (2) @(posedge clk); #1;
        check_ok((ring_generation == 0) && !generation_active,
                 "hardware reset invalid until external generation");
        check_ok(free_slots == SLOT_COUNT, "hardware reset free count");
        check_ok(!fault_request && !ps_offer_valid, "hardware reset idle");
        install_generation(8'h01, 1'b1);

        // 0. Four-state producer boundary.  Unknown valid controls or any X/Z
        // bit in an asserted record reject the whole ingress bundle.
        expect_malformed_ingress(0);
        expect_malformed_ingress(1);
        expect_malformed_ingress(2);
        expect_malformed_ingress(3);

        // fault_clear is an authorization-shaped control too: X/Z must not
        // accidentally clear a latched fault or admit a producer operation.
        @(negedge clk);
        force fault_clear = 1'bx;
        #1;
        check_ok((addt_ready === 1'b0) && (stdt_ready === 1'b0),
                 "X fault_clear masks producer authorization");
        @(posedge clk); #1;
        check_ok((protocol_fault_pulse === 1'b1) &&
                 (fault_request === 1'b1),
                 "X fault_clear is a fail-closed protocol fault");
        @(negedge clk);
        release fault_clear;
        clear_fault_state();

        @(negedge clk);
        force fault_clear = 1'bz;
        #1;
        check_ok((generation_set_ready === 1'b0) &&
                 (ps_offer_valid === 1'b0),
                 "Z fault_clear masks publication interface");
        @(posedge clk); #1;
        check_ok((protocol_fault_pulse === 1'b1) &&
                 (fault_request === 1'b1),
                 "Z fault_clear is a fail-closed protocol fault");
        @(negedge clk);
        release fault_clear;
        clear_fault_state();

        // Unknown reset is destructive fail-closed, never deasserted-by-X.
        generation_before = ring_generation;
        @(negedge clk); ring_reset = 1'bz;
        #1;
        check_ok((generation_active === 1'b0) &&
                 (addt_ready === 1'b0) && (stdt_ready === 1'b0) &&
                 (ps_offer_valid === 1'b0),
                 "Z reset masks every ownership/producer authorization");
        @(posedge clk); #1;
        check_ok((generation_active === 1'b0) &&
                 (free_slots == SLOT_COUNT) &&
                 (protocol_fault_pulse === 1'b1) &&
                 (fault_request === 1'b1),
                 "Z reset invalidates generation and requests fault");
        @(negedge clk); ring_reset = 1'b0;
        clear_fault_state();
        install_generation(generation_before + 1'b1, 1'b1);

        // 1. A partial multiword image is never readable or offered.  Changing
        // ingress buses after acceptance must not mutate committed storage.
        @(negedge clk);
        addt_record = make_record(32'h11111111, 32'h22222222, 32'h33333333);
        addt_valid = 1'b1;
        #1;
        check_ok(addt_ready, "initial ADDT ready");
        @(posedge clk); #1;
        check_ok(addt_accepted, "initial ADDT accepted");
        ingress_slot_a = dut.pending_slot_addt;
        stale_generation = dut.slot_generation[ingress_slot_a];
        stale_incarnation = dut.slot_incarnation[ingress_slot_a];
        stale_sequence = dut.slot_sequence[ingress_slot_a];
        check_ok(dut.slot_state[ingress_slot_a] == SLOT_PL_WRITING, "torn record state");
        check_ok(!ps_offer_valid, "torn record not offered");
        addt_valid = 1'b0;
        addt_record = make_record(32'hAAAAAAAA, 32'hBBBBBBBB, 32'hCCCCCCCC);

        @(negedge clk);
        ps_read_slot = ingress_slot_a;
        ps_read_generation = stale_generation;
        ps_read_incarnation = stale_incarnation;
        ps_read_sequence = stale_sequence;
        ps_read_word_index = 0;
        ps_read_valid = 1'b1;
        @(posedge clk); #1;
        ps_read_valid = 1'b0;
        check_ok(!ps_read_data_valid, "torn read exposes no valid data");
        check_ok(protocol_fault_pulse && fault_request, "torn read raises fault");
        check_ok(dut.slot_state[ingress_slot_a] == SLOT_PL_WRITING,
                 "torn read does not publish partial body");
        while (dut.slot_state[ingress_slot_a] != SLOT_COMMITTED) begin
            @(posedge clk); #1;
        end
        immutable_w0 = dut.record_mem[(ingress_slot_a*RECORD_WORDS)+8];
        immutable_w1 = dut.record_mem[(ingress_slot_a*RECORD_WORDS)+9];
        immutable_w2 = dut.record_mem[(ingress_slot_a*RECORD_WORDS)+10];
        check_ok((immutable_w0 == 32'h11111111) && (immutable_w1 == 32'h22222222) &&
                 (immutable_w2 == 32'h33333333), "accepted image is complete and immutable");
        check_ok((dut.record_mem[(ingress_slot_a*RECORD_WORDS)+0] == 32'h32573D52) &&
                 (dut.record_mem[(ingress_slot_a*RECORD_WORDS)+1] == 32'h00020100) &&
                 (dut.record_mem[(ingress_slot_a*RECORD_WORDS)+2] == 32'hA5010000) &&
                 (dut.record_mem[(ingress_slot_a*RECORD_WORDS)+3] == 32'h000000DD) &&
                 (dut.record_mem[(ingress_slot_a*RECORD_WORDS)+4] == stale_sequence) &&
                 (dut.record_mem[(ingress_slot_a*RECORD_WORDS)+5] == 0) &&
                 (dut.record_mem[(ingress_slot_a*RECORD_WORDS)+6] == stale_generation) &&
                 (dut.record_mem[(ingress_slot_a*RECORD_WORDS)+7] == 32'hFFFFFFFF) &&
                 (dut.record_mem[(ingress_slot_a*RECORD_WORDS)+61] == dut.slot_batch_id[ingress_slot_a]) &&
                 (dut.record_mem[(ingress_slot_a*RECORD_WORDS)+62] == 0) &&
                 (dut.record_mem[(ingress_slot_a*RECORD_WORDS)+63] == 0),
                 "contradictory ingress ABI identity normalized without repurposing fields");
        repeat (3) @(posedge clk); #1;
        check_ok((dut.record_mem[(ingress_slot_a*RECORD_WORDS)+8] == immutable_w0) &&
                 (dut.record_mem[(ingress_slot_a*RECORD_WORDS)+9] == immutable_w1) &&
                 (dut.record_mem[(ingress_slot_a*RECORD_WORDS)+10] == immutable_w2),
                 "post-commit storage stable");
        @(negedge clk);
        ps_read_valid = 1'b1;
        @(posedge clk); #1;
        ps_read_valid = 1'b0;
        check_ok(!ps_read_data_valid, "committed payload hidden before claim");
        check_ok((dut.slot_state[ingress_slot_a] == SLOT_COMMITTED) && protocol_fault_pulse,
                 "pre-claim read leaves committed ownership intact");
        clear_fault_state();
        claim_head(token_slot, token_generation, token_incarnation,
                   token_sequence, token_source_stdt, token_batch);
        check_ok(!token_source_stdt, "normal ADDT source tag");
        expect_malformed_ps_request(0, token_slot, token_generation,
                                    token_incarnation, token_sequence);
        expect_malformed_ps_request(1, token_slot, token_generation,
                                    token_incarnation, token_sequence);
        expect_malformed_ps_request(2, token_slot, token_generation,
                                    token_incarnation, token_sequence);
        expect_malformed_ps_request(3, token_slot, token_generation,
                                    token_incarnation, token_sequence);
        expect_malformed_ps_request(4, token_slot, token_generation,
                                    token_incarnation, token_sequence);
        expect_malformed_ps_request(5, token_slot, token_generation,
                                    token_incarnation, token_sequence);
        read_owned_word(token_slot, token_generation, token_incarnation, token_sequence, 0, 32'h32573D52);
        read_owned_word(token_slot, token_generation, token_incarnation, token_sequence, 1, 32'h00020100);
        read_owned_word(token_slot, token_generation, token_incarnation, token_sequence, 2, 32'hA5010000);
        read_owned_word(token_slot, token_generation, token_incarnation, token_sequence, 3, 32'h000000DD);
        read_owned_word(token_slot, token_generation, token_incarnation, token_sequence, 4, token_sequence);
        read_owned_word(token_slot, token_generation, token_incarnation, token_sequence, 5, 32'h00000000);
        read_owned_word(token_slot, token_generation, token_incarnation, token_sequence, 6, token_generation);
        read_owned_word(token_slot, token_generation, token_incarnation, token_sequence, 7, 32'hFFFFFFFF);
        read_owned_word(token_slot, token_generation, token_incarnation, token_sequence, 61, token_batch);
        read_owned_word(token_slot, token_generation, token_incarnation, token_sequence, 62, 32'h00000000);
        read_owned_word(token_slot, token_generation, token_incarnation, token_sequence, 63, 32'h00000000);
        read_owned_word(token_slot, token_generation, token_incarnation, token_sequence, 8, 32'h11111111);
        read_owned_word(token_slot, token_generation, token_incarnation, token_sequence, 9, 32'h22222222);
        read_owned_word(token_slot, token_generation, token_incarnation, token_sequence, 10, 32'h33333333);
        release_exact(token_slot, token_generation, token_incarnation, token_sequence);

        // 2. Same-cycle ADDT+STDT gets one batch and an explicit deterministic
        // merge order without asserting physical precedence.
        publish_pair(make_record(32'hA1000001, 32'hA2000002, 32'hA3000003),
                     make_record(32'hB1000001, 32'hB2000002, 32'hB3000003),
                     ingress_slot_a, ingress_slot_b);
        claim_head(token_slot, token_generation, token_incarnation,
                   token_sequence, token_source_stdt, token_batch);
        check_ok(!token_source_stdt, "pair ADDT offered first");
        read_owned_word(token_slot, token_generation, token_incarnation, token_sequence, 2, 32'hA5010000);
        read_owned_word(token_slot, token_generation, token_incarnation, token_sequence, 61, token_batch);
        read_owned_word(token_slot, token_generation, token_incarnation, token_sequence, 8, 32'hA1000001);
        release_exact(token_slot, token_generation, token_incarnation, token_sequence);
        claim_head(token2_slot, token2_generation, token2_incarnation,
                   token2_sequence, token2_source_stdt, token2_batch);
        check_ok(token2_source_stdt, "pair STDT offered second");
        check_ok(token2_batch == token_batch, "claimed pair batch IDs match");
        check_ok(token2_sequence == token_sequence + 1'b1, "claimed pair sequence order");
        read_owned_word(token2_slot, token2_generation, token2_incarnation, token2_sequence, 2, 32'hA5020000);
        read_owned_word(token2_slot, token2_generation, token2_incarnation, token2_sequence, 61, token2_batch);
        read_owned_word(token2_slot, token2_generation, token2_incarnation, token2_sequence, 8, 32'hB1000001);
        release_exact(token2_slot, token2_generation, token2_incarnation, token2_sequence);

        // 2b. Consumer ownership is the multiword read lock.  A producer may
        // publish another slot concurrently, but it cannot overwrite or tear
        // any word of the PS_OWNED record.
        publish_single(1'b0,
                       make_record(32'hC1000001,32'hC2000002,32'hC3000003),
                       ingress_slot_a);
        claim_head(token_slot, token_generation, token_incarnation,
                   token_sequence, token_source_stdt, token_batch);
        @(negedge clk);
        addt_record = make_record(32'hD1000001,32'hD2000002,32'hD3000003);
        addt_valid = 1'b1;
        ps_read_slot = token_slot;
        ps_read_generation = token_generation;
        ps_read_incarnation = token_incarnation;
        ps_read_sequence = token_sequence;
        ps_read_word_index = 8;
        ps_read_valid = 1'b1;
        #1;
        check_ok((addt_ready === 1'b1) &&
                 (dut.ps_read_authorized === 1'b1),
                 "concurrent producer/read both qualified");
        @(posedge clk); #1;
        ingress_slot_b = dut.pending_slot_addt;
        check_ok((addt_accepted === 1'b1) &&
                 (ps_read_data_valid === 1'b1) &&
                 (ps_read_data === 32'hC1000001),
                 "concurrent producer/read both accepted exactly");
        check_ok((ingress_slot_b != token_slot) &&
                 (dut.slot_state[token_slot] === SLOT_PS_OWNED) &&
                 (dut.slot_state[ingress_slot_b] === SLOT_PL_WRITING),
                 "producer and consumer retain disjoint ownership");
        @(negedge clk);
        addt_valid = 1'b0;
        ps_read_valid = 1'b0;
        addt_record = ~addt_record;
        read_owned_word(token_slot, token_generation, token_incarnation,
                        token_sequence, 9, 32'hC2000002);
        read_owned_word(token_slot, token_generation, token_incarnation,
                        token_sequence, 10, 32'hC3000003);
        check_ok(dut.slot_state[token_slot] === SLOT_PS_OWNED,
                 "multiword read lock survives concurrent publication");
        while (dut.slot_state[ingress_slot_b] !== SLOT_COMMITTED) begin
            @(posedge clk); #1;
        end
        read_owned_word(token_slot, token_generation, token_incarnation,
                        token_sequence, 8, 32'hC1000001);
        release_exact(token_slot, token_generation, token_incarnation,
                      token_sequence);
        drain_one();

        // 3. Fill, full rejection, drain, and reuse after allocation wrap.
        publish_single(1'b0, make_record(32'h00000101,32'h00000201,32'h00000301), ingress_slot_a);
        publish_single(1'b1, make_record(32'h00000102,32'h00000202,32'h00000302), ingress_slot_a);
        publish_single(1'b0, make_record(32'h00000103,32'h00000203,32'h00000303), ingress_slot_a);
        publish_single(1'b1, make_record(32'h00000104,32'h00000204,32'h00000304), ingress_slot_a);
        check_ok((free_slots == 0) && (count_slots(SLOT_COMMITTED) == SLOT_COUNT), "ring full without overwrite");
        seq_before = dut.next_publication_sequence;
        @(negedge clk);
        addt_record = make_record(32'hDEAD0001,32'hDEAD0002,32'hDEAD0003);
        addt_valid = 1'b1;
        #1;
        check_ok(!addt_ready, "full ring backpressure");
        @(posedge clk); #1;
        addt_valid = 1'b0;
        check_ok(overflow_pulse && fault_request && !addt_accepted, "full ring overflow fault");
        check_ok(dut.next_publication_sequence == seq_before, "full rejection consumes no sequence");
        check_ok(count_slots(SLOT_COMMITTED) == SLOT_COUNT, "full rejection changes no slot");
        clear_fault_state();
        repeat (SLOT_COUNT) drain_one();
        check_ok(free_slots == SLOT_COUNT, "full ring drains");
        publish_single(1'b0, make_record(32'h00001234,32'h0000BABE,32'h0000CAFE), ingress_slot_a);
        check_ok(dut.slot_incarnation[ingress_slot_a] > 1, "slot incarnation advances on wrap reuse");
        drain_one();

        // 4. With one slot left, a same-cycle pair is rejected as a unit.
        pulse_ring_reset();
        publish_single(1'b0, make_record(32'h1301,32'h1302,32'h1303), ingress_slot_a);
        publish_single(1'b0, make_record(32'h2301,32'h2302,32'h2303), ingress_slot_a);
        publish_single(1'b0, make_record(32'h3301,32'h3302,32'h3303), ingress_slot_a);
        check_ok(free_slots == 1, "one slot left setup");
        seq_before = dut.next_publication_sequence;
        @(negedge clk);
        addt_record = make_record(32'h4301,32'h4302,32'h4303);
        stdt_record = make_record(32'h5301,32'h5302,32'h5303);
        addt_valid = 1'b1;
        stdt_valid = 1'b1;
        #1;
        check_ok(!addt_ready && !stdt_ready, "pair backpressured with one slot");
        @(posedge clk); #1;
        addt_valid = 1'b0;
        stdt_valid = 1'b0;
        check_ok(overflow_pulse && fault_request, "one-slot pair rejection faults");
        check_ok(!addt_accepted && !stdt_accepted, "one-slot pair has no partial accept");
        check_ok((count_slots(SLOT_COMMITTED) == 3) && (count_slots(SLOT_PL_WRITING) == 0),
                 "one-slot pair has no partial publication");
        check_ok(dut.next_publication_sequence == seq_before, "atomic pair rejection consumes no identity");
        clear_fault_state();
        repeat (3) drain_one();

        // 5. Generation, incarnation and sequence are all mandatory on release.
        publish_single(1'b1, make_record(32'h6301,32'h6302,32'h6303), ingress_slot_a);
        claim_head(token_slot, token_generation, token_incarnation,
                   token_sequence, token_source_stdt, token_batch);
        release_rejected(token_slot, token_generation + 1'b1, token_incarnation,
                         token_sequence, SLOT_PS_OWNED);
        clear_fault_state();
        release_rejected(token_slot, token_generation, token_incarnation + 1'b1,
                         token_sequence, SLOT_PS_OWNED);
        clear_fault_state();
        release_rejected(token_slot, token_generation, token_incarnation,
                         token_sequence + 1'b1, SLOT_PS_OWNED);
        clear_fault_state();
        release_exact(token_slot, token_generation, token_incarnation, token_sequence);
        release_rejected(token_slot, token_generation, token_incarnation,
                         token_sequence, SLOT_FREE);
        clear_fault_state();

        // 6. Reset during PL_WRITING cancels the publication and invalidates its
        // token while preserving the monotonic sequence allocator.
        @(negedge clk);
        addt_record = make_record(32'h7301,32'h7302,32'h7303);
        addt_valid = 1'b1;
        #1;
        check_ok(addt_ready, "reset-during-write setup ready");
        @(posedge clk); #1;
        addt_valid = 1'b0;
        stale_slot = dut.pending_slot_addt;
        stale_generation = dut.slot_generation[stale_slot];
        stale_incarnation = dut.slot_incarnation[stale_slot];
        stale_sequence = dut.slot_sequence[stale_slot];
        seq_before = dut.next_publication_sequence;
        generation_before = ring_generation;
        @(negedge clk);
        ring_reset = 1'b1;
        @(posedge clk); #1;
        ring_reset = 1'b0;
        check_ok(!generation_active && (ring_generation == generation_before),
                 "write reset requires a new external generation");
        check_ok(!write_in_progress && !ps_offer_valid && (free_slots == SLOT_COUNT),
                 "write reset cancels uncommitted image");
        check_ok(dut.next_publication_sequence == seq_before, "write reset does not roll sequence back");
        release_rejected(stale_slot, stale_generation, stale_incarnation, stale_sequence, SLOT_FREE);
        clear_fault_state();
        install_generation(generation_before + 1'b1, 1'b1);

        // 7. Reset of a committed record makes it permanently unclaimable.
        publish_single(1'b0, make_record(32'h8301,32'h8302,32'h8303), ingress_slot_a);
        check_ok(ps_offer_valid, "committed reset setup offer");
        pulse_ring_reset();
        check_ok(!ps_offer_valid, "committed reset removes offer");

        // 8. Async reset while owned must not permit an old token to alias a new
        // payload.  The prior generation is explicitly rejected before a newer
        // external epoch re-enables the ring.
        publish_single(1'b0, make_record(32'h9301,32'h9302,32'h9303), ingress_slot_a);
        claim_head(token_slot, token_generation, token_incarnation,
                   token_sequence, token_source_stdt, token_batch);
        check_ok(token_slot == 0, "owned reset setup uses slot zero");
        stale_slot = token_slot;
        stale_generation = token_generation;
        stale_incarnation = token_incarnation;
        stale_sequence = token_sequence;
        @(negedge clk);
        reset_n = 1'b0;
        #1;
        check_ok(!generation_active && (free_slots == SLOT_COUNT) && !ps_offer_valid,
                 "async reset invalidates owned token and generation");
        @(negedge clk);
        reset_n = 1'b1;
        repeat (2) @(posedge clk); #1;
        install_generation(stale_generation, 1'b0);
        clear_fault_state();
        install_generation(stale_generation + 1'b1, 1'b1);

        @(negedge clk);
        ps_read_slot = stale_slot;
        ps_read_generation = stale_generation;
        ps_read_incarnation = stale_incarnation;
        ps_read_sequence = stale_sequence;
        ps_read_word_index = 0;
        ps_read_valid = 1'b1;
        @(posedge clk); #1;
        ps_read_valid = 1'b0;
        check_ok(!ps_read_data_valid && protocol_fault_pulse, "owned reset rejects stale read");
        clear_fault_state();

        publish_single(1'b1, make_record(32'hA301,32'hA302,32'hA303), ingress_slot_a);
        claim_head(token2_slot, token2_generation, token2_incarnation,
                   token2_sequence, token2_source_stdt, token2_batch);
        check_ok(token2_slot == stale_slot, "post-reset slot reuse");
        check_ok(token2_generation != stale_generation,
                 "post-reset payload uses a distinct external generation");
        release_rejected(stale_slot, stale_generation, stale_incarnation,
                         stale_sequence, SLOT_PS_OWNED);
        clear_fault_state();
        read_owned_word(token2_slot, token2_generation, token2_incarnation,
                        token2_sequence, 8, 32'hA301);
        release_exact(token2_slot, token2_generation, token2_incarnation, token2_sequence);

        // 9. PS arbitration permits at most one operation per cycle.  Every
        // pair and the triple are rejected as one bundle; valid individual
        // tokens must not make a conflicted sub-operation take effect.

        // claim + read, targeting distinct committed and owned slots.
        publish_single(1'b0, make_record(32'hB101,32'hB102,32'hB103), ingress_slot_a);
        claim_head(token2_slot, token2_generation, token2_incarnation,
                   token2_sequence, token2_source_stdt, token2_batch);
        stale_slot = token2_slot;
        stale_generation = token2_generation;
        stale_incarnation = token2_incarnation;
        stale_sequence = token2_sequence;
        publish_single(1'b0, make_record(32'hB201,32'hB202,32'hB203), ingress_slot_b);
        token_slot = ps_offer_slot;
        token_generation = ps_offer_generation;
        token_incarnation = ps_offer_incarnation;
        token_sequence = ps_offer_sequence;
        check_ok(token_slot != stale_slot, "claim+read setup uses distinct slots");
        ps_claim_slot = token_slot;
        ps_claim_generation = token_generation;
        ps_claim_incarnation = token_incarnation;
        ps_claim_sequence = token_sequence;
        ps_read_slot = stale_slot;
        ps_read_generation = stale_generation;
        ps_read_incarnation = stale_incarnation;
        ps_read_sequence = stale_sequence;
        ps_read_word_index = 8;
        expect_ps_conflict(1'b1, 1'b1, 1'b0, "claim+read different slots");
        check_ok((dut.slot_state[token_slot] == SLOT_COMMITTED) &&
                 (dut.slot_state[stale_slot] == SLOT_PS_OWNED),
                 "claim+read leaves both ownership states unchanged");
        clear_fault_state();
        release_exact(stale_slot, stale_generation, stale_incarnation, stale_sequence);
        claim_head(token_slot, token_generation, token_incarnation,
                   token_sequence, token_source_stdt, token_batch);
        release_exact(token_slot, token_generation, token_incarnation, token_sequence);

        // claim + release, also on distinct slots.
        publish_single(1'b0, make_record(32'hB301,32'hB302,32'hB303), ingress_slot_a);
        claim_head(token2_slot, token2_generation, token2_incarnation,
                   token2_sequence, token2_source_stdt, token2_batch);
        stale_slot = token2_slot;
        stale_generation = token2_generation;
        stale_incarnation = token2_incarnation;
        stale_sequence = token2_sequence;
        publish_single(1'b0, make_record(32'hB401,32'hB402,32'hB403), ingress_slot_b);
        token_slot = ps_offer_slot;
        token_generation = ps_offer_generation;
        token_incarnation = ps_offer_incarnation;
        token_sequence = ps_offer_sequence;
        check_ok(token_slot != stale_slot, "claim+release setup uses distinct slots");
        ps_claim_slot = token_slot;
        ps_claim_generation = token_generation;
        ps_claim_incarnation = token_incarnation;
        ps_claim_sequence = token_sequence;
        ps_release_slot = stale_slot;
        ps_release_generation = stale_generation;
        ps_release_incarnation = stale_incarnation;
        ps_release_sequence = stale_sequence;
        expect_ps_conflict(1'b1, 1'b0, 1'b1, "claim+release different slots");
        check_ok((dut.slot_state[token_slot] == SLOT_COMMITTED) &&
                 (dut.slot_state[stale_slot] == SLOT_PS_OWNED),
                 "claim+release leaves both ownership states unchanged");
        clear_fault_state();
        release_exact(stale_slot, stale_generation, stale_incarnation, stale_sequence);
        claim_head(token_slot, token_generation, token_incarnation,
                   token_sequence, token_source_stdt, token_batch);
        release_exact(token_slot, token_generation, token_incarnation, token_sequence);

        // read + release on the same owned slot proves that even two otherwise
        // valid operations cannot be serialized implicitly within one cycle.
        publish_single(1'b1, make_record(32'hB501,32'hB502,32'hB503), ingress_slot_a);
        claim_head(token_slot, token_generation, token_incarnation,
                   token_sequence, token_source_stdt, token_batch);
        ps_read_slot = token_slot;
        ps_read_generation = token_generation;
        ps_read_incarnation = token_incarnation;
        ps_read_sequence = token_sequence;
        ps_read_word_index = 8;
        ps_release_slot = token_slot;
        ps_release_generation = token_generation;
        ps_release_incarnation = token_incarnation;
        ps_release_sequence = token_sequence;
        expect_ps_conflict(1'b0, 1'b1, 1'b1, "read+release same slot");
        check_ok(dut.slot_state[token_slot] == SLOT_PS_OWNED,
                 "read+release leaves owned slot unchanged");
        clear_fault_state();
        release_exact(token_slot, token_generation, token_incarnation, token_sequence);

        // Triple conflict uses three distinct slots: committed for claim and
        // independently owned slots for read and release.
        publish_single(1'b0, make_record(32'hB601,32'hB602,32'hB603), ingress_slot_a);
        claim_head(token_slot, token_generation, token_incarnation,
                   token_sequence, token_source_stdt, token_batch);
        stale_slot = token_slot;
        stale_generation = token_generation;
        stale_incarnation = token_incarnation;
        stale_sequence = token_sequence;
        publish_single(1'b1, make_record(32'hB701,32'hB702,32'hB703), ingress_slot_a);
        claim_head(token2_slot, token2_generation, token2_incarnation,
                   token2_sequence, token2_source_stdt, token2_batch);
        publish_single(1'b0, make_record(32'hB801,32'hB802,32'hB803), ingress_slot_a);
        token_slot = ps_offer_slot;
        token_generation = ps_offer_generation;
        token_incarnation = ps_offer_incarnation;
        token_sequence = ps_offer_sequence;
        check_ok((token_slot != stale_slot) && (token_slot != token2_slot) &&
                 (stale_slot != token2_slot), "triple setup uses three distinct slots");
        ps_claim_slot = token_slot;
        ps_claim_generation = token_generation;
        ps_claim_incarnation = token_incarnation;
        ps_claim_sequence = token_sequence;
        ps_read_slot = stale_slot;
        ps_read_generation = stale_generation;
        ps_read_incarnation = stale_incarnation;
        ps_read_sequence = stale_sequence;
        ps_read_word_index = 8;
        ps_release_slot = token2_slot;
        ps_release_generation = token2_generation;
        ps_release_incarnation = token2_incarnation;
        ps_release_sequence = token2_sequence;
        expect_ps_conflict(1'b1, 1'b1, 1'b1, "claim+read+release three slots");
        check_ok((dut.slot_state[token_slot] == SLOT_COMMITTED) &&
                 (dut.slot_state[stale_slot] == SLOT_PS_OWNED) &&
                 (dut.slot_state[token2_slot] == SLOT_PS_OWNED),
                 "triple conflict leaves all three slots unchanged");
        clear_fault_state();

        // Synchronous ring reset has priority over the same triple.  It
        // invalidates all operations without reporting the suppressed bundle
        // as a protocol fault.
        generation_before = ring_generation;
        @(negedge clk);
        ps_claim_valid = 1'b1;
        ps_read_valid = 1'b1;
        ps_release_valid = 1'b1;
        ring_reset = 1'b1;
        @(posedge clk); #1;
        check_ok(!ps_claim_accepted && !ps_read_data_valid && !ps_release_accepted,
                 "ring reset suppresses triple accepts");
        check_ok(!protocol_fault_pulse && !fault_request,
                 "ring reset suppresses triple fault");
        check_ok(!generation_active && (free_slots == SLOT_COUNT) && !ps_offer_valid,
                 "ring reset invalidates conflicted ownership state");
        ps_claim_valid = 1'b0;
        ps_read_valid = 1'b0;
        ps_release_valid = 1'b0;
        ring_reset = 1'b0;
        install_generation(generation_before + 1'b1, 1'b1);

        // Async reset likewise dominates a claim+read conflict and clears its
        // outputs immediately rather than accepting or faulting either half.
        publish_single(1'b0, make_record(32'hB901,32'hB902,32'hB903), ingress_slot_a);
        claim_head(token2_slot, token2_generation, token2_incarnation,
                   token2_sequence, token2_source_stdt, token2_batch);
        publish_single(1'b0, make_record(32'hBA01,32'hBA02,32'hBA03), ingress_slot_b);
        token_slot = ps_offer_slot;
        token_generation = ps_offer_generation;
        token_incarnation = ps_offer_incarnation;
        token_sequence = ps_offer_sequence;
        ps_claim_slot = token_slot;
        ps_claim_generation = token_generation;
        ps_claim_incarnation = token_incarnation;
        ps_claim_sequence = token_sequence;
        ps_read_slot = token2_slot;
        ps_read_generation = token2_generation;
        ps_read_incarnation = token2_incarnation;
        ps_read_sequence = token2_sequence;
        ps_read_word_index = 8;
        generation_before = ring_generation;
        @(negedge clk);
        ps_claim_valid = 1'b1;
        ps_read_valid = 1'b1;
        reset_n = 1'b0;
        #1;
        check_ok(!ps_claim_accepted && !ps_read_data_valid && !ps_release_accepted,
                 "async reset suppresses pair accepts");
        check_ok(!protocol_fault_pulse && !fault_request,
                 "async reset suppresses pair fault");
        check_ok(!generation_active && (free_slots == SLOT_COUNT) && !ps_offer_valid,
                 "async reset invalidates conflicted ownership state");
        @(negedge clk);
        ps_claim_valid = 1'b0;
        ps_read_valid = 1'b0;
        reset_n = 1'b1;
        repeat (2) @(posedge clk); #1;
        install_generation(generation_before + 1'b1, 1'b1);

        // 10. Publication-sequence exhaustion: the boundary pair receives
        // FFFE then FFFF and is committed atomically; wrap to zero disables all
        // further ingress until async reset plus a newer external generation.
        force dut.next_publication_sequence = 16'hFFFE;
        fork
            begin
                publish_pair(make_record(32'hCA01,32'hCA02,32'hCA03),
                             make_record(32'hCB01,32'hCB02,32'hCB03),
                             ingress_slot_a, ingress_slot_b);
            end
            begin
                wait ((addt_valid === 1'b1) && (stdt_valid === 1'b1) &&
                      (addt_ready === 1'b1) && (stdt_ready === 1'b1));
                // Release before the acceptance edge: the DUT sees FFFE and
                // its own sequential increment must produce zero.
                #1 release dut.next_publication_sequence;
            end
        join
        check_ok(dut.next_publication_sequence === 16'h0000,
                 "pair boundary exhausts publication sequence without alias");
        claim_head(token_slot, token_generation, token_incarnation,
                   token_sequence, token_source_stdt, token_batch);
        check_ok((token_sequence === 16'hFFFE) && !token_source_stdt,
                 "boundary pair ADDT sequence");
        release_exact(token_slot, token_generation, token_incarnation,
                      token_sequence);
        claim_head(token2_slot, token2_generation, token2_incarnation,
                   token2_sequence, token2_source_stdt, token2_batch);
        check_ok((token2_sequence === 16'hFFFF) && token2_source_stdt &&
                 (token2_batch === token_batch),
                 "boundary pair STDT sequence and batch");
        release_exact(token2_slot, token2_generation, token2_incarnation,
                      token2_sequence);
        @(negedge clk);
        addt_record = make_record(32'hCC01,32'hCC02,32'hCC03);
        addt_valid = 1'b1;
        #1;
        check_ok(addt_ready === 1'b0,
                 "exhausted publication sequence backpressures ingress");
        @(posedge clk); #1;
        addt_valid = 1'b0;
        check_ok((addt_accepted === 1'b0) &&
                 (protocol_fault_pulse === 1'b1) &&
                 (fault_request === 1'b1),
                 "sequence exhaustion rejects without publication");
        clear_fault_state();
        generation_before = ring_generation;
        @(negedge clk); reset_n = 1'b0;
        #1;
        check_ok((generation_active === 1'b0) &&
                 (ps_offer_valid === 1'b0),
                 "async reset invalidates exhausted generation");
        @(negedge clk); reset_n = 1'b1;
        repeat (2) @(posedge clk); #1;
        install_generation(generation_before + 1'b1, 1'b1);

        // 11. Generation wrap/reuse is terminally fail closed until a wider
        // external epoch domain or full authority re-provisioning is supplied.
        @(negedge clk);
        ring_reset = 1'b1;
        @(posedge clk); #1;
        ring_reset = 1'b0;
        check_ok(!generation_active, "wrap setup invalidates current generation");
        install_generation(8'hFF, 1'b1);
        @(negedge clk);
        ring_reset = 1'b1;
        @(posedge clk); #1;
        ring_reset = 1'b0;
        install_generation(8'h00, 1'b0);
        clear_fault_state();
        install_generation(8'hFF, 1'b0);
        clear_fault_state();
        check_ok(!generation_active, "generation reuse/wrap remains fail closed");

        check_ok(free_slots == SLOT_COUNT, "final ring empty");
        check_ok(!fault_request, "final fault clear");
        check_ok(claims_seen >= 14, "sequence monotonicity exercised across wrap and reset");

        if (errors == 0)
            $display("PASS afe_protocol_raw_ring tests=%0d", claims_seen);
        else
            $display("FAIL afe_protocol_raw_ring errors=%0d tests=%0d", errors, claims_seen);
        $finish;
    end
endmodule
