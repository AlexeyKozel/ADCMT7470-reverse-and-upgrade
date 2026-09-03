`timescale 1ns / 1ps

module tb_afe_guard_fault;
    localparam integer NONCE_WIDTH = 128;
    localparam integer CODE_WIDTH = 16;

    logic clk = 1'b0;
    logic async_reset = 1'b1;
    logic platform_fault = 1'b0;
    logic watchdog_ok = 1'b1;
    logic clock_monitor_ok = 1'b1;
    logic external_generation_valid = 1'b1;
    logic [31:0] external_session_generation = 32'd1;
    logic external_last_nonce_valid = 1'b1;
    logic [NONCE_WIDTH-1:0] external_last_accepted_nonce = '0;
    logic external_freshness_verdict_valid = 1'b0;
    logic external_freshness_verdict_fresh = 1'b0;
    logic [NONCE_WIDTH-1:0] external_freshness_verdict_nonce = '0;
    logic [31:0] external_freshness_verdict_generation = '0;
    logic arm_request_valid = 1'b0;
    logic [NONCE_WIDTH-1:0] arm_request_nonce = '0;
    logic [31:0] arm_request_generation = 32'd1;
    logic disarm_request = 1'b0;
    logic [2:0] requested_sink_enable_n = 3'b010;
    wire arm_request_ready;
    wire arm_accept_pulse;
    wire [2:0] guarded_sink_enable_n;
    wire output_enable;
    wire session_armed;
    wire [NONCE_WIDTH-1:0] accepted_session_nonce;
    wire [31:0] accepted_session_generation;

    logic inactive = 1'b1;
    logic new_session_clear = 1'b0;
    logic [3:0] fault_valid = 4'b0000;
    logic [63:0] fault_code_flat = 64'd0;
    logic [63:0] timestamp_now = 64'd0;
    logic [31:0] reset_generation = 32'd1;
    wire fault_latched;
    wire [15:0] first_fault_code;
    wire [63:0] first_fault_timestamp;
    wire [31:0] first_fault_reset_generation;
    wire [31:0] reset_seen_generation;
    wire lost_on_reset_sticky;

    integer errors = 0;

    always #5 clk = ~clk;
    always @(posedge clk)
        timestamp_now <= timestamp_now + 1'b1;

    afe_platform_guard #(
        .NONCE_WIDTH(NONCE_WIDTH),
        .GENERATION_WIDTH(32)
    ) guard_dut (
        .clk(clk),
        .async_reset(async_reset),
        .platform_fault(platform_fault),
        .watchdog_ok(watchdog_ok),
        .clock_monitor_ok(clock_monitor_ok),
        .external_generation_valid(external_generation_valid),
        .external_session_generation(external_session_generation),
        .external_last_nonce_valid(external_last_nonce_valid),
        .external_last_accepted_nonce(external_last_accepted_nonce),
        .external_freshness_verdict_valid(external_freshness_verdict_valid),
        .external_freshness_verdict_fresh(external_freshness_verdict_fresh),
        .external_freshness_verdict_nonce(external_freshness_verdict_nonce),
        .external_freshness_verdict_generation(
            external_freshness_verdict_generation),
        .arm_request_valid(arm_request_valid),
        .arm_request_nonce(arm_request_nonce),
        .arm_request_generation(arm_request_generation),
        .arm_request_ready(arm_request_ready),
        .arm_accept_pulse(arm_accept_pulse),
        .disarm_request(disarm_request),
        .requested_sink_enable_n(requested_sink_enable_n),
        .guarded_sink_enable_n(guarded_sink_enable_n),
        .output_enable(output_enable),
        .session_armed(session_armed),
        .accepted_session_nonce(accepted_session_nonce),
        .accepted_session_generation(accepted_session_generation)
    );

    afe_first_fault_latch #(
        .NUM_SOURCES(4),
        .CODE_WIDTH(CODE_WIDTH),
        .TIMESTAMP_WIDTH(64),
        .RESET_GEN_WIDTH(32)
    ) fault_dut (
        .clk(clk),
        .async_reset(async_reset),
        .inactive(inactive),
        .new_session_clear(new_session_clear),
        .fault_valid(fault_valid),
        .fault_code_flat(fault_code_flat),
        .timestamp_now(timestamp_now),
        .reset_generation(reset_generation),
        .fault_latched(fault_latched),
        .first_fault_code(first_fault_code),
        .first_fault_timestamp(first_fault_timestamp),
        .first_fault_reset_generation(first_fault_reset_generation),
        .reset_seen_generation(reset_seen_generation),
        .lost_on_reset_sticky(lost_on_reset_sticky)
    );

    task automatic check(input logic condition, input string message);
        begin
            // X/Z is never a passing assertion.
            if (condition !== 1'b1) begin
                $display("ERROR %s t=%0t", message, $time);
                errors = errors + 1;
            end
        end
    endtask

    task automatic wait_guard_ready;
        integer cycles;
        begin
            cycles = 0;
            while (!arm_request_ready && cycles < 12) begin
                @(posedge clk); #1;
                cycles = cycles + 1;
            end
            check(arm_request_ready, "guard did not become ready");
        end
    endtask

    task automatic arm_with_nonce_generation(
        input logic [NONCE_WIDTH-1:0] nonce,
        input logic [31:0] generation
    );
        begin
            // READY is acceptance-qualified, so publish the immutable payload
            // before waiting for READY and assert VALID only afterwards.
            @(negedge clk);
            arm_request_valid = 1'b0;
            arm_request_nonce = nonce;
            arm_request_generation = generation;
            external_freshness_verdict_nonce = nonce;
            external_freshness_verdict_generation = generation;
            external_freshness_verdict_fresh = 1'b1;
            external_freshness_verdict_valid = 1'b1;
            wait_guard_ready();
            @(negedge clk);
            arm_request_valid = 1'b1;
            @(posedge clk); #1;
            check(arm_accept_pulse, "arm handshake was not accepted");
            check(session_armed && output_enable,
                  "accepted arm did not enable session");
            check(accepted_session_nonce == nonce,
                  "accepted nonce was not recorded");
            check(accepted_session_generation == generation,
                  "accepted generation was not recorded");
            @(negedge clk);
            arm_request_valid = 1'b0;
            // Testbench model of the required reset-surviving anti-replay
            // authority.  Production ownership is external to this RTL.
            external_last_nonce_valid = 1'b1;
            external_last_accepted_nonce = nonce;
            external_freshness_verdict_valid = 1'b0;
            external_freshness_verdict_fresh = 1'b0;
            @(posedge clk); #1;
        end
    endtask

    task automatic arm_with_nonce(input logic [NONCE_WIDTH-1:0] nonce);
        begin
            arm_with_nonce_generation(nonce, external_session_generation);
        end
    endtask

    task automatic publish_freshness_verdict(
        input logic [NONCE_WIDTH-1:0] nonce,
        input logic [31:0] generation,
        input logic fresh
    );
        begin
            external_freshness_verdict_nonce = nonce;
            external_freshness_verdict_generation = generation;
            external_freshness_verdict_fresh = fresh;
            external_freshness_verdict_valid = 1'b1;
        end
    endtask

    task automatic check_async_release(input string source_name);
        begin
            #1;
            check(!output_enable && !session_armed,
                  {source_name, " did not asynchronously revoke session"});
            check(guarded_sink_enable_n == 3'b111,
                  {source_name, " did not clamp all sinks to release"});
        end
    endtask

    task automatic pulse_faults(
        input logic [3:0] valid_mask,
        input logic [15:0] code0,
        input logic [15:0] code1,
        input logic [15:0] code2,
        input logic [15:0] code3
    );
        begin
            @(negedge clk);
            fault_code_flat = {code3, code2, code1, code0};
            fault_valid = valid_mask;
            @(posedge clk); #1;
            @(negedge clk);
            fault_valid = 4'b0000;
            fault_code_flat = 64'd0;
        end
    endtask

    initial begin
        // Reset state and recovery qualification.
        repeat (3) @(posedge clk);
        #1;
        check(!output_enable && guarded_sink_enable_n == 3'b111,
              "reset did not hold fail-safe release");
        async_reset = 1'b0;
        repeat (4) @(posedge clk);
        #1;
        check(reset_seen_generation == 32'd1,
              "reset generation was not exposed after reset");
        check(lost_on_reset_sticky,
              "reset did not assert LOST_ON_RESET boundary");

        // An explicit inactive new-session clear acknowledges the initial
        // reset boundary without inventing a persisted fault record.
        @(negedge clk); new_session_clear = 1'b1;
        @(posedge clk); #1;
        check(!lost_on_reset_sticky,
              "inactive clear did not acknowledge reset-loss boundary");
        @(negedge clk); new_session_clear = 1'b0;

        // Missing reset-surviving anti-replay state is fail-closed.
        external_last_nonce_valid = 1'b0;
        repeat (2) @(posedge clk); #1;
        check(!arm_request_ready && !output_enable,
              "invalid external nonce authority did not fail closed");
        external_last_nonce_valid = 1'b1;

        // A zero nonce is never a session identity.  READY must remain LOW so
        // valid&&ready cannot falsely advertise a consumed invalid request.
        external_last_accepted_nonce = {NONCE_WIDTH{1'b1}};
        @(negedge clk);
        arm_request_nonce = {NONCE_WIDTH{1'b0}};
        arm_request_generation = external_session_generation;
        publish_freshness_verdict(arm_request_nonce,
                                  arm_request_generation, 1'b1);
        arm_request_valid = 1'b1;
        #1;
        check(!arm_request_ready, "zero nonce advertised READY");
        @(posedge clk); #1;
        check(!arm_accept_pulse && !session_armed,
              "zero nonce was accepted");
        @(negedge clk); arm_request_valid = 1'b0;
        external_freshness_verdict_valid = 1'b0;
        external_last_accepted_nonce = {NONCE_WIDTH{1'b0}};
        repeat (2) @(posedge clk);

        // Initial explicit session handshake and all three active-low sinks.
        arm_with_nonce(64'h1001);
        requested_sink_enable_n = 3'b000;
        #1;
        check(guarded_sink_enable_n == 3'b000,
              "enabled guard did not pass requested sink pattern");
        requested_sink_enable_n = 3'b101;
        #1;
        check(guarded_sink_enable_n == 3'b101,
              "enabled guard corrupted requested sink pattern");
        requested_sink_enable_n = 3'b0x0;
        #1;
        check(!output_enable && guarded_sink_enable_n === 3'b111,
              "X requested sink pattern did not release all outputs");
        requested_sink_enable_n = 3'bz01;
        #1;
        check(!output_enable && guarded_sink_enable_n === 3'b111,
              "Z requested sink pattern did not release all outputs");
        requested_sink_enable_n = 3'b101;

        // Four-state safety inputs fail closed and revoke the session.  Each
        // recovery still requires a fresh explicit arm handshake.
        @(negedge clk); #2 platform_fault = 1'bx;
        check_async_release("platform_fault X");
        #2 platform_fault = 1'b0;
        repeat (5) @(posedge clk); #1;
        arm_with_nonce(64'h10A1);

        @(negedge clk); #2 watchdog_ok = 1'bz;
        check_async_release("watchdog Z");
        #2 watchdog_ok = 1'b1;
        repeat (5) @(posedge clk); #1;
        arm_with_nonce(64'h10A2);

        @(negedge clk); #2 clock_monitor_ok = 1'bx;
        check_async_release("clock monitor X");
        #2 clock_monitor_ok = 1'b1;
        repeat (5) @(posedge clk); #1;
        arm_with_nonce(64'h10A3);

        // Platform fault: immediate revoke, no recovery-based automatic arm.
        @(negedge clk); #2 platform_fault = 1'b1;
        check_async_release("platform_fault");
        #2 platform_fault = 1'b0;
        repeat (5) @(posedge clk); #1;
        check(!output_enable && !session_armed,
              "platform recovery automatically re-enabled outputs");
        arm_with_nonce(64'h1002);

        // Watchdog failure is also in the raw asynchronous clamp path.
        @(negedge clk); #2 watchdog_ok = 1'b0;
        check_async_release("watchdog failure");
        #2 watchdog_ok = 1'b1;
        repeat (5) @(posedge clk); #1;
        check(!output_enable, "watchdog recovery automatically re-enabled");
        arm_with_nonce(64'h1003);

        // Clock monitor failure must release without sequencer progress.
        @(negedge clk); #2 clock_monitor_ok = 1'b0;
        check_async_release("clock monitor failure");
        #2 clock_monitor_ok = 1'b1;
        repeat (5) @(posedge clk); #1;
        check(!output_enable, "clock recovery automatically re-enabled");
        arm_with_nonce(64'h1004);

        // A VALID retained over a fault must not become an implicit handshake.
        @(negedge clk);
        arm_request_valid = 1'b1;
        arm_request_nonce = 64'h1005;
        arm_request_generation = external_session_generation;
        publish_freshness_verdict(arm_request_nonce,
                                  arm_request_generation, 1'b1);
        #2 platform_fault = 1'b1;
        check_async_release("platform fault with VALID held");
        #2 platform_fault = 1'b0;
        repeat (6) @(posedge clk); #1;
        check(!output_enable && !arm_request_ready,
              "held VALID was accepted after fault recovery");

        // Returning VALID low permits a request, but the old nonce is rejected.
        @(negedge clk); arm_request_valid = 1'b0;
        wait_guard_ready();
        @(negedge clk);
        arm_request_nonce = 64'h1004;
        publish_freshness_verdict(arm_request_nonce,
                                  arm_request_generation, 1'b1);
        arm_request_valid = 1'b1;
        @(posedge clk); #1;
        check(!arm_accept_pulse && !session_armed,
              "previous nonce was accepted after recovery");
        @(negedge clk); arm_request_valid = 1'b0;
        external_freshness_verdict_valid = 1'b0;
        repeat (2) @(posedge clk);
        arm_with_nonce(64'h1005);

        // Unknown disarm is also fail-closed and cannot auto-resume.
        @(negedge clk); #2 disarm_request = 1'bx;
        check_async_release("disarm X");
        #2 disarm_request = 1'b0;
        repeat (5) @(posedge clk); #1;
        check(!output_enable && !session_armed,
              "disarm X recovery automatically re-enabled outputs");
        arm_with_nonce(64'h105A);

        // Explicit disarm also requires a separate new session handshake.
        @(negedge clk); disarm_request = 1'b1;
        @(posedge clk); #1;
        check(!session_armed && !output_enable,
              "explicit disarm did not release session");
        @(negedge clk); disarm_request = 1'b0;
        repeat (3) @(posedge clk); #1;
        check(!output_enable, "explicit disarm automatically re-enabled");

        // X/Z on request and external authorization inputs cannot consume an
        // identity.  READY itself must be known 0 for every uncertain payload
        // or verdict field.
        begin : unknown_handshake_inputs
            logic [NONCE_WIDTH-1:0] saved_nonce;
            logic [31:0] saved_generation;
            saved_nonce = accepted_session_nonce;
            saved_generation = accepted_session_generation;
            @(negedge clk);
            arm_request_valid = 1'b0;
            arm_request_nonce = 64'hD00D;
            arm_request_generation = external_session_generation;
            publish_freshness_verdict(arm_request_nonce,
                                      arm_request_generation, 1'b1);
            wait_guard_ready();

            @(negedge clk); arm_request_valid = 1'bx;
            @(posedge clk); #1;
            check(!arm_accept_pulse && !session_armed,
                  "X request VALID consumed identity");
            @(negedge clk); arm_request_valid = 1'bz;
            @(posedge clk); #1;
            check(!arm_accept_pulse && !session_armed,
                  "Z request VALID consumed identity");
            @(negedge clk); arm_request_valid = 1'b0;
            repeat (2) @(posedge clk); #1;

            arm_request_nonce[7] = 1'bx; #1;
            check(arm_request_ready === 1'b0,
                  "X nonce propagated into READY");
            arm_request_nonce = 64'hD00D;
            arm_request_generation[3] = 1'bz; #1;
            check(arm_request_ready === 1'b0,
                  "Z generation propagated into READY");
            arm_request_generation = external_session_generation;

            external_generation_valid = 1'bx; #1;
            check(arm_request_ready === 1'b0,
                  "X generation-valid propagated into READY");
            external_generation_valid = 1'b1;
            external_last_nonce_valid = 1'bz; #1;
            check(arm_request_ready === 1'b0,
                  "Z last-nonce-valid propagated into READY");
            external_last_nonce_valid = 1'b1;

            external_freshness_verdict_valid = 1'bx; #1;
            check(arm_request_ready === 1'b0,
                  "X verdict-valid propagated into READY");
            external_freshness_verdict_valid = 1'b1;
            external_freshness_verdict_fresh = 1'bz; #1;
            check(arm_request_ready === 1'b0,
                  "Z verdict-fresh propagated into READY");
            external_freshness_verdict_fresh = 1'b1;
            external_freshness_verdict_nonce[9] = 1'bx; #1;
            check(arm_request_ready === 1'b0,
                  "X verdict nonce propagated into READY");
            external_freshness_verdict_nonce = arm_request_nonce;
            external_freshness_verdict_generation[5] = 1'bz; #1;
            check(arm_request_ready === 1'b0,
                  "Z verdict generation propagated into READY");
            external_freshness_verdict_generation = arm_request_generation;

            check(accepted_session_nonce == saved_nonce &&
                  accepted_session_generation == saved_generation,
                  "uncertain handshake input changed accepted identity");
            external_freshness_verdict_valid = 1'b0;
        end

        // Simultaneous disarm and arm while unarmed must neither assert READY
        // nor silently consume the nonce/generation identity.
        begin : disarm_arm_race
            logic [NONCE_WIDTH-1:0] saved_nonce;
            logic [31:0] saved_generation;
            saved_nonce = accepted_session_nonce;
            saved_generation = accepted_session_generation;
            @(negedge clk);
            arm_request_nonce = 64'hD15A;
            arm_request_generation = external_session_generation;
            publish_freshness_verdict(arm_request_nonce,
                                      arm_request_generation, 1'b1);
            arm_request_valid = 1'b1;
            disarm_request = 1'b1;
            #1;
            check(!arm_request_ready,
                  "arm/disarm race advertised READY");
            @(posedge clk); #1;
            check(!arm_accept_pulse && !session_armed,
                  "arm/disarm race armed the session");
            check(accepted_session_nonce == saved_nonce &&
                  accepted_session_generation == saved_generation,
                  "arm/disarm race silently consumed identity");
            @(negedge clk);
            arm_request_valid = 1'b0;
            external_freshness_verdict_valid = 1'b0;
            disarm_request = 1'b0;
            repeat (2) @(posedge clk); #1;
        end
        arm_with_nonce(64'h1006);

        // The last-nonce comparison is insufficient for A->B->A.  Model the
        // mandatory external replay ledger rejecting the non-adjacent reuse.
        @(negedge clk); disarm_request = 1'b1;
        @(posedge clk); #1;
        @(negedge clk); disarm_request = 1'b0;
        repeat (2) @(posedge clk); #1;
        arm_with_nonce(64'h10B0);
        @(negedge clk); disarm_request = 1'b1;
        @(posedge clk); #1;
        @(negedge clk);
        disarm_request = 1'b0;
        arm_request_valid = 1'b0;
        arm_request_nonce = 64'h1006;
        arm_request_generation = external_session_generation;
        // First present a delayed positive verdict for request N while N+1 is
        // current.  Tuple echo must prevent cross-request authorization.
        publish_freshness_verdict(64'h10B0,
                                  external_session_generation, 1'b1);
        repeat (2) @(posedge clk); #1;
        check(!arm_request_ready,
              "delayed verdict N authorized request N+1");
        // The correctly bound ledger verdict now rejects the A-B-A replay.
        publish_freshness_verdict(arm_request_nonce,
                                  arm_request_generation, 1'b0);
        #1;
        check(!arm_request_ready,
              "external replay ledger did not block A-B-A nonce");
        @(negedge clk); arm_request_valid = 1'b1;
        @(posedge clk); #1;
        check(!arm_accept_pulse && !session_armed &&
              accepted_session_nonce == 64'h10B0,
              "A-B-A nonce replay was consumed");
        @(negedge clk);
        arm_request_valid = 1'b0;
        external_freshness_verdict_valid = 1'b0;
        repeat (2) @(posedge clk); #1;

        // A request bound to a stale external generation is rejected even
        // though its nonce is otherwise new.
        @(negedge clk); disarm_request = 1'b1;
        @(posedge clk); #1;
        @(negedge clk); disarm_request = 1'b0;
        repeat (3) @(posedge clk);
        @(negedge clk);
        arm_request_nonce = 64'h1BAD;
        arm_request_generation = 32'd0;
        publish_freshness_verdict(arm_request_nonce,
                                  arm_request_generation, 1'b1);
        arm_request_valid = 1'b1;
        #1;
        check(!arm_request_ready,
              "stale generation advertised READY");
        @(posedge clk); #1;
        check(!arm_accept_pulse && !session_armed,
              "stale session generation was accepted");
        @(negedge clk); arm_request_valid = 1'b0;
        external_freshness_verdict_valid = 1'b0;
        repeat (2) @(posedge clk);
        arm_with_nonce(64'h1007);

        // First-fault source coverage and immutability.
        inactive = 1'b0;
        pulse_faults(4'b0001, 16'h0101, 0, 0, 0);
        check(fault_latched && first_fault_code == 16'h0101,
              "fault source 0 was not recorded");
        check(first_fault_reset_generation == reset_generation,
              "fault reset generation was not snapshotted");
        check(first_fault_timestamp + 1'b1 == timestamp_now,
              "fault timestamp was not snapshotted at first-fault edge");
        begin : immutable_check
            logic [63:0] captured_time;
            captured_time = first_fault_timestamp;
            pulse_faults(4'b0010, 0, 16'h0202, 0, 0);
            check(first_fault_code == 16'h0101 &&
                  first_fault_timestamp == captured_time,
                  "later fault overwrote first fault");
        end

        // Clear is rejected while active and may not be carried HIGH into a
        // later inactive state.  A fresh LOW observation while inactive is
        // required before the next clear assertion can be consumed.
        @(negedge clk); new_session_clear = 1'b1;
        @(posedge clk); #1;
        check(fault_latched, "active-state clear erased first fault");
        @(negedge clk); inactive = 1'b1;
        @(posedge clk); #1;
        check(fault_latched,
              "active-state clear was carried into inactive state");
        @(negedge clk); new_session_clear = 1'b0;
        @(posedge clk); #1;
        @(negedge clk); new_session_clear = 1'b1;
        @(posedge clk); #1;
        check(!fault_latched && first_fault_code == 0,
              "fresh inactive new-session clear failed");
        @(negedge clk); new_session_clear = 1'b0;

        pulse_faults(4'b0010, 0, 16'h0202, 0, 0);
        check(first_fault_code == 16'h0202, "fault source 1 failed");
        @(negedge clk); new_session_clear = 1'b1;
        @(posedge clk); #1; @(negedge clk); new_session_clear = 1'b0;
        pulse_faults(4'b0100, 0, 0, 16'h0303, 0);
        check(first_fault_code == 16'h0303, "fault source 2 failed");
        @(negedge clk); new_session_clear = 1'b1;
        @(posedge clk); #1; @(negedge clk); new_session_clear = 1'b0;
        pulse_faults(4'b1000, 0, 0, 0, 16'h0404);
        check(first_fault_code == 16'h0404, "fault source 3 failed");

        // Deterministic simultaneous-fault priority: source 1 beats source 3.
        @(negedge clk); new_session_clear = 1'b1;
        @(posedge clk); #1; @(negedge clk); new_session_clear = 1'b0;
        pulse_faults(4'b1010, 0, 16'h1212, 0, 16'h3434);
        check(first_fault_code == 16'h1212,
              "simultaneous fault priority was not low-index first");

        // A zero code is not a fault; the next nonzero source wins.
        @(negedge clk); new_session_clear = 1'b1;
        @(posedge clk); #1; @(negedge clk); new_session_clear = 1'b0;
        pulse_faults(4'b0101, 16'h0000, 0, 16'h5656, 0);
        check(first_fault_code == 16'h5656,
              "zero-code source prevented nonzero fault capture");

        // Unknown fault/clear handshake inputs never authorize a clear and do
        // not fabricate a code.  The existing immutable record must survive.
        @(negedge clk);
        new_session_clear = 1'b1;
        fault_valid = 4'b000x;
        fault_code_flat[15:0] = 16'h7777;
        @(posedge clk); #1;
        check(fault_latched && first_fault_code == 16'h5656,
              "X fault-valid allowed clear or fabricated a fault");
        @(negedge clk);
        new_session_clear = 1'b0;
        fault_valid = 0;
        fault_code_flat = 0;
        @(posedge clk); #1;

        @(negedge clk);
        new_session_clear = 1'b1;
        fault_valid = 4'b000z;
        fault_code_flat[15:0] = 16'h7777;
        @(posedge clk); #1;
        check(fault_latched && first_fault_code == 16'h5656,
              "Z fault-valid allowed clear or fabricated a fault");
        @(negedge clk);
        new_session_clear = 1'b0;
        fault_valid = 0;
        fault_code_flat = 0;
        @(posedge clk); #1;

        @(negedge clk);
        new_session_clear = 1'b1;
        fault_valid = 4'b0001;
        fault_code_flat[15:0] = 16'h7x77;
        @(posedge clk); #1;
        check(fault_latched && first_fault_code == 16'h5656,
              "X fault code allowed clear or replaced first fault");
        @(negedge clk);
        new_session_clear = 1'b0;
        fault_valid = 0;
        fault_code_flat = 0;
        @(posedge clk); #1;

        @(negedge clk);
        inactive = 1'bx;
        new_session_clear = 1'b1;
        @(posedge clk); #1;
        check(fault_latched && first_fault_code == 16'h5656,
              "X inactive authorized clear");
        @(negedge clk);
        inactive = 1'b1;
        new_session_clear = 1'bz;
        @(posedge clk); #1;
        check(fault_latched && first_fault_code == 16'h5656,
              "Z clear authorized clear");
        @(negedge clk); new_session_clear = 1'b0;

        // Concurrent asserted fault prevents a new-session clear.
        @(negedge clk);
        new_session_clear = 1'b1;
        fault_valid = 4'b0001;
        fault_code_flat[15:0] = 16'h7777;
        @(posedge clk); #1;
        check(fault_latched && first_fault_code == 16'h5656,
              "clear erased record while fault remained asserted");
        @(negedge clk);
        new_session_clear = 1'b0;
        fault_valid = 0;
        fault_code_flat = 0;

        // Clear the retained record, then assert clear and a new first fault
        // on the same edge.  The fault must win and preserve its own timestamp
        // and reset generation rather than disappearing behind the clear.
        @(posedge clk); #1;
        @(negedge clk); new_session_clear = 1'b1;
        @(posedge clk); #1;
        check(!fault_latched, "qualified clear did not erase retained fault");
        @(negedge clk); new_session_clear = 1'b0;
        @(posedge clk); #1;

        // An uncertain higher-priority source blocks selection of a known
        // lower-priority source; otherwise priority could be fabricated.
        @(negedge clk);
        fault_valid = 4'b001x;
        fault_code_flat = {16'h0000, 16'h0000, 16'h2222, 16'h1111};
        @(posedge clk); #1;
        check(!fault_latched,
              "lower-priority fault selected past uncertain source 0");
        @(negedge clk);
        fault_valid = 0;
        fault_code_flat = 0;
        @(posedge clk); #1;

        @(negedge clk);
        new_session_clear = 1'b1;
        fault_valid = 4'b0001;
        fault_code_flat[15:0] = 16'h8888;
        @(posedge clk); #1;
        check(fault_latched && first_fault_code == 16'h8888,
              "concurrent clear suppressed a new first fault");
        check(first_fault_reset_generation == reset_generation &&
              first_fault_timestamp + 1'b1 == timestamp_now,
              "concurrent clear/fault snapshot metadata mismatch");
        @(negedge clk);
        fault_valid = 0;
        fault_code_flat = 0;
        // Retain CLEAR high for another clock: the rejected colliding clear
        // must not erase the newly captured fault after the source drops.
        @(posedge clk); #1;
        check(fault_latched && first_fault_code == 16'h8888,
              "held colliding clear erased first fault one cycle later");

        // async_reset while outputs are enabled and a prior fault is retained:
        // immediate release, explicit LOST_ON_RESET, and external anti-replay.
        inactive = 1'b0;
        // Deliberately retain CLEAR high across reset.  It must not
        // acknowledge the reset-loss boundary after reset deassertion.
        new_session_clear = 1'b1;
        reset_generation = 32'd2;
        external_session_generation = 32'd2;
        @(negedge clk); #2 async_reset = 1'b1;
        #1;
        check(!output_enable && !session_armed &&
              guarded_sink_enable_n == 3'b111,
              "async reset did not immediately release enabled outputs");
        check(!fault_latched && first_fault_code == 0 &&
              reset_seen_generation == 0,
              "async reset did not expose volatile fault loss");
        check(lost_on_reset_sticky,
              "async reset with prior fault did not assert loss sticky");
        #2 async_reset = 1'b0;
        arm_request_valid = 1'b0;
        repeat (4) @(posedge clk); #1;
        check(reset_seen_generation == 32'd2,
              "new reset generation not exposed after reset");
        check(!output_enable,
              "reset recovery automatically re-enabled outputs");
        @(negedge clk); inactive = 1'b1;
        @(posedge clk); #1;
        check(lost_on_reset_sticky,
              "clear held across reset acknowledged volatile loss");

        // The raw nonce accepted before reset remains present in the external
        // anti-replay authority and must be rejected in the new generation.
        @(negedge clk);
        arm_request_nonce = 64'h1007;
        arm_request_generation = 32'd2;
        publish_freshness_verdict(arm_request_nonce,
                                  arm_request_generation, 1'b0);
        arm_request_valid = 1'b1;
        #1;
        check(!arm_request_ready,
              "replayed nonce advertised READY after async reset");
        @(posedge clk); #1;
        check(!arm_accept_pulse && !session_armed,
              "same nonce was replayed across async reset");
        @(negedge clk); arm_request_valid = 1'b0;
        external_freshness_verdict_valid = 1'b0;
        repeat (2) @(posedge clk);

        // Even a fresh nonce cannot be paired with the pre-reset generation.
        @(negedge clk);
        arm_request_nonce = 64'h2001;
        arm_request_generation = 32'd1;
        publish_freshness_verdict(arm_request_nonce,
                                  arm_request_generation, 1'b1);
        arm_request_valid = 1'b1;
        #1;
        check(!arm_request_ready,
              "pre-reset generation advertised READY after async reset");
        @(posedge clk); #1;
        check(!arm_accept_pulse && !session_armed,
              "fresh nonce with stale generation was accepted after reset");
        @(negedge clk); arm_request_valid = 1'b0;
        external_freshness_verdict_valid = 1'b0;
        repeat (2) @(posedge clk);
        arm_with_nonce(64'h2001);

        // The new session clear is the explicit acknowledgement of the reset
        // loss boundary; it may only occur while inactive.
        @(negedge clk); disarm_request = 1'b1;
        @(posedge clk); #1;
        @(negedge clk); disarm_request = 1'b0;
        // CLEAR was held HIGH across reset and remains unqualified.  Present a
        // post-reset LOW in inactive state before the fresh clear handshake.
        inactive = 1'b1;
        new_session_clear = 1'b0;
        @(posedge clk); #1;
        check(lost_on_reset_sticky,
              "LOW qualification itself cleared reset-loss sticky");
        @(negedge clk); new_session_clear = 1'b1;
        @(posedge clk); #1;
        check(!lost_on_reset_sticky,
              "new session did not acknowledge reset-loss sticky");
        @(negedge clk); new_session_clear = 1'b0;

        // X and Z reset levels are treated as asserted boundaries by both
        // guard and volatile first-fault storage, never propagated to outputs.
        arm_with_nonce(64'h2002);
        reset_generation = 32'd3;
        external_session_generation = 32'd3;
        @(negedge clk); #2 async_reset = 1'bx;
        check_async_release("async reset X");
        check(lost_on_reset_sticky && !fault_latched,
              "async reset X did not mark volatile loss");
        #2 async_reset = 1'b0;
        arm_request_valid = 1'b0;
        repeat (5) @(posedge clk); #1;
        check(!output_enable && !session_armed,
              "async reset X recovery automatically re-enabled");
        arm_with_nonce(64'h3001);

        reset_generation = 32'd4;
        external_session_generation = 32'd4;
        @(negedge clk); #2 async_reset = 1'bz;
        check_async_release("async reset Z");
        check(lost_on_reset_sticky && !fault_latched,
              "async reset Z did not mark volatile loss");
        #2 async_reset = 1'b0;
        arm_request_valid = 1'b0;
        repeat (5) @(posedge clk); #1;
        check(!output_enable && !session_armed,
              "async reset Z recovery automatically re-enabled");

        if (errors == 0)
            $display("AFE_GUARD_FAULT_SIM_PASS");
        else
            $display("AFE_GUARD_FAULT_SIM_FAIL errors=%0d", errors);
        $finish;
    end
endmodule
