`timescale 1ns / 1ps

// AFE_PL_ABI_V2 platform output guard.
//
// DESIGN PROPOSAL / OFFLINE ONLY.
// This block is deliberately not connected to physical pins.  It does not
// prove that an independent watchdog or clock monitor exists on Ctrl_C41.
//
// The three guarded outputs use active-low sink/release semantics:
//   1 = release (inactive, fail-safe clamp)
//   0 = sink enabled
//
// Safety failures asynchronously revoke the session.  Re-arming is clocked,
// is permitted only after the health inputs have passed a two-clock recovery
// synchronizer, and requires a newly presented handshake bound to a valid
// external generation plus a reset-surviving anti-replay nonce authority.
module afe_platform_guard #(
    parameter integer NONCE_WIDTH       = 128,
    parameter integer GENERATION_WIDTH  = 32
) (
    input  logic                   clk,
    input  logic                   async_reset,

    input  logic                   platform_fault,
    input  logic                   watchdog_ok,
    input  logic                   clock_monitor_ok,

    // Anti-replay authority.  These inputs MUST be owned outside the reset
    // domain guarded here and MUST survive async_reset.  A production design
    // must also advance/invalidate this authority across PL reload and boot;
    // this RTL does not pretend its local state persists across reconfiguration.
    input  logic                         external_generation_valid,
    input  logic [GENERATION_WIDTH-1:0]  external_session_generation,
    input  logic                         external_last_nonce_valid,
    input  logic [NONCE_WIDTH-1:0]       external_last_accepted_nonce,
    // Request-specific verdict from a reset-surviving replay ledger.  A bare
    // boolean is forbidden because a delayed verdict for request N could arm
    // request N+1.  VALID, FRESH and the echoed tuple must all match the
    // currently presented request.  This is still only an interface contract;
    // the external ledger itself is not implemented by this primitive.
    input  logic                         external_freshness_verdict_valid,
    input  logic                         external_freshness_verdict_fresh,
    input  logic [NONCE_WIDTH-1:0]       external_freshness_verdict_nonce,
    input  logic [GENERATION_WIDTH-1:0]  external_freshness_verdict_generation,

    input  logic                   arm_request_valid,
    input  logic [NONCE_WIDTH-1:0] arm_request_nonce,
    input  logic [GENERATION_WIDTH-1:0] arm_request_generation,
    output logic                   arm_request_ready,
    output logic                   arm_accept_pulse,
    input  logic                   disarm_request,

    input  logic [2:0]             requested_sink_enable_n,
    output logic [2:0]             guarded_sink_enable_n,
    output logic                   output_enable,
    output logic                   session_armed,
    output logic [NONCE_WIDTH-1:0] accepted_session_nonce,
    output logic [GENERATION_WIDTH-1:0] accepted_session_generation
);
    logic [1:0] health_recovery_sync;
    logic       arm_low_observed;
    logic       accepted_nonce_valid;
    logic       async_kill;
    logic       identity_reset_kill;
    logic       arm_accept;

    wire health_recovered = health_recovery_sync[1];
    wire nonce_is_new_local = !accepted_nonce_valid ||
                              (arm_request_nonce != accepted_session_nonce);
    wire nonce_is_nonzero = (arm_request_nonce != {NONCE_WIDTH{1'b0}});
    // Fail closed when the external authority cannot state its last consumed
    // nonce.  At first boot it must provide a valid reserved/sentinel value;
    // VALID=0 never means "no replay risk".
    wire nonce_is_new_external = external_last_nonce_valid &&
                                 (arm_request_nonce !=
                                  external_last_accepted_nonce);
    wire generation_matches = external_generation_valid &&
                              (arm_request_generation ==
                               external_session_generation);
    wire verdict_nonce_matches =
        (external_freshness_verdict_nonce == arm_request_nonce);
    wire verdict_generation_matches =
        (external_freshness_verdict_generation ==
         arm_request_generation);
    // READY is acceptance-qualified.  This avoids a false ready/valid
    // handshake for a zero/stale nonce, stale generation, or a request racing
    // explicit disarm.  Therefore arm_request_valid && arm_request_ready is
    // exactly the event that consumes the request identity.
    // Raw safety/control inputs remain in the asynchronous revoke path.  Only
    // the exact known-safe tuple releases reset; X/Z is conservatively kill.
    // This four-state fail-closed behavior is also synthesizable ordinary
    // combinational logic, not a simulation-only force.
    always_comb begin
        async_kill = 1'b1;
        case ({async_reset, platform_fault, watchdog_ok,
               clock_monitor_ok, disarm_request})
            5'b00110: async_kill = 1'b0;
            default:  async_kill = 1'b1;
        endcase

        identity_reset_kill = 1'b1;
        case (async_reset)
            1'b0:    identity_reset_kill = 1'b0;
            default: identity_reset_kill = 1'b1;
        endcase
    end

    // VALID may itself be X/Z.  Only exact 1/1 consumes the tuple.
    always_comb begin
        arm_accept = 1'b0;
        case ({arm_request_valid, arm_request_ready})
            2'b11:   arm_accept = 1'b1;
            default: arm_accept = 1'b0;
        endcase
    end

    // Asynchronous assertion, synchronous release of the recovered-health
    // qualification.  This is not a replacement for an external independent
    // hardware monitor; it only defines the RTL boundary proposed for one.
    always_ff @(posedge clk or posedge async_kill) begin
        if (async_kill)
            health_recovery_sync <= 2'b00;
        else
            health_recovery_sync <= {health_recovery_sync[0], 1'b1};
    end

    // Session authorization is revoked asynchronously.  arm_low_observed is
    // also cleared, so a VALID held across a failure cannot be accepted after
    // recovery without first returning LOW and presenting a new handshake.
    always_ff @(posedge clk or posedge async_kill) begin
        if (async_kill) begin
            session_armed   <= 1'b0;
            arm_low_observed <= 1'b0;
            arm_accept_pulse <= 1'b0;
        end else begin
            arm_accept_pulse <= 1'b0;

            if (!health_recovered) begin
                session_armed    <= 1'b0;
                arm_low_observed <= 1'b0;
            end else begin
                // Unknown VALID invalidates the post-fault LOW observation.
                // X/Z->1 therefore cannot turn into an implicit request.
                case (arm_request_valid)
                    1'b0:    arm_low_observed <= 1'b1;
                    1'b1:    begin end
                    default: arm_low_observed <= 1'b0;
                endcase

                if (arm_accept) begin
                    session_armed    <= 1'b1;
                    arm_accept_pulse <= 1'b1;
                    arm_low_observed <= 1'b0;
                end
            end
        end
    end

    // The local accepted nonce survives watchdog/clock/platform faults.
    // async_reset erases this local identity; after that boundary replay
    // rejection is intentionally owned by the mandatory external authority.
    always_ff @(posedge clk or posedge identity_reset_kill) begin
        if (identity_reset_kill) begin
            accepted_session_nonce <= {NONCE_WIDTH{1'b0}};
            accepted_session_generation <= {GENERATION_WIDTH{1'b0}};
            accepted_nonce_valid    <= 1'b0;
        end else if (arm_accept) begin
            accepted_session_nonce <= arm_request_nonce;
            accepted_session_generation <= arm_request_generation;
            accepted_nonce_valid    <= 1'b1;
        end
    end

    always_comb begin
        // Every authorization predicate must be exact known 1.  Any X/Z in
        // nonce/generation/verdict/health produces READY=0, not X.
        arm_request_ready = 1'b0;
        case ({!session_armed, health_recovered, arm_low_observed,
               !async_kill, nonce_is_nonzero, nonce_is_new_local,
               nonce_is_new_external, generation_matches,
               external_generation_valid, external_last_nonce_valid,
               external_freshness_verdict_valid,
               external_freshness_verdict_fresh,
               verdict_nonce_matches, verdict_generation_matches})
            14'b11111111111111: arm_request_ready = 1'b1;
            default:            arm_request_ready = 1'b0;
        endcase

        // Clamp is the default.  Output enable exists only for exact known
        // armed + known-safe platform state and an entirely known request
        // pattern.  One X/Z request bit releases all three lines; partial
        // actuation from an uncertain multi-line request is forbidden.
        output_enable = 1'b0;
        guarded_sink_enable_n = 3'b111;
        case ({session_armed, async_kill, ^requested_sink_enable_n})
            3'b100, 3'b101: begin
                output_enable = 1'b1;
                guarded_sink_enable_n = requested_sink_enable_n;
            end
            default: begin
                output_enable = 1'b0;
                guarded_sink_enable_n = 3'b111;
            end
        endcase
    end
endmodule
