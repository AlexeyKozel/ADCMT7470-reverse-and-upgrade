`timescale 1ns / 1ps

module tb_afe_request_confidence_gate;
    localparam logic [15:0] FAULT_UNKNOWN_INPUT    = 16'h5101;
    localparam logic [15:0] FAULT_PS_STATE_INVALID = 16'h5103;
    localparam logic [15:0] FAULT_RESET_GENERATION = 16'h5104;
    localparam logic [15:0] FAULT_REQUEST_REPLAY   = 16'h5105;
    localparam logic [15:0] FAULT_VERDICT_TUPLE    = 16'h510B;
    localparam logic [15:0] FAULT_PS_RESET          = 16'h510D;
    localparam logic [15:0] FAULT_REARM_REJECT      = 16'h510E;
    localparam logic [15:0] FAULT_RESET_EPOCH       = 16'h510F;
    localparam logic [15:0] FAULT_SESSION_IDENTITY  = 16'h5110;
    localparam logic [15:0] FAULT_VALIDATION_DIGEST = 16'h5111;

    logic clk = 1'b0;
    logic pl_async_reset = 1'b1;
    logic ps_reset_notice = 1'b0;
    logic state_rearm_valid = 1'b0;
    logic [31:0] state_rearm_reset_generation = 0;
    logic [31:0] state_rearm_reset_surviving_epoch = 0;
    logic [127:0] state_rearm_session_nonce = 0;
    logic [31:0] state_rearm_logical_config_generation = 0;

    logic current_reset_generation_valid = 1'b1;
    logic [31:0] current_reset_generation = 32'd1;
    logic reset_surviving_epoch_valid = 1'b1;
    logic [31:0] reset_surviving_epoch = 32'd100;
    logic logical_config_generation_valid = 1'b1;
    logic [31:0] logical_config_generation = 32'd10;
    logic [1:0] transport_shadow_state = 2'b01;
    logic physical_state_confidence_valid = 1'b1;
    logic [15:0] physical_state_confidence = 16'h000F;
    logic physical_boundary_flags_valid = 1'b1;
    logic [15:0] physical_boundary_flags = 16'h0003;

    logic request_valid = 1'b0;
    wire request_ready;
    wire request_accept_pulse;
    logic [63:0] request_id = 64'd10;
    logic [31:0] request_profile_id = 32'h0000A100;
    logic [31:0] request_profile_revision = 32'd1;
    logic [255:0] request_program_digest = 256'hA001;
    logic [255:0] request_manifest_digest = 256'hB001;
    logic [255:0] request_validation_digest = 256'hC001;
    logic [127:0] request_session_nonce = 128'hD001;
    logic [31:0] request_reset_generation = 32'd1;
    logic [31:0] request_reset_surviving_epoch = 32'd100;
    logic [31:0] request_logical_config_generation = 32'd10;
    logic [15:0] request_required_physical_confidence = 16'h0003;
    logic [15:0] request_required_boundary_flags = 16'h0001;

    logic verdict_valid = 1'b0;
    logic verdict_accept = 1'b0;
    logic [63:0] verdict_request_id = 0;
    logic [31:0] verdict_profile_id = 0;
    logic [31:0] verdict_profile_revision = 0;
    logic [255:0] verdict_program_digest = 0;
    logic [255:0] verdict_manifest_digest = 0;
    logic [255:0] verdict_validation_digest = 0;
    logic [127:0] verdict_session_nonce = 0;
    logic [31:0] verdict_reset_generation = 0;
    logic [31:0] verdict_reset_surviving_epoch = 0;
    logic [31:0] verdict_logical_config_generation = 0;
    logic [1:0] verdict_transport_shadow_state = 0;
    logic [15:0] verdict_physical_state_confidence = 0;
    logic [15:0] verdict_physical_boundary_flags = 0;

    logic snapshot_release = 1'b0;
    wire snapshot_valid;
    wire [63:0] snapshot_request_id;
    wire [31:0] snapshot_profile_id;
    wire [31:0] snapshot_profile_revision;
    wire [255:0] snapshot_program_digest;
    wire [255:0] snapshot_manifest_digest;
    wire [255:0] snapshot_validation_digest;
    wire [127:0] snapshot_session_nonce;
    wire [31:0] snapshot_reset_generation;
    wire [31:0] snapshot_reset_surviving_epoch;
    wire [31:0] snapshot_logical_config_generation;
    wire [1:0] snapshot_transport_shadow_state;
    wire [15:0] snapshot_physical_state_confidence;
    wire [15:0] snapshot_physical_boundary_flags;
    wire ps_state_invalidated;
    wire [31:0] ledger_reset_generation;
    wire [31:0] ledger_reset_surviving_epoch;
    wire [127:0] ledger_session_nonce;
    wire [63:0] last_accepted_request_id;
    wire ledger_valid;
    wire session_context_valid;
    wire [31:0] session_context_reset_generation;
    wire [31:0] session_context_reset_surviving_epoch;
    wire [127:0] session_context_nonce;

    logic new_session_fault_clear = 1'b0;
    wire fault_latched;
    wire [15:0] first_fault_code;
    wire first_fault_tuple_known;
    wire [63:0] first_fault_request_id;
    wire [31:0] first_fault_profile_id;
    wire [31:0] first_fault_profile_revision;
    wire [255:0] first_fault_program_digest;
    wire [255:0] first_fault_manifest_digest;
    wire [255:0] first_fault_validation_digest;
    wire [127:0] first_fault_session_nonce;
    wire [31:0] first_fault_reset_generation;
    wire [31:0] first_fault_reset_surviving_epoch;
    wire [31:0] first_fault_logical_config_generation;

    integer errors = 0;

    always #5 clk = ~clk;

    afe_request_confidence_gate dut (
        .clk(clk),
        .pl_async_reset(pl_async_reset),
        .ps_reset_notice(ps_reset_notice),
        .state_rearm_valid(state_rearm_valid),
        .state_rearm_reset_generation(state_rearm_reset_generation),
        .state_rearm_reset_surviving_epoch(
            state_rearm_reset_surviving_epoch),
        .state_rearm_session_nonce(state_rearm_session_nonce),
        .state_rearm_logical_config_generation(
            state_rearm_logical_config_generation),
        .current_reset_generation_valid(current_reset_generation_valid),
        .current_reset_generation(current_reset_generation),
        .reset_surviving_epoch_valid(reset_surviving_epoch_valid),
        .reset_surviving_epoch(reset_surviving_epoch),
        .logical_config_generation_valid(logical_config_generation_valid),
        .logical_config_generation(logical_config_generation),
        .transport_shadow_state(transport_shadow_state),
        .physical_state_confidence_valid(physical_state_confidence_valid),
        .physical_state_confidence(physical_state_confidence),
        .physical_boundary_flags_valid(physical_boundary_flags_valid),
        .physical_boundary_flags(physical_boundary_flags),
        .request_valid(request_valid),
        .request_ready(request_ready),
        .request_accept_pulse(request_accept_pulse),
        .request_id(request_id),
        .request_profile_id(request_profile_id),
        .request_profile_revision(request_profile_revision),
        .request_program_digest(request_program_digest),
        .request_manifest_digest(request_manifest_digest),
        .request_validation_digest(request_validation_digest),
        .request_session_nonce(request_session_nonce),
        .request_reset_generation(request_reset_generation),
        .request_reset_surviving_epoch(request_reset_surviving_epoch),
        .request_logical_config_generation(
            request_logical_config_generation),
        .request_required_physical_confidence(
            request_required_physical_confidence),
        .request_required_boundary_flags(request_required_boundary_flags),
        .verdict_valid(verdict_valid),
        .verdict_accept(verdict_accept),
        .verdict_request_id(verdict_request_id),
        .verdict_profile_id(verdict_profile_id),
        .verdict_profile_revision(verdict_profile_revision),
        .verdict_program_digest(verdict_program_digest),
        .verdict_manifest_digest(verdict_manifest_digest),
        .verdict_validation_digest(verdict_validation_digest),
        .verdict_session_nonce(verdict_session_nonce),
        .verdict_reset_generation(verdict_reset_generation),
        .verdict_reset_surviving_epoch(verdict_reset_surviving_epoch),
        .verdict_logical_config_generation(
            verdict_logical_config_generation),
        .verdict_transport_shadow_state(verdict_transport_shadow_state),
        .verdict_physical_state_confidence(
            verdict_physical_state_confidence),
        .verdict_physical_boundary_flags(verdict_physical_boundary_flags),
        .snapshot_release(snapshot_release),
        .snapshot_valid(snapshot_valid),
        .snapshot_request_id(snapshot_request_id),
        .snapshot_profile_id(snapshot_profile_id),
        .snapshot_profile_revision(snapshot_profile_revision),
        .snapshot_program_digest(snapshot_program_digest),
        .snapshot_manifest_digest(snapshot_manifest_digest),
        .snapshot_validation_digest(snapshot_validation_digest),
        .snapshot_session_nonce(snapshot_session_nonce),
        .snapshot_reset_generation(snapshot_reset_generation),
        .snapshot_reset_surviving_epoch(snapshot_reset_surviving_epoch),
        .snapshot_logical_config_generation(
            snapshot_logical_config_generation),
        .snapshot_transport_shadow_state(snapshot_transport_shadow_state),
        .snapshot_physical_state_confidence(
            snapshot_physical_state_confidence),
        .snapshot_physical_boundary_flags(snapshot_physical_boundary_flags),
        .ps_state_invalidated(ps_state_invalidated),
        .ledger_reset_generation(ledger_reset_generation),
        .ledger_reset_surviving_epoch(ledger_reset_surviving_epoch),
        .ledger_session_nonce(ledger_session_nonce),
        .last_accepted_request_id(last_accepted_request_id),
        .ledger_valid(ledger_valid),
        .session_context_valid(session_context_valid),
        .session_context_reset_generation(
            session_context_reset_generation),
        .session_context_reset_surviving_epoch(
            session_context_reset_surviving_epoch),
        .session_context_nonce(session_context_nonce),
        .new_session_fault_clear(new_session_fault_clear),
        .fault_latched(fault_latched),
        .first_fault_code(first_fault_code),
        .first_fault_tuple_known(first_fault_tuple_known),
        .first_fault_request_id(first_fault_request_id),
        .first_fault_profile_id(first_fault_profile_id),
        .first_fault_profile_revision(first_fault_profile_revision),
        .first_fault_program_digest(first_fault_program_digest),
        .first_fault_manifest_digest(first_fault_manifest_digest),
        .first_fault_validation_digest(first_fault_validation_digest),
        .first_fault_session_nonce(first_fault_session_nonce),
        .first_fault_reset_generation(first_fault_reset_generation),
        .first_fault_reset_surviving_epoch(
            first_fault_reset_surviving_epoch),
        .first_fault_logical_config_generation(
            first_fault_logical_config_generation)
    );

    task automatic check(input logic condition, input string message);
        begin
            if (condition !== 1'b1) begin
                $display("ERROR %s t=%0t", message, $time);
                errors = errors + 1;
            end
        end
    endtask

    task automatic echo_current_request(input logic accept);
        begin
            verdict_request_id = request_id;
            verdict_profile_id = request_profile_id;
            verdict_profile_revision = request_profile_revision;
            verdict_program_digest = request_program_digest;
            verdict_manifest_digest = request_manifest_digest;
            verdict_validation_digest = request_validation_digest;
            verdict_session_nonce = request_session_nonce;
            verdict_reset_generation = request_reset_generation;
            verdict_reset_surviving_epoch =
                request_reset_surviving_epoch;
            verdict_logical_config_generation =
                request_logical_config_generation;
            verdict_transport_shadow_state = transport_shadow_state;
            verdict_physical_state_confidence = physical_state_confidence;
            verdict_physical_boundary_flags = physical_boundary_flags;
            verdict_accept = accept;
            verdict_valid = 1'b1;
        end
    endtask

    task automatic rearm_current_state;
        begin
            @(negedge clk);
            request_valid = 1'b0;
            verdict_valid = 1'b0;
            state_rearm_reset_generation = current_reset_generation;
            state_rearm_reset_surviving_epoch = reset_surviving_epoch;
            state_rearm_session_nonce = request_session_nonce;
            state_rearm_logical_config_generation =
                logical_config_generation;
            state_rearm_valid = 1'b1;
            @(posedge clk); #1;
            check(!ps_state_invalidated, "state rearm was not accepted");
            @(negedge clk); state_rearm_valid = 1'b0;
            @(posedge clk); #1;
        end
    endtask

    task automatic release_snapshot;
        begin
            @(negedge clk); snapshot_release = 1'b1;
            @(posedge clk); #1;
            check(!snapshot_valid, "snapshot release failed");
            @(negedge clk); snapshot_release = 1'b0;
            @(posedge clk); #1;
        end
    endtask

    task automatic clear_fault;
        begin
            request_valid = 1'b0;
            verdict_valid = 1'b0;
            new_session_fault_clear = 1'b0;
            @(posedge clk); #1;
            @(negedge clk); new_session_fault_clear = 1'b1;
            @(posedge clk); #1;
            check(!fault_latched, "qualified fault clear failed");
            @(negedge clk); new_session_fault_clear = 1'b0;
            @(posedge clk); #1;
        end
    endtask

    task automatic accept_request(input logic [63:0] next_id);
        logic [31:0] expected_profile;
        logic [255:0] expected_program;
        logic [255:0] expected_manifest;
        logic [255:0] expected_validation;
        logic [127:0] expected_session_nonce;
        begin
            @(negedge clk);
            request_valid = 1'b0;
            request_id = next_id;
            request_reset_generation = current_reset_generation;
            request_reset_surviving_epoch = reset_surviving_epoch;
            request_logical_config_generation =
                logical_config_generation;
            echo_current_request(1'b1);
            #1;
            check(request_ready, "valid immutable request was not ready");
            expected_profile = request_profile_id;
            expected_program = request_program_digest;
            expected_manifest = request_manifest_digest;
            expected_validation = request_validation_digest;
            expected_session_nonce = request_session_nonce;
            @(negedge clk); request_valid = 1'b1;
            @(posedge clk); #1;
            check(request_accept_pulse && snapshot_valid,
                  "valid immutable request was not accepted");
            check(snapshot_request_id == next_id &&
                  snapshot_profile_id == expected_profile &&
                   snapshot_program_digest == expected_program &&
                   snapshot_manifest_digest == expected_manifest &&
                   snapshot_validation_digest == expected_validation &&
                   snapshot_session_nonce == expected_session_nonce &&
                   snapshot_reset_surviving_epoch ==
                       reset_surviving_epoch,
                  "snapshot did not bind the immutable tuple");
            @(negedge clk);
            request_valid = 1'b0;
            verdict_valid = 1'b0;
            // Mutating producer buses after accept must not mutate snapshot.
            request_profile_id = request_profile_id ^ 32'h1;
            request_program_digest = request_program_digest ^ 256'h1;
            request_manifest_digest = request_manifest_digest ^ 256'h1;
            request_validation_digest =
                request_validation_digest ^ 256'h1;
            request_session_nonce = request_session_nonce ^ 128'h1;
            @(posedge clk); #1;
            check(snapshot_profile_id == expected_profile &&
                   snapshot_program_digest == expected_program &&
                   snapshot_manifest_digest == expected_manifest &&
                   snapshot_validation_digest == expected_validation &&
                   snapshot_session_nonce == expected_session_nonce,
                  "accepted snapshot followed mutable producer buses");
            // Restore producer tuple for the next request.
            request_profile_id = expected_profile;
            request_program_digest = expected_program;
            request_manifest_digest = expected_manifest;
            request_validation_digest = expected_validation;
            request_session_nonce = expected_session_nonce;
        end
    endtask

    task automatic reject_current_request(
        input logic [15:0] expected_fault,
        input string message
    );
        begin
            @(negedge clk); request_valid = 1'b1;
            @(posedge clk); #1;
            check(!request_accept_pulse && !snapshot_valid,
                  {message, ": request was accepted"});
            check(fault_latched && first_fault_code == expected_fault,
                  {message, ": wrong first fault"});
            @(negedge clk); request_valid = 1'b0;
            verdict_valid = 1'b0;
            @(posedge clk); #1;
        end
    endtask

    initial begin
        repeat (3) @(posedge clk);
        #1;
        check(ps_state_invalidated && !snapshot_valid && !ledger_valid,
              "PL reset state was not fail-closed");
        pl_async_reset = 1'b0;
        repeat (2) @(posedge clk); #1;
        rearm_current_state();

        // Session context is established by rearm, before any request ledger
        // entry exists, and must survive a PS-only reset unchanged.
        check(session_context_valid && !ledger_valid &&
              session_context_reset_generation == 32'd1 &&
              session_context_reset_surviving_epoch == 32'd100 &&
              session_context_nonce == 128'hD001,
              "initial rearm did not latch independent session context");
        @(negedge clk); ps_reset_notice = 1'b1;
        @(posedge clk); #1;
        check(ps_state_invalidated && session_context_valid && !ledger_valid &&
              session_context_reset_surviving_epoch == 32'd100 &&
              session_context_nonce == 128'hD001,
              "PS reset destroyed pre-request session context");
        @(negedge clk); ps_reset_notice = 1'b0;
        clear_fault();

        // An authority-side attempt to replace epoch/nonce before the first
        // accepted request is rejected within the same PL reset generation.
        logical_config_generation = 32'd11;
        reset_surviving_epoch = 32'd101;
        @(negedge clk);
        state_rearm_reset_generation = current_reset_generation;
        state_rearm_reset_surviving_epoch = reset_surviving_epoch;
        state_rearm_session_nonce = 128'hD00B;
        state_rearm_logical_config_generation =
            logical_config_generation;
        state_rearm_valid = 1'b1;
        @(posedge clk); #1;
        check(ps_state_invalidated && fault_latched &&
              first_fault_code == FAULT_REARM_REJECT &&
              session_context_reset_surviving_epoch == 32'd100 &&
              session_context_nonce == 128'hD001,
              "pre-request rearm replaced immutable session context");
        @(negedge clk); state_rearm_valid = 1'b0;
        reset_surviving_epoch = 32'd100;
        clear_fault();

        // Rearm is a one-cycle pulse contract.  A matching A rearm is accepted
        // on its first cycle; holding valid high is a protocol fault on the
        // next cycle and cannot mutate the context.
        @(negedge clk);
        state_rearm_reset_generation = current_reset_generation;
        state_rearm_reset_surviving_epoch = reset_surviving_epoch;
        state_rearm_session_nonce = 128'hD001;
        state_rearm_logical_config_generation =
            logical_config_generation;
        state_rearm_valid = 1'b1;
        @(posedge clk); #1;
        check(!ps_state_invalidated && session_context_valid &&
              session_context_nonce == 128'hD001 && !fault_latched,
              "matching session-A rearm was not accepted");
        @(posedge clk); #1;
        check(fault_latched && first_fault_code == FAULT_REARM_REJECT &&
              session_context_nonce == 128'hD001,
              "held-high rearm was not rejected after one cycle");
        @(negedge clk); state_rearm_valid = 1'b0;
        clear_fault();

        // Accepted A and B establish the monotonic request ledger.
        accept_request(64'd10);
        release_snapshot();
        accept_request(64'd11);
        release_snapshot();
        check(ledger_valid && ledger_reset_generation == 32'd1 &&
              ledger_reset_surviving_epoch == 32'd100 &&
              ledger_session_nonce == 128'hD001 &&
              last_accepted_request_id == 64'd11,
              "accepted request ledger mismatch");

        // A->B->A replay with an otherwise matching verdict is rejected.
        request_id = 64'd10;
        echo_current_request(1'b1);
        reject_current_request(FAULT_REQUEST_REPLAY, "A-B-A replay");
        check(first_fault_tuple_known && first_fault_request_id == 64'd10 &&
              first_fault_profile_id == request_profile_id &&
              first_fault_manifest_digest == request_manifest_digest,
              "first-fault tuple did not preserve replay request");
        // A later mismatch cannot overwrite the first fault.
        request_id = 64'd12;
        echo_current_request(1'b1);
        verdict_manifest_digest = verdict_manifest_digest ^ 256'h1;
        @(negedge clk); request_valid = 1'b1;
        @(posedge clk); #1;
        check(first_fault_code == FAULT_REQUEST_REPLAY &&
              first_fault_request_id == 64'd10,
              "later reject overwrote immutable first fault");
        @(negedge clk); request_valid = 1'b0;
        clear_fault();

        // Delayed verdict for B cannot authorize current request C.
        request_id = 64'd12;
        request_reset_generation = current_reset_generation;
        request_logical_config_generation = logical_config_generation;
        echo_current_request(1'b1);
        verdict_request_id = 64'd11;
        reject_current_request(FAULT_VERDICT_TUPLE, "delayed verdict");
        clear_fault();

        // Manifest digest is part of the immutable validator binding.
        request_id = 64'd12;
        echo_current_request(1'b1);
        verdict_manifest_digest = verdict_manifest_digest ^ 256'h80;
        reject_current_request(FAULT_VERDICT_TUPLE, "manifest mismatch");
        check(first_fault_manifest_digest == request_manifest_digest,
              "manifest fault tuple captured verdict instead of request");
        clear_fault();

        // The opaque authority digest is mandatory and tuple-bound.  It is
        // the external validator's commitment to descriptor/freshness/
        // physical-evidence identity, not a confidence claim made by PL.
        request_id = 64'd12;
        echo_current_request(1'b1);
        verdict_validation_digest = verdict_validation_digest ^ 256'h1;
        reject_current_request(FAULT_VERDICT_TUPLE,
                               "validation digest mismatch");
        check(first_fault_validation_digest == request_validation_digest,
              "validation fault tuple lost authority digest");
        clear_fault();
        request_validation_digest = {256{1'b0}};
        echo_current_request(1'b1);
        reject_current_request(FAULT_VALIDATION_DIGEST,
                               "zero validation digest");
        request_validation_digest = 256'hC001;
        clear_fault();

        // Partial logical configuration uncertainty is an UNKNOWN fault.
        request_id = 64'd12;
        echo_current_request(1'b1);
        logical_config_generation_valid = 1'bx;
        reject_current_request(FAULT_UNKNOWN_INPUT,
                               "partial config uncertainty");
        logical_config_generation_valid = 1'b1;
        clear_fault();

        // PS-only reset invalidates confidence but preserves the PL ledger.
        @(negedge clk); ps_reset_notice = 1'b1;
        @(posedge clk); #1;
        check(ps_state_invalidated && ledger_valid &&
              last_accepted_request_id == 64'd11 &&
              fault_latched && first_fault_code == FAULT_PS_RESET,
              "PS-only reset did not preserve ledger/invalidate state");
        @(negedge clk); ps_reset_notice = 1'b0;
        clear_fault();

        request_id = 64'd12;
        echo_current_request(1'b1);
        reject_current_request(FAULT_PS_STATE_INVALID,
                               "request while PS state invalid");
        clear_fault();

        // Re-arm with the pre-reset logical generation is rejected.
        @(negedge clk);
        state_rearm_reset_generation = current_reset_generation;
        state_rearm_logical_config_generation = logical_config_generation;
        state_rearm_valid = 1'b1;
        @(posedge clk); #1;
        check(ps_state_invalidated && fault_latched &&
              first_fault_code == FAULT_REARM_REJECT,
              "stale logical generation rearmed PS state");
        @(negedge clk); state_rearm_valid = 1'b0;
        clear_fault();

        // Adversarial same-edge collision: reset must defeat even an otherwise
        // valid rearm, and reset must win the deterministic first-fault mux
        // over rejected request plus X/Z control causes.
        logical_config_generation = 32'd12;
        request_id = 64'd12;
        request_reset_generation = current_reset_generation;
        request_reset_surviving_epoch = reset_surviving_epoch;
        request_logical_config_generation = logical_config_generation;
        echo_current_request(1'b1);
        verdict_manifest_digest = verdict_manifest_digest ^ 256'h1;
        @(negedge clk);
        state_rearm_reset_generation = current_reset_generation;
        state_rearm_reset_surviving_epoch = reset_surviving_epoch;
        state_rearm_session_nonce = request_session_nonce;
        state_rearm_logical_config_generation = logical_config_generation;
        state_rearm_valid = 1'b1;
        request_valid = 1'b1;
        snapshot_release = 1'bx;
        new_session_fault_clear = 1'bz;
        ps_reset_notice = 1'b1;
        @(posedge clk); #1;
        check(ps_state_invalidated && !request_accept_pulse &&
              !snapshot_valid && ledger_valid &&
              last_accepted_request_id == 64'd11,
              "same-edge PS reset was overridden by rearm/request");
        check(fault_latched && first_fault_code == FAULT_PS_RESET &&
              !first_fault_tuple_known,
              "same-edge fault priority did not select PS reset");
        @(negedge clk);
        ps_reset_notice = 1'b0;
        state_rearm_valid = 1'b0;
        request_valid = 1'b0;
        verdict_valid = 1'b0;
        snapshot_release = 1'b0;
        new_session_fault_clear = 1'b0;
        @(posedge clk); #1;
        // A subsequent reject must not mutate the first selected cause.
        @(negedge clk);
        request_valid = 1'b1;
        @(posedge clk); #1;
        check(first_fault_code == FAULT_PS_RESET &&
              !first_fault_tuple_known,
              "later reject overwrote reset-priority first fault");
        @(negedge clk); request_valid = 1'b0;
        clear_fault();

        // Reset captured generation 12, therefore rearm must advance again.
        logical_config_generation = 32'd13;
        rearm_current_state();
        // PS reset did not clear replay identity.
        request_id = 64'd11;
        request_logical_config_generation = logical_config_generation;
        echo_current_request(1'b1);
        reject_current_request(FAULT_REQUEST_REPLAY,
                               "PS reset replay ledger loss");
        clear_fault();

        accept_request(64'd12);
        release_snapshot();

        // Stale physical assertion: current evidence changed, but validator
        // echoed the previous confidence mask.
        logical_config_generation = 32'd14;
        physical_state_confidence = 16'h0007;
        request_id = 64'd13;
        request_reset_generation = current_reset_generation;
        request_logical_config_generation = logical_config_generation;
        echo_current_request(1'b1);
        verdict_physical_state_confidence = 16'h000F;
        reject_current_request(FAULT_VERDICT_TUPLE,
                               "stale physical-state assertion");
        clear_fault();

        // External reset generation cannot jump without a real PL reset.
        current_reset_generation = 32'd2;
        request_id = 64'd13;
        request_reset_generation = 32'd2;
        echo_current_request(1'b1);
        reject_current_request(FAULT_RESET_GENERATION,
                               "unobserved PL reset generation change");
        clear_fault();

        // Real PL reset starts a new request-id domain but again requires
        // explicit physical/logical state reconstruction.
        @(negedge clk); pl_async_reset = 1'b1;
        #1;
        check(ps_state_invalidated && !ledger_valid && !snapshot_valid,
              "PL reset did not clear volatile acceptance state");
        #2 pl_async_reset = 1'b0;
        // The reset-surviving authority supplies a new epoch/session.  This
        // gate consumes that identity; it does not generate it.
        reset_surviving_epoch = 32'd101;
        request_reset_surviving_epoch = 32'd101;
        request_session_nonce = 128'hD002;
        repeat (3) @(posedge clk); #1;
        rearm_current_state();

        // Old reset-surviving authority tuple/verdict cannot be replayed after
        // PL reset, even though the local request-id ledger was cleared.
        request_id = 64'd12;
        request_reset_generation = current_reset_generation;
        request_reset_surviving_epoch = 32'd100;
        request_session_nonce = 128'hD001;
        request_logical_config_generation = logical_config_generation;
        echo_current_request(1'b1);
        reject_current_request(FAULT_RESET_EPOCH,
                               "old epoch replay after PL reset");
        clear_fault();

        request_reset_surviving_epoch = reset_surviving_epoch;
        request_session_nonce = 128'hD001;
        echo_current_request(1'b1);
        reject_current_request(FAULT_SESSION_IDENTITY,
                               "old session replay after PL reset");
        clear_fault();

        request_session_nonce = 128'hD002;
        request_profile_id = 32'h0000A100;
        request_program_digest = 256'hA001;
        request_manifest_digest = 256'hB001;
        accept_request(64'd1);
        check(ledger_reset_generation == 32'd2 &&
              last_accepted_request_id == 64'd1,
              "new PL generation did not restart request ledger");
        release_snapshot();

        // Unknown validator/request handshakes never reach READY/accept.
        request_id = 64'd2;
        request_reset_generation = current_reset_generation;
        request_logical_config_generation = logical_config_generation;
        echo_current_request(1'b1);
        verdict_valid = 1'bz;
        reject_current_request(FAULT_UNKNOWN_INPUT, "Z verdict valid");
        clear_fault();
        echo_current_request(1'b1);
        request_valid = 1'bx;
        @(posedge clk); #1;
        check(!request_accept_pulse && fault_latched &&
              first_fault_code == FAULT_UNKNOWN_INPUT,
              "X request valid did not fail closed");
        request_valid = 1'b0;
        clear_fault();

        // Unknown snapshot release retains the immutable snapshot and records
        // that exact snapshot as the first-fault tuple.
        echo_current_request(1'b1);
        accept_request(64'd2);
        @(negedge clk); snapshot_release = 1'bz;
        @(posedge clk); #1;
        check(snapshot_valid && fault_latched &&
              first_fault_code == FAULT_UNKNOWN_INPUT &&
              first_fault_tuple_known && first_fault_request_id == 64'd2,
              "Z snapshot release did not fail closed with snapshot tuple");
        @(negedge clk); snapshot_release = 1'b0;
        release_snapshot();
        clear_fault();

        // Unknown reconstruction tuple cannot clear PS-reset invalidation.
        @(negedge clk); ps_reset_notice = 1'b1;
        @(posedge clk); #1;
        @(negedge clk); ps_reset_notice = 1'b0;
        clear_fault();
        @(negedge clk);
        state_rearm_reset_generation = current_reset_generation;
        state_rearm_logical_config_generation = 32'hxxxx_xxxx;
        state_rearm_valid = 1'b1;
        @(posedge clk); #1;
        check(ps_state_invalidated && fault_latched &&
              first_fault_code == FAULT_UNKNOWN_INPUT,
              "X state-rearm tuple did not fail closed");
        @(negedge clk);
        state_rearm_valid = 1'b0;
        state_rearm_logical_config_generation = logical_config_generation;
        clear_fault();

        // Unknown PS-reset indication is itself a reset boundary and cannot
        // be treated as deasserted by simulation optimism.
        @(negedge clk); ps_reset_notice = 1'bx;
        @(posedge clk); #1;
        check(ps_state_invalidated && !snapshot_valid && fault_latched &&
              first_fault_code == FAULT_UNKNOWN_INPUT,
              "X PS-reset notice did not fail closed");
        @(negedge clk); ps_reset_notice = 1'b0;

        if (errors == 0)
            $display("AFE_REQUEST_CONFIDENCE_SIM_PASS");
        else
            $display("AFE_REQUEST_CONFIDENCE_SIM_FAIL errors=%0d", errors);
        $finish;
    end
endmodule

// Separate negative-elaboration top.  The normal simulation top never
// elaborates this instance; the runner selects it explicitly and requires
// xelab to reject the forbidden digest width.
module tb_afe_request_confidence_gate_bad_digest_width;
    afe_request_confidence_gate #(
        .DIGEST_WIDTH(128)
    ) bad_digest_width_dut ();
endmodule

module tb_afe_request_confidence_gate_bad_nonce_width;
    afe_request_confidence_gate #(
        .SESSION_NONCE_WIDTH(1)
    ) bad_nonce_width_dut ();
endmodule

module tb_afe_request_confidence_gate_bad_abi_width;
    afe_request_confidence_gate #(
        .REQUEST_ID_WIDTH(63)
    ) bad_abi_width_dut ();
endmodule
