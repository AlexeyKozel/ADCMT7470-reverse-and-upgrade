`timescale 1ns / 1ps

// Volatile first-fault record for AFE_PL_ABI_V2.
//
// DESIGN PROPOSAL / OFFLINE ONLY.
// Source index 0 has the highest deterministic priority.  A valid source with
// an all-zero code is ignored.  A captured record is immutable until an
// explicit new-session clear is newly presented while the controlled
// interface is inactive and no fault is concurrently asserted.  A clear held
// across reset or carried from the active state is deliberately rejected: the
// request must first be observed LOW in the inactive state after reset.
//
// The record is intentionally lost on async_reset.  lost_on_reset_sticky is
// asynchronously asserted by EVERY reset, including a clean boot, and remains
// set until an explicit inactive new-session clear.  It means that a volatile
// record MAY have been lost; it does not prove that a fault existed before the
// reset.  reset_seen_generation is the externally owned reset generation
// observed after reset.  The external generation MUST survive this reset domain
// and MUST advance across PL reload/boot.  Neither output is a claim of BRAM
// persistence across reset or reconfiguration.
module afe_first_fault_latch #(
    parameter integer NUM_SOURCES     = 4,
    parameter integer CODE_WIDTH      = 16,
    parameter integer TIMESTAMP_WIDTH = 64,
    parameter integer RESET_GEN_WIDTH = 32
) (
    input  logic                                      clk,
    input  logic                                      async_reset,
    input  logic                                      inactive,
    input  logic                                      new_session_clear,
    input  logic [NUM_SOURCES-1:0]                    fault_valid,
    input  logic [(NUM_SOURCES*CODE_WIDTH)-1:0]       fault_code_flat,
    input  logic [TIMESTAMP_WIDTH-1:0]                timestamp_now,
    input  logic [RESET_GEN_WIDTH-1:0]                reset_generation,

    output logic                                      fault_latched,
    output logic [CODE_WIDTH-1:0]                     first_fault_code,
    output logic [TIMESTAMP_WIDTH-1:0]                first_fault_timestamp,
    output logic [RESET_GEN_WIDTH-1:0]                first_fault_reset_generation,
    output logic [RESET_GEN_WIDTH-1:0]                reset_seen_generation,
    output logic                                      lost_on_reset_sticky
);
    logic                  selected_valid;
    logic [CODE_WIDTH-1:0] selected_code;
    logic                  fault_input_uncertain;
    logic                  clear_request_known;
    logic                  clear_low_observed;
    logic                  reset_kill;
    integer                source_index;

    // Four-state simulation must fail closed.  X/Z on async_reset is treated
    // as asserted, so volatile state cannot appear trustworthy under an
    // indeterminate reset boundary.  The exact-known case remains ordinary
    // synthesizable combinational logic.
    always_comb begin
        reset_kill = 1'b1;
        case (async_reset)
            1'b0:    reset_kill = 1'b0;
            default: reset_kill = 1'b1;
        endcase
    end

    // Low source index wins.  selected_valid also prevents a later source
    // from replacing the already selected code in this combinational pass.
    always_comb begin
        selected_valid        = 1'b0;
        selected_code         = {CODE_WIDTH{1'b0}};
        fault_input_uncertain = 1'b0;
        for (source_index = 0; source_index < NUM_SOURCES;
             source_index = source_index + 1) begin
            case (fault_valid[source_index])
                1'b0: begin end
                1'b1: begin
                    // Reduction XOR is known only when every code bit is
                    // known.  An uncertain code never becomes a fabricated
                    // first-fault code, but it blocks clear below.
                    case (^fault_code_flat[
                              source_index*CODE_WIDTH +: CODE_WIDTH])
                        1'b0, 1'b1: begin
                            if (!selected_valid && !fault_input_uncertain &&
                                (fault_code_flat[
                                     source_index*CODE_WIDTH +: CODE_WIDTH] !=
                                 {CODE_WIDTH{1'b0}})) begin
                                selected_valid = 1'b1;
                                selected_code = fault_code_flat[
                                    source_index*CODE_WIDTH +: CODE_WIDTH];
                            end
                        end
                        default: fault_input_uncertain = 1'b1;
                    endcase
                end
                default: fault_input_uncertain = 1'b1;
            endcase
        end

        clear_request_known = 1'b0;
        case ({inactive, new_session_clear})
            2'b11:   clear_request_known = 1'b1;
            default: clear_request_known = 1'b0;
        endcase
    end

    always_ff @(posedge clk or posedge reset_kill) begin
        if (reset_kill) begin
            fault_latched               <= 1'b0;
            first_fault_code            <= {CODE_WIDTH{1'b0}};
            first_fault_timestamp       <= {TIMESTAMP_WIDTH{1'b0}};
            first_fault_reset_generation <= {RESET_GEN_WIDTH{1'b0}};
            reset_seen_generation       <= {RESET_GEN_WIDTH{1'b0}};
            lost_on_reset_sticky         <= 1'b1;
            clear_low_observed           <= 1'b0;
        end else begin
            // Tracks the currently externally assigned reset epoch.  A change
            // after the output was asynchronously zeroed is the explicit
            // LOST_ON_RESET boundary visible to the host.
            reset_seen_generation <= reset_generation;

            // Consume a clear as a one-shot handshake.  Leaving inactive state
            // invalidates any previously observed LOW, which prevents a clear
            // asserted during an active session from taking effect later when
            // the interface happens to become inactive.
            // Only exact known inactive=1 and clear=0 qualifies a future
            // clear.  Active, X or Z on either handshake input invalidates the
            // qualification.  A clear collision is consumed by the default.
            case ({inactive, new_session_clear})
                2'b10:   clear_low_observed <= 1'b1;
                default: clear_low_observed <= 1'b0;
            endcase

            // A concurrently presented nonzero fault always wins over clear.
            // If a first fault is already retained, later sources remain
            // unable to overwrite it.
            if (!fault_latched && selected_valid) begin
                fault_latched                <= 1'b1;
                first_fault_code             <= selected_code;
                first_fault_timestamp        <= timestamp_now;
                first_fault_reset_generation <= reset_generation;
            end else if (clear_request_known && clear_low_observed &&
                         !selected_valid && !fault_input_uncertain) begin
                fault_latched                <= 1'b0;
                first_fault_code             <= {CODE_WIDTH{1'b0}};
                first_fault_timestamp        <= {TIMESTAMP_WIDTH{1'b0}};
                first_fault_reset_generation <= {RESET_GEN_WIDTH{1'b0}};
                lost_on_reset_sticky         <= 1'b0;
                clear_low_observed           <= 1'b0;
            end
        end
    end
endmodule
