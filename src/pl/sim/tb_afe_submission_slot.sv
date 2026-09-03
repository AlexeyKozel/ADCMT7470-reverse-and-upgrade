`timescale 1ns / 1ps

module tb_afe_submission_slot;
    localparam integer MAX_WORDS   = 96;
    localparam integer ADDR_WIDTH  = 7;
    localparam integer COUNT_WIDTH = 7;

    localparam [2:0] FREE       = 3'd0;
    localparam [2:0] PS_WRITING = 3'd1;
    localparam [2:0] COMMITTED  = 3'd2;
    localparam [2:0] PL_OWNED   = 3'd3;
    localparam [2:0] DONE       = 3'd4;

    localparam [7:0] ERR_MULTIPLE_TRANSITIONS = 8'h01;
    localparam [7:0] ERR_WRITE_LOCKED         = 8'h03;
    localparam [7:0] ERR_TORN_COMMIT          = 8'h06;
    localparam [7:0] ERR_PUBLICATION_MUTATED  = 8'h08;
    localparam [7:0] ERR_VALIDATION_REJECTED  = 8'h0a;
    localparam [7:0] ERR_RESET_GENERATION     = 8'h0b;
    localparam [7:0] ERR_NONMONOTONIC_IDENTITY = 8'h0c;
    localparam [7:0] ERR_VALIDATION_TOKEN     = 8'h0d;
    localparam [31:0] CRC_SALT = 32'hc32c_0180;

    logic clk = 1'b0;
    logic reset_n = 1'b0;
    logic ps_begin = 1'b0;
    logic ps_write_valid = 1'b0;
    logic [ADDR_WIDTH-1:0] ps_write_addr = '0;
    logic [31:0] ps_write_data = '0;
    logic ps_commit = 1'b0;
    logic [31:0] ps_incarnation = 32'd1;
    logic [63:0] ps_commit_sequence = 64'd1;
    logic [COUNT_WIDTH-1:0] ps_expected_words = '0;
    logic [31:0] ps_descriptor_crc32c_copy = '0;
    logic ps_release = 1'b0;
    logic [31:0] reset_generation = 32'd1;
    logic reset_generation_valid = 1'b1;
    logic reset_generation_fresh = 1'b0;
    logic validation_accept = 1'b0;
    logic validation_reject = 1'b0;
    logic [31:0] validation_response_incarnation = '0;
    logic [63:0] validation_response_commit_sequence = '0;
    logic [31:0] validation_response_reset_generation = '0;
    logic [31:0] validation_response_descriptor_crc32c_copy = '0;
    logic pl_done = 1'b0;
    logic [ADDR_WIDTH-1:0] snapshot_rd_addr = '0;

    wire [31:0] snapshot_rd_data;
    wire snapshot_validate_request, snapshot_valid;
    wire [COUNT_WIDTH-1:0] snapshot_word_count;
    wire [31:0] snapshot_incarnation;
    wire [63:0] snapshot_commit_sequence;
    wire [31:0] snapshot_reset_generation;
    wire [31:0] snapshot_descriptor_crc32c_copy;
    wire [31:0] validation_request_incarnation;
    wire [63:0] validation_request_commit_sequence;
    wire [31:0] validation_request_reset_generation;
    wire [31:0] validation_request_descriptor_crc32c_copy;
    wire [2:0] slot_state;
    wire content_validated, reset_generation_armed;
    wire ps_begin_accepted, ps_write_accepted, ps_commit_accepted;
    wire validation_accepted, pl_done_accepted, ps_release_accepted;
    wire request_rejected, error_valid;
    wire [7:0] error_code;

    logic [31:0] saved_incarnation;
    logic [63:0] saved_sequence;
    logic [31:0] saved_generation;
    logic [31:0] saved_crc32c_copy;
    logic [31:0] stale_a_incarnation;
    logic [63:0] stale_a_sequence;
    logic [31:0] stale_a_generation;
    logic [31:0] stale_a_crc32c_copy;
    integer errors = 0;
    integer monitor_cycles = 0;

    always #5 clk = ~clk;

    // Default instantiation is itself ABI integration evidence: 96 x 32-bit
    // descriptor words and a 64-bit commit sequence.
    afe_submission_slot dut (
        .clk(clk),
        .reset_n(reset_n),
        .ps_begin(ps_begin),
        .ps_write_valid(ps_write_valid),
        .ps_write_addr(ps_write_addr),
        .ps_write_data(ps_write_data),
        .ps_commit(ps_commit),
        .ps_incarnation(ps_incarnation),
        .ps_commit_sequence(ps_commit_sequence),
        .ps_expected_words(ps_expected_words),
        .ps_descriptor_crc32c_copy(ps_descriptor_crc32c_copy),
        .ps_release(ps_release),
        .reset_generation(reset_generation),
        .reset_generation_valid(reset_generation_valid),
        .reset_generation_fresh(reset_generation_fresh),
        .validation_accept(validation_accept),
        .validation_reject(validation_reject),
        .validation_response_incarnation(validation_response_incarnation),
        .validation_response_commit_sequence(validation_response_commit_sequence),
        .validation_response_reset_generation(validation_response_reset_generation),
        .validation_response_descriptor_crc32c_copy(
            validation_response_descriptor_crc32c_copy),
        .pl_done(pl_done),
        .snapshot_rd_addr(snapshot_rd_addr),
        .snapshot_rd_data(snapshot_rd_data),
        .snapshot_validate_request(snapshot_validate_request),
        .snapshot_valid(snapshot_valid),
        .snapshot_word_count(snapshot_word_count),
        .snapshot_incarnation(snapshot_incarnation),
        .snapshot_commit_sequence(snapshot_commit_sequence),
        .snapshot_reset_generation(snapshot_reset_generation),
        .snapshot_descriptor_crc32c_copy(snapshot_descriptor_crc32c_copy),
        .validation_request_incarnation(validation_request_incarnation),
        .validation_request_commit_sequence(validation_request_commit_sequence),
        .validation_request_reset_generation(validation_request_reset_generation),
        .validation_request_descriptor_crc32c_copy(
            validation_request_descriptor_crc32c_copy),
        .slot_state(slot_state),
        .content_validated(content_validated),
        .reset_generation_armed(reset_generation_armed),
        .ps_begin_accepted(ps_begin_accepted),
        .ps_write_accepted(ps_write_accepted),
        .ps_commit_accepted(ps_commit_accepted),
        .validation_accepted(validation_accepted),
        .pl_done_accepted(pl_done_accepted),
        .ps_release_accepted(ps_release_accepted),
        .request_rejected(request_rejected),
        .error_valid(error_valid),
        .error_code(error_code)
    );

    always @(posedge clk) begin
        if (reset_n) begin
            monitor_cycles = monitor_cycles + 1;
            if ((content_validated !== 1'b0) &&
                (content_validated !== 1'b1)) begin
                $display("ERROR content_validated became X/Z");
                errors = errors + 1;
            end
            if ((content_validated === 1'b1) &&
                ((slot_state !== PL_OWNED) ||
                 (snapshot_valid !== 1'b1) ||
                 (ps_descriptor_crc32c_copy !==
                  snapshot_descriptor_crc32c_copy))) begin
                $display("ERROR content validation without exact PL ownership");
                errors = errors + 1;
            end
        end
    end

    task automatic check(input logic condition, input [8*112-1:0] message);
        begin
            // Four-state strict: X/Z never counts as a passing assertion.
            if (condition !== 1'b1) begin
                $display("ERROR %0s", message);
                errors = errors + 1;
            end
        end
    endtask

    task automatic clean_reset;
        begin
            @(negedge clk);
            reset_n = 1'b0;
            ps_begin = 1'b0;
            ps_write_valid = 1'b0;
            ps_commit = 1'b0;
            ps_release = 1'b0;
            validation_accept = 1'b0;
            validation_reject = 1'b0;
            validation_response_incarnation = '0;
            validation_response_commit_sequence = '0;
            validation_response_reset_generation = '0;
            validation_response_descriptor_crc32c_copy = '0;
            pl_done = 1'b0;
            reset_generation = reset_generation + 1'b1;
            reset_generation_valid = 1'b1;
            reset_generation_fresh = 1'b1;
            repeat (2) @(posedge clk);
            @(negedge clk); reset_n = 1'b1;
            @(posedge clk); #1;
            check(slot_state == FREE && !content_validated &&
                  !snapshot_valid && snapshot_descriptor_crc32c_copy == 0 &&
                  !error_valid && !reset_generation_armed,
                  "reset did not return slot to unarmed clean FREE");
        end
    endtask

    task automatic begin_slot(input [31:0] incarnation);
        begin
            @(negedge clk);
            ps_incarnation = incarnation;
            // The slot does not compute descriptor CRC; this deterministic
            // value models the ABI control copy published by PS.
            ps_descriptor_crc32c_copy = incarnation ^ CRC_SALT;
            ps_begin = 1'b1;
            @(posedge clk); #1;
            check(ps_begin_accepted && slot_state == PS_WRITING,
                  "PS begin was not accepted");
            @(negedge clk);
            ps_begin = 1'b0;
            reset_generation_fresh = 1'b0;
        end
    endtask

    task automatic write_word(input [ADDR_WIDTH-1:0] address, input [31:0] data);
        begin
            @(negedge clk);
            ps_write_addr = address;
            ps_write_data = data;
            ps_write_valid = 1'b1;
            @(posedge clk); #1;
            check(ps_write_accepted, "descriptor write was not accepted");
            @(negedge clk); ps_write_valid = 1'b0;
        end
    endtask

    task automatic write_prefix(input [31:0] base, input integer word_count);
        integer word_index;
        begin
            for (word_index = 0; word_index < word_count; word_index = word_index + 1)
                write_word(word_index, base + word_index);
        end
    endtask

    task automatic write_full_descriptor(input [31:0] base);
        begin
            write_prefix(base, MAX_WORDS);
        end
    endtask

    task automatic commit_full(input [63:0] commit_seq);
        begin
            @(negedge clk);
            ps_commit_sequence = commit_seq;
            ps_expected_words = MAX_WORDS;
            ps_commit = 1'b1;
            @(posedge clk); #1;
            check(ps_commit_accepted && slot_state == COMMITTED,
                  "exact 96-word commit was not accepted");
            @(negedge clk); ps_commit = 1'b0;
        end
    endtask

    task automatic wait_for_validation_request;
        integer timeout;
        begin
            timeout = 0;
            while (!snapshot_validate_request && timeout < (MAX_WORDS + 8)) begin
                @(posedge clk); #1;
                timeout = timeout + 1;
            end
            check(snapshot_validate_request,
                  "snapshot validation request timed out");
        end
    endtask

    task automatic echo_current_validation_token;
        begin
            validation_response_incarnation = validation_request_incarnation;
            validation_response_commit_sequence = validation_request_commit_sequence;
            validation_response_reset_generation = validation_request_reset_generation;
            validation_response_descriptor_crc32c_copy =
                validation_request_descriptor_crc32c_copy;
        end
    endtask

    task automatic wait_and_accept_snapshot;
        begin
            wait_for_validation_request();
            saved_incarnation = validation_request_incarnation;
            saved_sequence = validation_request_commit_sequence;
            saved_generation = validation_request_reset_generation;
            saved_crc32c_copy = validation_request_descriptor_crc32c_copy;
            repeat (2) begin
                @(posedge clk); #1;
                check(snapshot_validate_request &&
                      validation_request_incarnation == saved_incarnation &&
                      validation_request_commit_sequence == saved_sequence &&
                      validation_request_reset_generation == saved_generation &&
                      validation_request_descriptor_crc32c_copy ==
                          saved_crc32c_copy &&
                      snapshot_descriptor_crc32c_copy == saved_crc32c_copy,
                      "validation request token was not immutable");
            end
            @(negedge clk);
            echo_current_validation_token();
            validation_accept = 1'b1;
            @(posedge clk); #1;
            check(validation_accepted && slot_state == PL_OWNED &&
                  snapshot_valid && !content_validated,
                  "accept edge bypassed transition-qualified content gate");
            @(negedge clk); validation_accept = 1'b0;
            #1;
            check(content_validated,
                   "matching validation token did not grant PL ownership");
        end
    endtask

    task automatic mark_done;
        begin
            @(negedge clk); pl_done = 1'b1;
            @(posedge clk); #1;
            check(pl_done_accepted && slot_state == DONE && !content_validated,
                  "PL done did not enter DONE");
            @(negedge clk); pl_done = 1'b0;
        end
    endtask

    task automatic release_done;
        begin
            repeat (2) begin
                @(posedge clk); #1;
                check(slot_state == DONE, "DONE escaped without PS release");
            end
            @(negedge clk); ps_release = 1'b1;
            @(posedge clk); #1;
            check(ps_release_accepted && slot_state == FREE,
                  "PS release did not return DONE to FREE");
            @(negedge clk); ps_release = 1'b0;
        end
    endtask

    task automatic finish_and_release;
        begin
            mark_done();
            release_done();
        end
    endtask

    task automatic prepare_owned(
        input [31:0] incarnation,
        input [63:0] commit_seq,
        input [31:0] base
    );
        begin
            begin_slot(incarnation);
            write_full_descriptor(base);
            commit_full(commit_seq);
            wait_and_accept_snapshot();
        end
    endtask

    // Four-state adversarial response cases.  The response bus is meaningful
    // only with a known response strobe, but once a response is attempted every
    // tuple member must be exactly known and equal to the immutable request.
    task automatic expect_unknown_response_rejected(
        input integer fault_kind,
        input [31:0] incarnation,
        input [63:0] commit_seq,
        input [31:0] base
    );
        begin
            clean_reset();
            begin_slot(incarnation);
            write_full_descriptor(base);
            commit_full(commit_seq);
            wait_for_validation_request();
            @(negedge clk);
            echo_current_validation_token();
            validation_accept = 1'b1;
            validation_reject = 1'b0;
            case (fault_kind)
                0: validation_response_incarnation = {32{1'bx}};
                1: validation_response_commit_sequence = {64{1'bz}};
                2: validation_response_reset_generation = {32{1'bx}};
                3: validation_response_descriptor_crc32c_copy = {32{1'bz}};
                4: begin
                    validation_accept = 1'bx;
                    validation_reject = 1'b0;
                end
                5: begin
                    validation_accept = 1'b0;
                    validation_reject = 1'bz;
                end
                default: begin
                    validation_accept = 1'bx;
                    validation_reject = 1'bx;
                end
            endcase
            #1;
            check(content_validated === 1'b0,
                  "X/Z validation response caused transient content authorization");
            @(posedge clk); #1;
            check((slot_state === DONE) &&
                  (error_code === ERR_VALIDATION_TOKEN) &&
                  (validation_accepted === 1'b0) &&
                  (snapshot_valid === 1'b0) &&
                  (content_validated === 1'b0),
                  "X/Z validation response was not rejected fail-closed");
            @(negedge clk);
            validation_accept = 1'b0;
            validation_reject = 1'b0;
        end
    endtask

    initial begin
        // Exact default ABI: 384-byte descriptor, 64-bit sequence and no tail.
        clean_reset();
        begin_slot(32'h0001_0001);
        write_full_descriptor(32'h1100_0000);
        commit_full(64'h0000_0001_0000_0011);
        check(!content_validated && !snapshot_valid,
              "run became permitted before validation");
        snapshot_rd_addr = 0; #1;
        check(snapshot_rd_data == 0,
              "partially copied snapshot became readable");
        wait_for_validation_request();
        check(snapshot_word_count == 96 &&
              snapshot_commit_sequence == 64'h0000_0001_0000_0011 &&
              snapshot_descriptor_crc32c_copy ==
                  (32'h0001_0001 ^ CRC_SALT) &&
              validation_request_descriptor_crc32c_copy ==
                  snapshot_descriptor_crc32c_copy,
              "default ABI width/count mismatch");
        snapshot_rd_addr = 0; #1;
        check(snapshot_rd_data == 32'h1100_0000, "snapshot word 0 mismatch");
        snapshot_rd_addr = 95; #1;
        check(snapshot_rd_data == 32'h1100_005f, "snapshot word 95 mismatch");
        snapshot_rd_addr = 96; #1;
        check(snapshot_rd_data == 0, "snapshot tail address leaked stale data");
        wait_and_accept_snapshot();
        finish_and_release();
        snapshot_rd_addr = 0; #1;
        check(snapshot_rd_data == 0, "released snapshot remained readable");

        // Shorter-than-96 descriptor is always rejected and cannot expose tail.
        clean_reset();
        begin_slot(32'h0002_0001);
        write_prefix(32'h2200_0000, 95);
        @(negedge clk);
        ps_commit_sequence = 64'h0000_0002_0000_0021;
        ps_expected_words = 95;
        ps_commit = 1'b1;
        @(posedge clk); #1;
        check(slot_state == DONE && error_code == ERR_TORN_COMMIT &&
              !snapshot_validate_request && !content_validated,
              "short descriptor was not rejected fail-closed");
        snapshot_rd_addr = 95; #1;
        check(snapshot_rd_data == 0, "rejected short descriptor leaked stale tail");
        @(negedge clk); ps_commit = 1'b0;

        // Late response from an old pre-reset validator request must not match
        // a new descriptor, even if it arrives exactly at the new request.
        clean_reset();
        begin_slot(32'h0003_0001);
        write_full_descriptor(32'h3300_0000);
        commit_full(64'h0000_0003_0000_0031);
        wait_for_validation_request();
        saved_incarnation = validation_request_incarnation;
        saved_sequence = validation_request_commit_sequence;
        saved_generation = validation_request_reset_generation;
        saved_crc32c_copy = validation_request_descriptor_crc32c_copy;
        @(negedge clk);
        reset_n = 1'b0;
        reset_generation = reset_generation + 1'b1;
        reset_generation_fresh = 1'b1;
        repeat (2) @(posedge clk);
        @(negedge clk); reset_n = 1'b1;
        @(posedge clk); #1;
        begin_slot(32'h0003_0002);
        write_full_descriptor(32'h33ff_0000);
        commit_full(64'h0000_0003_0000_0032);
        wait_for_validation_request();
        @(negedge clk);
        validation_response_incarnation = saved_incarnation;
        validation_response_commit_sequence = saved_sequence;
        validation_response_reset_generation = saved_generation;
        validation_response_descriptor_crc32c_copy = saved_crc32c_copy;
        validation_accept = 1'b1;
        #1;
        check(!content_validated,
              "late validator token caused transient content validation");
        @(posedge clk); #1;
        check(slot_state == DONE && error_code == ERR_VALIDATION_TOKEN &&
              !validation_accepted && !snapshot_valid && !content_validated,
              "late pre-reset validator response authorized new snapshot");
        @(negedge clk); validation_accept = 1'b0;

        // Reusing the old reset generation after async reset remains invalid.
        clean_reset();
        begin_slot(32'h0004_0001);
        @(negedge clk);
        reset_n = 1'b0;
        reset_generation_fresh = 1'b0;
        repeat (2) @(posedge clk);
        @(negedge clk); reset_n = 1'b1;
        @(posedge clk); #1;
        @(negedge clk); ps_begin = 1'b1;
        @(posedge clk); #1;
        check(slot_state == FREE && error_code == ERR_RESET_GENERATION &&
              !content_validated,
              "old reset generation was accepted after async reset");
        @(negedge clk); ps_begin = 1'b0;

        // Body mutation concurrent with matching validation is rejected before
        // it can produce a run authorization pulse.
        clean_reset();
        begin_slot(32'h0005_0001);
        write_full_descriptor(32'h5500_0000);
        commit_full(64'h0000_0005_0000_0051);
        wait_for_validation_request();
        @(negedge clk);
        echo_current_validation_token();
        validation_accept = 1'b1;
        ps_write_valid = 1'b1;
        ps_write_addr = 0;
        ps_write_data = 32'hdead_beef;
        #1;
        check(!snapshot_validate_request && !content_validated,
              "body mutation exposed validation/run combinationally");
        @(posedge clk); #1;
        check(slot_state == DONE && error_code == ERR_WRITE_LOCKED &&
              !validation_accepted && !content_validated,
              "body mutation concurrent with validation was accepted");
        @(negedge clk);
        validation_accept = 1'b0;
        ps_write_valid = 1'b0;

        // A torn overwrite of the publication-side CRC copy during the private
        // snapshot copy is detected before a validation request can exist.
        clean_reset();
        begin_slot(32'h0005_1001);
        write_full_descriptor(32'h5510_0000);
        commit_full(64'h0000_0005_0000_1051);
        repeat (8) @(posedge clk);
        @(negedge clk);
        ps_descriptor_crc32c_copy = ps_descriptor_crc32c_copy ^ 32'h0000_0001;
        #1;
        check(!snapshot_validate_request && !content_validated,
              "torn CRC-copy overwrite exposed validation/run");
        @(posedge clk); #1;
        check(slot_state == DONE && error_code == ERR_PUBLICATION_MUTATED &&
              !validation_accepted && !content_validated,
              "torn CRC-copy overwrite was not rejected fail-closed");

        // Case equality must not accept X===X in live and snapshotted metadata.
        // An unknown publication CRC copy may reach COMMITTED on the commit
        // edge, but it is rejected before copy/validation can authorize it.
        clean_reset();
        begin_slot(32'h0005_2001);
        write_full_descriptor(32'h5520_0000);
        ps_descriptor_crc32c_copy = {32{1'bx}};
        commit_full(64'h0000_0005_0000_2051);
        check((snapshot_validate_request === 1'b0) &&
              (content_validated === 1'b0),
              "unknown publication tuple exposed validation request");
        @(posedge clk); #1;
        check((slot_state === DONE) &&
              (error_code === ERR_PUBLICATION_MUTATED) &&
              (snapshot_validate_request === 1'b0) &&
              (content_validated === 1'b0),
              "unknown publication tuple was not rejected fail-closed");

        // Published metadata mutation has the same immediate gate.
        clean_reset();
        begin_slot(32'h0006_0001);
        write_full_descriptor(32'h6600_0000);
        commit_full(64'h0000_0006_0000_0061);
        wait_for_validation_request();
        @(negedge clk);
        echo_current_validation_token();
        ps_commit_sequence = 64'h0000_0006_ffff_ffff;
        validation_accept = 1'b1;
        #1;
        check(!snapshot_validate_request && !content_validated,
              "metadata mutation exposed validation/run combinationally");
        @(posedge clk); #1;
        check(slot_state == DONE && error_code == ERR_PUBLICATION_MUTATED &&
              !validation_accepted && !content_validated,
              "metadata mutation concurrent with validation was accepted");
        @(negedge clk); validation_accept = 1'b0;

        // The response tuple includes the snapshotted control CRC copy.  A
        // validator response with otherwise current identity but stale/mixed
        // CRC-copy metadata cannot authorize content.
        clean_reset();
        begin_slot(32'h0006_1001);
        write_full_descriptor(32'h6610_0000);
        commit_full(64'h0000_0006_0000_1061);
        wait_for_validation_request();
        @(negedge clk);
        echo_current_validation_token();
        validation_response_descriptor_crc32c_copy =
            validation_request_descriptor_crc32c_copy ^ 32'h0000_0001;
        validation_accept = 1'b1;
        #1;
        check(!content_validated,
              "mismatched CRC-copy response caused transient authorization");
        @(posedge clk); #1;
        check(slot_state == DONE && error_code == ERR_VALIDATION_TOKEN &&
              !validation_accepted && !snapshot_valid &&
              !content_validated,
              "mismatched CRC-copy response authorized snapshot");
        @(negedge clk); validation_accept = 1'b0;

        // X/Z in every full-tuple component, plus unknown accept/reject
        // controls, is terminal.  The strict check task also guarantees that
        // an X result cannot accidentally count as a passing assertion.
        expect_unknown_response_rejected(
            0, 32'h0006_2001, 64'h0000_0006_0000_2061, 32'h6620_0000);
        expect_unknown_response_rejected(
            1, 32'h0006_2002, 64'h0000_0006_0000_2062, 32'h6630_0000);
        expect_unknown_response_rejected(
            2, 32'h0006_2003, 64'h0000_0006_0000_2063, 32'h6640_0000);
        expect_unknown_response_rejected(
            3, 32'h0006_2004, 64'h0000_0006_0000_2064, 32'h6650_0000);
        expect_unknown_response_rejected(
            4, 32'h0006_2005, 64'h0000_0006_0000_2065, 32'h6660_0000);
        expect_unknown_response_rejected(
            5, 32'h0006_2006, 64'h0000_0006_0000_2066, 32'h6670_0000);

        // Model the content validator's stored-descriptor-CRC versus control-
        // copy mismatch boundary.  Word 3 contains bytes 12..15 of the exact
        // 384-byte descriptor; the slot hands the independent control copy to
        // the validator, whose matching-tuple reject is terminal.
        clean_reset();
        begin_slot(32'h0007_0001);
        write_full_descriptor(32'h7700_0000);
        write_word(7'd3, 32'h1111_2222);
        ps_descriptor_crc32c_copy = 32'h3333_4444;
        commit_full(64'h0000_0007_0000_0071);
        wait_for_validation_request();
        snapshot_rd_addr = 7'd3; #1;
        check(snapshot_rd_data == 32'h1111_2222 &&
              validation_request_descriptor_crc32c_copy == 32'h3333_4444,
              "stored CRC/control copy mismatch was not handed off exactly");
        @(negedge clk);
        echo_current_validation_token();
        validation_reject = 1'b1;
        @(posedge clk); #1;
        check(slot_state == DONE && error_code == ERR_VALIDATION_REJECTED &&
              !snapshot_valid && !content_validated,
              "matching validator reject did not terminate safely");
        @(negedge clk); validation_reject = 1'b0;

        // Explicit A->B->A: after two completed requests an old A incarnation
        // is rejected before publication, and its delayed validator accept
        // cannot authorize anything in FREE.
        clean_reset();
        prepare_owned(32'h0008_0001, 64'h0000_0008_0000_0081,
                      32'h8800_0000);
        stale_a_incarnation = saved_incarnation;
        stale_a_sequence = saved_sequence;
        stale_a_generation = saved_generation;
        stale_a_crc32c_copy = saved_crc32c_copy;
        finish_and_release();
        prepare_owned(32'h0008_0002, 64'h0000_0008_0000_0082,
                      32'h8810_0000);
        finish_and_release();
        @(negedge clk);
        ps_incarnation = 32'h0008_0001;
        ps_begin = 1'b1;
        @(posedge clk); #1;
        check(slot_state == FREE && error_code == ERR_NONMONOTONIC_IDENTITY &&
              !ps_begin_accepted && !content_validated,
              "A-B-A incarnation reuse reached descriptor publication");
        @(negedge clk);
        ps_begin = 1'b0;
        validation_response_incarnation = stale_a_incarnation;
        validation_response_commit_sequence = stale_a_sequence;
        validation_response_reset_generation = stale_a_generation;
        validation_response_descriptor_crc32c_copy = stale_a_crc32c_copy;
        validation_accept = 1'b1;
        @(posedge clk); #1;
        check(slot_state == FREE && !validation_accepted && !snapshot_valid &&
              !content_validated,
              "stale A validator accept authorized after A-B-A attempt");
        @(negedge clk); validation_accept = 1'b0;

        // Even if software republishes body A under the next legal monotonic
        // identity C with the same CRC copy, delayed token A still cannot
        // validate that snapshot because the rest of the tuple is stale.
        begin_slot(32'h0008_0003);
        write_full_descriptor(32'h8800_0000);
        ps_descriptor_crc32c_copy = stale_a_crc32c_copy;
        commit_full(64'h0000_0008_0000_0083);
        wait_for_validation_request();
        check(validation_request_descriptor_crc32c_copy == stale_a_crc32c_copy,
              "republished body A did not preserve test CRC-copy identity");
        @(negedge clk);
        validation_response_incarnation = stale_a_incarnation;
        validation_response_commit_sequence = stale_a_sequence;
        validation_response_reset_generation = stale_a_generation;
        validation_response_descriptor_crc32c_copy = stale_a_crc32c_copy;
        validation_accept = 1'b1;
        @(posedge clk); #1;
        check(slot_state == DONE && error_code == ERR_VALIDATION_TOKEN &&
              !validation_accepted && !snapshot_valid && !content_validated,
              "stale token A authorized republished body A after B");
        @(negedge clk); validation_accept = 1'b0;

        // 64-bit sequence reaches MAX without wrap. A higher incarnation may
        // begin, but a wrapped sequence is rejected at commit.
        clean_reset();
        prepare_owned(32'h0009_0001, 64'hffff_ffff_ffff_fffe,
                      32'h9900_0000);
        finish_and_release();
        prepare_owned(32'h0009_0002, 64'hffff_ffff_ffff_ffff,
                      32'h9910_0000);
        finish_and_release();
        begin_slot(32'h0009_0003);
        write_full_descriptor(32'h9920_0000);
        @(negedge clk);
        ps_commit_sequence = 64'h0000_0000_0000_0001;
        ps_expected_words = MAX_WORDS;
        ps_commit = 1'b1;
        @(posedge clk); #1;
        check(slot_state == DONE && error_code == ERR_NONMONOTONIC_IDENTITY &&
              !ps_commit_accepted && !content_validated,
              "commit sequence wrapped after exhaustion");
        @(negedge clk); ps_commit = 1'b0;

        // Incarnation has the same no-wrap rule at begin.
        clean_reset();
        prepare_owned(32'hffff_fffe, 64'h0000_0000_0000_0001,
                      32'h9a00_0000);
        finish_and_release();
        prepare_owned(32'hffff_ffff, 64'h0000_0000_0000_0002,
                      32'h9a10_0000);
        finish_and_release();
        @(negedge clk);
        ps_incarnation = 32'h0000_0001;
        ps_begin = 1'b1;
        @(posedge clk); #1;
        check(slot_state == FREE && error_code == ERR_NONMONOTONIC_IDENTITY &&
              !ps_begin_accepted && !content_validated,
              "incarnation wrapped after exhaustion");
        @(negedge clk); ps_begin = 1'b0;

        // A fresh reset generation explicitly restarts both monotonic domains.
        clean_reset();
        prepare_owned(32'h0000_0001, 64'h0000_0000_0000_0001,
                      32'h9b00_0000);
        finish_and_release();

        // Conflicting transition owners remain fail-closed.
        clean_reset();
        @(negedge clk);
        ps_begin = 1'b1;
        ps_commit = 1'b1;
        ps_incarnation = 32'h0009_0001;
        ps_commit_sequence = 64'h91;
        ps_expected_words = MAX_WORDS;
        @(posedge clk); #1;
        check(slot_state == FREE && error_code == ERR_MULTIPLE_TRANSITIONS &&
              !content_validated,
              "double-owner transition was arbitrated");
        @(negedge clk); ps_begin = 1'b0; ps_commit = 1'b0;

        // Async reset is authoritative in every FSM state. Each clean_reset
        // also verifies invalid-until-new-generation state before next begin.
        clean_reset();                                                  // FREE
        begin_slot(32'h000a_0001); clean_reset();                       // PS_WRITING
        begin_slot(32'h000a_1001);
        write_full_descriptor(32'haa10_0000);
        commit_full(64'h0000_000a_0000_00a1);
        check(slot_state == COMMITTED, "failed to reach COMMITTED reset case");
        clean_reset();                                                  // COMMITTED
        prepare_owned(32'h000a_2001, 64'h0000_000a_0000_00a2,
                      32'haa20_0000);
        clean_reset();                                                  // PL_OWNED
        prepare_owned(32'h000a_3001, 64'h0000_000a_0000_00a3,
                      32'haa30_0000);
        mark_done();
        clean_reset();                                                  // DONE

        // DONE -> FREE is owned exclusively by PS release.
        prepare_owned(32'h000b_0001, 64'h0000_000b_0000_00b1,
                      32'hbb00_0000);
        mark_done();
        @(negedge clk); ps_begin = 1'b1;
        @(posedge clk); #1;
        check(slot_state == DONE && request_rejected,
              "DONE accepted begin instead of waiting for release");
        @(negedge clk); ps_begin = 1'b0;
        release_done();

        if (errors == 0)
            $display("AFE_SUBMISSION_SLOT_SIM_PASS cycles=%0d", monitor_cycles);
        else
            $display("AFE_SUBMISSION_SLOT_SIM_FAIL errors=%0d cycles=%0d",
                     errors, monitor_cycles);
        $finish;
    end

endmodule
