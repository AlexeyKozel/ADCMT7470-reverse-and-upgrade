`timescale 1ns / 1ps

// AFE_PL_ABI_V2: one atomically published descriptor slot.
//
// This is intentionally an abstract block without AXI, a sequencer, or
// physical outputs. The external validator reads only the private snapshot
// through snapshot_rd_* and returns validation_accept/reject. CRC/digest
// verification is performed there: CRC detects content corruption but does
// not replace the ownership FSM.
module afe_submission_slot #(
    parameter integer WORD_WIDTH       = 32,
    parameter integer MAX_WORDS        = 96,
    parameter integer INCARNATION_WIDTH = 32,
    parameter integer SEQUENCE_WIDTH    = 64,
    parameter integer RESET_GEN_WIDTH   = 32,
    parameter integer ADDR_WIDTH = (MAX_WORDS <= 1) ? 1 : $clog2(MAX_WORDS),
    parameter integer COUNT_WIDTH = (MAX_WORDS <= 1) ? 1 : $clog2(MAX_WORDS + 1)
) (
    input  logic                         clk,
    input  logic                         reset_n,

    // PS publication side. Metadata signals model stable published registers;
    // they must remain unchanged from begin through PL ownership.
    input  logic                         ps_begin,
    input  logic                         ps_write_valid,
    input  logic [ADDR_WIDTH-1:0]        ps_write_addr,
    input  logic [WORD_WIDTH-1:0]        ps_write_data,
    input  logic                         ps_commit,
    input  logic [INCARNATION_WIDTH-1:0] ps_incarnation,
    input  logic [SEQUENCE_WIDTH-1:0]    ps_commit_sequence,
    input  logic [COUNT_WIDTH-1:0]       ps_expected_words,
    // Exact ABI submission_control.descriptor_crc32c_copy.  This is
    // publication metadata, not a trusted content result: the external
    // validator must compare it with the descriptor's stored/computed CRC.
    input  logic [31:0]                  ps_descriptor_crc32c_copy,
    input  logic                         ps_release,
    input  logic [RESET_GEN_WIDTH-1:0]   reset_generation,
    // External reset/boot authority. After every reset_n assertion the slot
    // remains unusable until it sees valid+fresh with a new nonzero token.
    // fresh is required only for the first accepted begin of that reset epoch.
    input  logic                         reset_generation_valid,
    input  logic                         reset_generation_fresh,

    // Future descriptor validator and execution owner.
    input  logic                         validation_accept,
    input  logic                         validation_reject,
    input  logic [INCARNATION_WIDTH-1:0] validation_response_incarnation,
    input  logic [SEQUENCE_WIDTH-1:0]    validation_response_commit_sequence,
    input  logic [RESET_GEN_WIDTH-1:0]   validation_response_reset_generation,
    input  logic [31:0]                  validation_response_descriptor_crc32c_copy,
    input  logic                         pl_done,

    // Snapshot read window. It becomes validation-ready only after the full
    // word-by-word copy and a second stability check of publication metadata.
    input  logic [ADDR_WIDTH-1:0]        snapshot_rd_addr,
    output logic [WORD_WIDTH-1:0]        snapshot_rd_data,
    output logic                         snapshot_validate_request,
    output logic                         snapshot_valid,
    output logic [COUNT_WIDTH-1:0]       snapshot_word_count,
    output logic [INCARNATION_WIDTH-1:0] snapshot_incarnation,
    output logic [SEQUENCE_WIDTH-1:0]    snapshot_commit_sequence,
    output logic [RESET_GEN_WIDTH-1:0]   snapshot_reset_generation,
    output logic [31:0]                  snapshot_descriptor_crc32c_copy,
    output logic [INCARNATION_WIDTH-1:0] validation_request_incarnation,
    output logic [SEQUENCE_WIDTH-1:0]    validation_request_commit_sequence,
    output logic [RESET_GEN_WIDTH-1:0]   validation_request_reset_generation,
    output logic [31:0]                  validation_request_descriptor_crc32c_copy,

    // State/handshake observability.  content_validated means only that the
    // immutable descriptor snapshot passed the external content validator.
    // It is not a platform/session/live-output authorization.
    output logic [2:0]                   slot_state,
    output logic                         content_validated,
    output logic                         reset_generation_armed,
    output logic                         ps_begin_accepted,
    output logic                         ps_write_accepted,
    output logic                         ps_commit_accepted,
    output logic                         validation_accepted,
    output logic                         pl_done_accepted,
    output logic                         ps_release_accepted,
    output logic                         request_rejected,
    output logic                         error_valid,
    output logic [7:0]                   error_code
);

    localparam logic [2:0] STATE_FREE       = 3'd0;
    localparam logic [2:0] STATE_PS_WRITING = 3'd1;
    localparam logic [2:0] STATE_COMMITTED  = 3'd2;
    localparam logic [2:0] STATE_PL_OWNED   = 3'd3;
    localparam logic [2:0] STATE_DONE       = 3'd4;

    localparam logic [7:0] ERR_NONE                 = 8'h00;
    localparam logic [7:0] ERR_MULTIPLE_TRANSITIONS = 8'h01;
    localparam logic [7:0] ERR_ILLEGAL_TRANSITION   = 8'h02;
    localparam logic [7:0] ERR_WRITE_LOCKED         = 8'h03;
    localparam logic [7:0] ERR_WRITE_ADDRESS        = 8'h04;
    localparam logic [7:0] ERR_BEGIN_INCARNATION    = 8'h05;
    localparam logic [7:0] ERR_TORN_COMMIT          = 8'h06;
    localparam logic [7:0] ERR_COMMIT_IDENTITY      = 8'h07;
    localparam logic [7:0] ERR_PUBLICATION_MUTATED  = 8'h08;
    localparam logic [7:0] ERR_EARLY_VALIDATION     = 8'h09;
    localparam logic [7:0] ERR_VALIDATION_REJECTED  = 8'h0a;
    localparam logic [7:0] ERR_RESET_GENERATION     = 8'h0b;
    localparam logic [7:0] ERR_NONMONOTONIC_IDENTITY = 8'h0c;
    localparam logic [7:0] ERR_VALIDATION_TOKEN     = 8'h0d;

    logic [WORD_WIDTH-1:0] descriptor_memory [0:MAX_WORDS-1];
    logic [WORD_WIDTH-1:0] snapshot_memory   [0:MAX_WORDS-1];
    logic [MAX_WORDS-1:0]  descriptor_written;
    logic [INCARNATION_WIDTH-1:0] active_incarnation;
    logic [RESET_GEN_WIDTH-1:0]   active_reset_generation;
    logic [RESET_GEN_WIDTH-1:0]   established_reset_generation;
    // These two registers intentionally have no reset_n assignment. They
    // retain the last accepted external generation across a logical async
    // reset. Initial values cover configuration/power-up; reset_generation_fresh
    // is still mandatory, so PL reload does not claim autonomous freshness.
    logic [RESET_GEN_WIDTH-1:0]   retained_reset_generation = {RESET_GEN_WIDTH{1'b0}};
    logic                         retained_reset_generation_valid = 1'b0;
    logic [INCARNATION_WIDTH-1:0] last_commit_incarnation;
    logic [SEQUENCE_WIDTH-1:0]    last_commit_sequence;
    logic                         last_commit_identity_valid;
    logic [ADDR_WIDTH-1:0]        copy_index;
    logic                         copy_complete;
    logic                         publication_tuple_known;
    logic                         snapshot_tuple_known;
    logic                         validation_response_tuple_known;
    logic                         publication_identity_stable;
    logic                         validation_response_tuple_matches;
    logic                         validation_response_controls_known;
    logic                         accepting_new_generation;
    logic [3:0]                   transition_request_count;
    integer                       reset_index;

    function automatic logic descriptor_is_exact(
        input logic [COUNT_WIDTH-1:0] expected_count
    );
        integer word_index;
        begin
            // ABI v2 production descriptor is exactly MAX_WORDS words. A
            // shorter publication is rejected instead of inheriting a stale
            // tail from an earlier slot incarnation.
            descriptor_is_exact = (expected_count == MAX_WORDS);
            for (word_index = 0; word_index < MAX_WORDS; word_index = word_index + 1) begin
                if (word_index < expected_count) begin
                    if (!descriptor_written[word_index])
                        descriptor_is_exact = 1'b0;
                end else if (descriptor_written[word_index]) begin
                    descriptor_is_exact = 1'b0;
                end
            end
        end
    endfunction

    always_comb begin
        transition_request_count = {3'b000, ps_begin} +
                                   {3'b000, ps_commit} +
                                   {3'b000, validation_accept} +
                                   {3'b000, validation_reject} +
                                   {3'b000, pl_done} +
                                   {3'b000, ps_release};

        // Reduction XOR is X if any vector bit is X/Z.  Case inequality against
        // X therefore makes explicit knownness predicates; case equality alone
        // would incorrectly consider X===X or Z===Z a match.
        publication_tuple_known =
            ((^ps_incarnation) !== 1'bx) &&
            ((^ps_commit_sequence) !== 1'bx) &&
            ((^ps_expected_words) !== 1'bx) &&
            ((^reset_generation) !== 1'bx) &&
            ((^ps_descriptor_crc32c_copy) !== 1'bx) &&
            ((reset_generation_valid === 1'b0) ||
             (reset_generation_valid === 1'b1));

        snapshot_tuple_known =
            ((^snapshot_incarnation) !== 1'bx) &&
            ((^snapshot_commit_sequence) !== 1'bx) &&
            ((^snapshot_word_count) !== 1'bx) &&
            ((^snapshot_reset_generation) !== 1'bx) &&
            ((^snapshot_descriptor_crc32c_copy) !== 1'bx);

        validation_response_tuple_known =
            ((^validation_response_incarnation) !== 1'bx) &&
            ((^validation_response_commit_sequence) !== 1'bx) &&
            ((^validation_response_reset_generation) !== 1'bx) &&
            ((^validation_response_descriptor_crc32c_copy) !== 1'bx);

        // Every predicate below is exactly known true or known false in
        // four-state simulation.  X/Z metadata can never become authorization.
        publication_identity_stable =
            publication_tuple_known && snapshot_tuple_known &&
            (ps_incarnation === snapshot_incarnation) &&
            (ps_commit_sequence === snapshot_commit_sequence) &&
            (ps_expected_words === snapshot_word_count) &&
            (reset_generation === snapshot_reset_generation) &&
            (ps_descriptor_crc32c_copy === snapshot_descriptor_crc32c_copy) &&
            (reset_generation_valid === 1'b1) &&
            (reset_generation_armed === 1'b1);

        // A validator response is meaningful only for the exact immutable
        // publication tuple.  The CRC copy is deliberately included so a
        // delayed response for identical A->B->A content or a stale control
        // record cannot validate a different publication.
        validation_response_tuple_matches =
            validation_response_tuple_known && snapshot_tuple_known &&
            (validation_response_incarnation === snapshot_incarnation) &&
            (validation_response_commit_sequence === snapshot_commit_sequence) &&
            (validation_response_reset_generation === snapshot_reset_generation) &&
            (validation_response_descriptor_crc32c_copy ===
             snapshot_descriptor_crc32c_copy);

        validation_response_controls_known =
            ((validation_accept === 1'b0) ||
             (validation_accept === 1'b1)) &&
            ((validation_reject === 1'b0) ||
             (validation_reject === 1'b1));

        validation_request_incarnation     = snapshot_incarnation;
        validation_request_commit_sequence = snapshot_commit_sequence;
        validation_request_reset_generation = snapshot_reset_generation;
        validation_request_descriptor_crc32c_copy =
            snapshot_descriptor_crc32c_copy;

        accepting_new_generation = reset_n && (slot_state == STATE_FREE) &&
            ps_begin && !ps_write_valid && (transition_request_count == 1) &&
            !reset_generation_armed && reset_generation_valid &&
            reset_generation_fresh &&
            (reset_generation != {RESET_GEN_WIDTH{1'b0}}) &&
            (!retained_reset_generation_valid ||
             (reset_generation != retained_reset_generation)) &&
            (ps_incarnation != {INCARNATION_WIDTH{1'b0}});

        snapshot_validate_request = (slot_state === STATE_COMMITTED) &&
                                    (copy_complete === 1'b1) &&
                                    (error_valid === 1'b0) &&
                                    publication_identity_stable &&
                                    (ps_write_valid === 1'b0) &&
                                    (transition_request_count === 4'd0);
        content_validated = (slot_state === STATE_PL_OWNED) &&
                            (snapshot_valid === 1'b1) &&
                            (error_valid === 1'b0) &&
                            publication_identity_stable &&
                            (ps_write_valid === 1'b0) &&
                            (transition_request_count === 4'd0);

        // Do not expose a partially copied or stale tail. DONE remains readable
        // only if a complete immutable copy existed before termination.
        if ((copy_complete === 1'b1) &&
            (snapshot_rd_addr < snapshot_word_count) &&
            (snapshot_rd_addr < MAX_WORDS))
            snapshot_rd_data = snapshot_memory[snapshot_rd_addr];
        else
            snapshot_rd_data = {WORD_WIDTH{1'b0}};
    end

    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            slot_state                <= STATE_FREE;
            descriptor_written        <= {MAX_WORDS{1'b0}};
            active_incarnation        <= {INCARNATION_WIDTH{1'b0}};
            active_reset_generation   <= {RESET_GEN_WIDTH{1'b0}};
            established_reset_generation <= {RESET_GEN_WIDTH{1'b0}};
            reset_generation_armed    <= 1'b0;
            last_commit_incarnation   <= {INCARNATION_WIDTH{1'b0}};
            last_commit_sequence      <= {SEQUENCE_WIDTH{1'b0}};
            last_commit_identity_valid <= 1'b0;
            copy_index                <= {ADDR_WIDTH{1'b0}};
            copy_complete             <= 1'b0;
            snapshot_valid            <= 1'b0;
            snapshot_word_count       <= {COUNT_WIDTH{1'b0}};
            snapshot_incarnation      <= {INCARNATION_WIDTH{1'b0}};
            snapshot_commit_sequence  <= {SEQUENCE_WIDTH{1'b0}};
            snapshot_reset_generation <= {RESET_GEN_WIDTH{1'b0}};
            snapshot_descriptor_crc32c_copy <= 32'd0;
            ps_begin_accepted          <= 1'b0;
            ps_write_accepted          <= 1'b0;
            ps_commit_accepted         <= 1'b0;
            validation_accepted        <= 1'b0;
            pl_done_accepted           <= 1'b0;
            ps_release_accepted        <= 1'b0;
            request_rejected           <= 1'b0;
            error_valid                <= 1'b0;
            error_code                 <= ERR_NONE;
            for (reset_index = 0; reset_index < MAX_WORDS; reset_index = reset_index + 1) begin
                descriptor_memory[reset_index] <= {WORD_WIDTH{1'b0}};
                snapshot_memory[reset_index]   <= {WORD_WIDTH{1'b0}};
            end
        end else begin
            ps_begin_accepted   <= 1'b0;
            ps_write_accepted   <= 1'b0;
            ps_commit_accepted  <= 1'b0;
            validation_accepted <= 1'b0;
            pl_done_accepted    <= 1'b0;
            ps_release_accepted <= 1'b0;
            request_rejected    <= 1'b0;

            // More than one owner requesting a transition in one cycle is
            // never arbitrated. An active transaction is failed closed.
            if (((slot_state == STATE_COMMITTED) ||
                 (slot_state == STATE_PL_OWNED)) &&
                !validation_response_controls_known) begin
                request_rejected <= 1'b1;
                if (!error_valid) begin
                    error_valid <= 1'b1;
                    error_code  <= ERR_VALIDATION_TOKEN;
                end
                snapshot_valid <= 1'b0;
                slot_state     <= STATE_DONE;

            end else if (transition_request_count > 1) begin
                request_rejected <= 1'b1;
                if (!error_valid) begin
                    error_valid <= 1'b1;
                    error_code  <= ERR_MULTIPLE_TRANSITIONS;
                end
                snapshot_valid <= 1'b0;
                if ((slot_state != STATE_FREE) && (slot_state != STATE_DONE))
                    slot_state <= STATE_DONE;

            // Descriptor storage is owned by PS only while PS_WRITING.
            end else if (ps_write_valid && (slot_state != STATE_PS_WRITING)) begin
                request_rejected <= 1'b1;
                if (!error_valid) begin
                    error_valid <= 1'b1;
                    error_code  <= ERR_WRITE_LOCKED;
                end
                snapshot_valid <= 1'b0;
                if ((slot_state != STATE_FREE) && (slot_state != STATE_DONE))
                    slot_state <= STATE_DONE;

            // The publication registers remain live inputs so mutation during
            // copy/ownership is detectable independently of descriptor CRC.
            end else if (((slot_state == STATE_COMMITTED) ||
                          (slot_state == STATE_PL_OWNED)) &&
                         !publication_identity_stable) begin
                request_rejected <= 1'b1;
                if (!error_valid) begin
                    error_valid <= 1'b1;
                    error_code  <= ERR_PUBLICATION_MUTATED;
                end
                snapshot_valid <= 1'b0;
                slot_state     <= STATE_DONE;

            end else begin
                case (slot_state)
                    STATE_FREE: begin
                        snapshot_valid <= 1'b0;
                        copy_complete  <= 1'b0;
                        if (ps_begin) begin
                            if (!reset_generation_armed &&
                                ((!reset_generation_valid) ||
                                 (!reset_generation_fresh) ||
                                 (reset_generation == {RESET_GEN_WIDTH{1'b0}}) ||
                                 (retained_reset_generation_valid &&
                                  (reset_generation == retained_reset_generation)))) begin
                                request_rejected <= 1'b1;
                                if (!error_valid) begin
                                    error_valid <= 1'b1;
                                    error_code  <= ERR_RESET_GENERATION;
                                end
                            end else if (reset_generation_armed &&
                                         ((!reset_generation_valid) ||
                                          (reset_generation != established_reset_generation))) begin
                                request_rejected <= 1'b1;
                                if (!error_valid) begin
                                    error_valid <= 1'b1;
                                    error_code  <= ERR_RESET_GENERATION;
                                end
                            end else if (ps_incarnation == {INCARNATION_WIDTH{1'b0}}) begin
                                request_rejected <= 1'b1;
                                if (!error_valid) begin
                                    error_valid <= 1'b1;
                                    error_code  <= ERR_BEGIN_INCARNATION;
                                end
                            end else if (reset_generation_armed &&
                                         last_commit_identity_valid &&
                                         (ps_incarnation <= last_commit_incarnation)) begin
                                // Incarnation is a strictly increasing request
                                // identity within one reset generation. There
                                // is no wrap: MAX exhausts the generation.
                                request_rejected <= 1'b1;
                                if (!error_valid) begin
                                    error_valid <= 1'b1;
                                    error_code  <= ERR_NONMONOTONIC_IDENTITY;
                                end
                            end else begin
                                slot_state               <= STATE_PS_WRITING;
                                descriptor_written       <= {MAX_WORDS{1'b0}};
                                active_incarnation       <= ps_incarnation;
                                active_reset_generation  <= reset_generation;
                                ps_begin_accepted        <= 1'b1;
                                error_valid              <= 1'b0;
                                error_code               <= ERR_NONE;
                                if (!reset_generation_armed) begin
                                    established_reset_generation       <= reset_generation;
                                    reset_generation_armed             <= 1'b1;
                                    last_commit_identity_valid         <= 1'b0;
                                end
                            end
                        end else if (ps_commit || validation_accept ||
                                    validation_reject || pl_done || ps_release) begin
                            request_rejected <= 1'b1;
                            if (!error_valid) begin
                                error_valid <= 1'b1;
                                error_code  <= ERR_ILLEGAL_TRANSITION;
                            end
                        end
                    end

                    STATE_PS_WRITING: begin
                        if (ps_begin || validation_accept || validation_reject ||
                            pl_done || ps_release) begin
                            request_rejected <= 1'b1;
                            if (!error_valid) begin
                                error_valid <= 1'b1;
                                error_code  <= ERR_ILLEGAL_TRANSITION;
                            end
                            slot_state <= STATE_DONE;
                        end else if (ps_commit) begin
                            if (ps_write_valid || !descriptor_is_exact(ps_expected_words)) begin
                                request_rejected <= 1'b1;
                                if (!error_valid) begin
                                    error_valid <= 1'b1;
                                    error_code  <= ERR_TORN_COMMIT;
                                end
                                slot_state <= STATE_DONE;
                            end else if ((ps_incarnation == {INCARNATION_WIDTH{1'b0}}) ||
                                         (ps_commit_sequence == {SEQUENCE_WIDTH{1'b0}}) ||
                                         (ps_incarnation != active_incarnation) ||
                                         (reset_generation != active_reset_generation) ||
                                         (!reset_generation_valid) ||
                                         (!reset_generation_armed)) begin
                                request_rejected <= 1'b1;
                                if (!error_valid) begin
                                    error_valid <= 1'b1;
                                    error_code  <= ERR_COMMIT_IDENTITY;
                                end
                                slot_state <= STATE_DONE;
                            end else if (last_commit_identity_valid &&
                                         ((ps_incarnation <= last_commit_incarnation) ||
                                          (ps_commit_sequence <= last_commit_sequence))) begin
                                // Sequence is also strictly increasing. This
                                // rejects A->B->A and all wrap/reuse patterns;
                                // a fresh external reset generation is the only
                                // permitted way to restart either counter.
                                request_rejected <= 1'b1;
                                if (!error_valid) begin
                                    error_valid <= 1'b1;
                                    error_code  <= ERR_NONMONOTONIC_IDENTITY;
                                end
                                slot_state <= STATE_DONE;
                            end else begin
                                snapshot_word_count       <= ps_expected_words;
                                snapshot_incarnation      <= ps_incarnation;
                                snapshot_commit_sequence  <= ps_commit_sequence;
                                snapshot_reset_generation <= reset_generation;
                                snapshot_descriptor_crc32c_copy <=
                                    ps_descriptor_crc32c_copy;
                                copy_index                <= {ADDR_WIDTH{1'b0}};
                                copy_complete             <= 1'b0;
                                ps_commit_accepted        <= 1'b1;
                                last_commit_incarnation   <= ps_incarnation;
                                last_commit_sequence      <= ps_commit_sequence;
                                last_commit_identity_valid <= 1'b1;
                                slot_state                <= STATE_COMMITTED;
                            end
                        end else if (ps_write_valid) begin
                            if (ps_write_addr < MAX_WORDS) begin
                                descriptor_memory[ps_write_addr] <= ps_write_data;
                                descriptor_written[ps_write_addr] <= 1'b1;
                                ps_write_accepted <= 1'b1;
                            end else begin
                                request_rejected <= 1'b1;
                                if (!error_valid) begin
                                    error_valid <= 1'b1;
                                    error_code  <= ERR_WRITE_ADDRESS;
                                end
                                slot_state <= STATE_DONE;
                            end
                        end
                    end

                    STATE_COMMITTED: begin
                        if (ps_begin || ps_commit || pl_done || ps_release) begin
                            request_rejected <= 1'b1;
                            if (!error_valid) begin
                                error_valid <= 1'b1;
                                error_code  <= ERR_ILLEGAL_TRANSITION;
                            end
                            slot_state <= STATE_DONE;
                        end else if ((validation_accept === 1'b1) ||
                                     (validation_reject === 1'b1)) begin
                            if (!copy_complete) begin
                                request_rejected <= 1'b1;
                                if (!error_valid) begin
                                    error_valid <= 1'b1;
                                    error_code  <= ERR_EARLY_VALIDATION;
                                end
                                slot_state <= STATE_DONE;
                            end else if (!validation_response_tuple_matches) begin
                                request_rejected <= 1'b1;
                                if (!error_valid) begin
                                    error_valid <= 1'b1;
                                    error_code  <= ERR_VALIDATION_TOKEN;
                                end
                                slot_state <= STATE_DONE;
                            end else if (validation_reject === 1'b1) begin
                                request_rejected <= 1'b1;
                                if (!error_valid) begin
                                    error_valid <= 1'b1;
                                    error_code  <= ERR_VALIDATION_REJECTED;
                                end
                                slot_state <= STATE_DONE;
                            end else begin
                                snapshot_valid     <= 1'b1;
                                validation_accepted <= 1'b1;
                                slot_state          <= STATE_PL_OWNED;
                            end
                        end else if (!copy_complete) begin
                            snapshot_memory[copy_index] <= descriptor_memory[copy_index];
                            if (copy_index == (snapshot_word_count - 1'b1)) begin
                                copy_complete <= 1'b1;
                            end else begin
                                copy_index <= copy_index + 1'b1;
                            end
                        end
                    end

                    STATE_PL_OWNED: begin
                        if (ps_begin || ps_commit || validation_accept ||
                            validation_reject || ps_release) begin
                            request_rejected <= 1'b1;
                            if (!error_valid) begin
                                error_valid <= 1'b1;
                                error_code  <= ERR_ILLEGAL_TRANSITION;
                            end
                            snapshot_valid <= 1'b0;
                            slot_state     <= STATE_DONE;
                        end else if (pl_done) begin
                            snapshot_valid  <= 1'b0;
                            pl_done_accepted <= 1'b1;
                            slot_state       <= STATE_DONE;
                        end
                    end

                    STATE_DONE: begin
                        snapshot_valid <= 1'b0;
                        if (ps_release) begin
                            ps_release_accepted <= 1'b1;
                            descriptor_written <= {MAX_WORDS{1'b0}};
                            copy_complete       <= 1'b0;
                            slot_state          <= STATE_FREE;
                        end else if (ps_begin || ps_commit || validation_accept ||
                                    validation_reject || pl_done) begin
                            request_rejected <= 1'b1;
                            if (!error_valid) begin
                                error_valid <= 1'b1;
                                error_code  <= ERR_ILLEGAL_TRANSITION;
                            end
                        end
                    end

                    default: begin
                        request_rejected <= 1'b1;
                        snapshot_valid   <= 1'b0;
                        if (!error_valid) begin
                            error_valid <= 1'b1;
                            error_code  <= ERR_ILLEGAL_TRANSITION;
                        end
                        slot_state <= STATE_DONE;
                    end
                endcase
            end
        end
    end

    // Retained reset identity is deliberately outside reset_n. It is updated
    // on the same edge that accepts the first begin of a fresh reset epoch,
    // so an async reset immediately after that edge still cannot revive the
    // previous generation. PL configuration reload relies on the external
    // valid+fresh authority because ordinary flops cannot retain across reload.
    always_ff @(posedge clk) begin
        if (accepting_new_generation) begin
            retained_reset_generation       <= reset_generation;
            retained_reset_generation_valid <= 1'b1;
        end
    end

endmodule
