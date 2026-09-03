`timescale 1ns / 1ps

module tb_afe_descriptor_crc32c_validator;
    localparam logic [7:0] STATUS_VALID         = 8'h02;
    localparam logic [7:0] STATUS_LENGTH_ERROR = 8'he1;
    localparam logic [7:0] STATUS_CRC_ERROR    = 8'he2;
    localparam logic [7:0] STATUS_PROTOCOL     = 8'he3;
    localparam logic [7:0] STATUS_COPY_MISMATCH = 8'he4;

    logic clk = 1'b0;
    logic reset_n = 1'b0;

    logic primitive_clear = 1'b0;
    logic primitive_valid = 1'b0;
    logic [7:0] primitive_byte = 8'd0;
    logic primitive_final = 1'b0;
    wire [31:0] primitive_state;
    wire [31:0] primitive_running_crc;
    wire primitive_final_valid;
    wire [31:0] primitive_final_crc;

    logic validator_start = 1'b0;
    logic [31:0] descriptor_crc_copy = 32'd0;
    logic validator_valid = 1'b0;
    logic [7:0] validator_byte = 8'd0;
    logic validator_last = 1'b0;
    wire validator_ready;
    wire result_valid;
    wire [7:0] validation_status;
    wire validation_pass;
    wire [31:0] stored_crc;
    wire [31:0] computed_crc;
    wire [8:0] accepted_count;

    logic [7:0] vector_bytes [0:767];
    logic [7:0] saved_vector_byte;
    logic [7:0] saved_crc_byte;
    integer errors = 0;
    integer checks = 0;
    integer index;

    always #5 clk = ~clk;

    afe_crc32c_byte_stream primitive_dut (
        .clk(clk),
        .reset_n(reset_n),
        .clear_i(primitive_clear),
        .byte_valid_i(primitive_valid),
        .byte_i(primitive_byte),
        .final_i(primitive_final),
        .crc_state_o(primitive_state),
        .crc32c_o(primitive_running_crc),
        .final_valid_o(primitive_final_valid),
        .final_crc32c_o(primitive_final_crc)
    );

    afe_descriptor_crc32c_validator validator_dut (
        .clk(clk),
        .reset_n(reset_n),
        .start_i(validator_start),
        .descriptor_crc32c_copy_i(descriptor_crc_copy),
        .byte_valid_i(validator_valid),
        .byte_i(validator_byte),
        .byte_last_i(validator_last),
        .byte_ready_o(validator_ready),
        .result_valid_o(result_valid),
        .validation_status_o(validation_status),
        .validation_pass_o(validation_pass),
        .stored_crc32c_o(stored_crc),
        .computed_crc32c_o(computed_crc),
        .accepted_byte_count_o(accepted_count)
    );

    task automatic check(input logic condition, input string message);
        begin
            checks = checks + 1;
            if (condition !== 1'b1) begin
                $display("ERROR %s t=%0t", message, $time);
                errors = errors + 1;
            end
        end
    endtask

    task automatic pulse_validator_start;
        begin
            @(negedge clk);
            validator_start = 1'b1;
            @(posedge clk); #1;
            validator_start = 1'b0;
            check(validator_ready, "validator did not enter RECEIVE");
            check(!validation_pass, "start exposed stale validation pass");
        end
    endtask

    task automatic send_descriptor(
        input integer base,
        input integer length,
        input integer last_index
    );
        integer byte_index;
        begin
            pulse_validator_start();
            for (byte_index = 0; byte_index < length; byte_index = byte_index + 1) begin
                @(negedge clk);
                validator_valid = 1'b1;
                validator_byte = vector_bytes[base + byte_index];
                validator_last = (byte_index == last_index);
                @(posedge clk); #1;
                if (byte_index < 383 && byte_index != last_index)
                    check(validator_ready, "ready dropped before terminal byte");
            end
            @(negedge clk);
            validator_valid = 1'b0;
            validator_last = 1'b0;
            validator_byte = 8'd0;
        end
    endtask

    task automatic wait_result;
        integer cycles;
        begin
            cycles = 0;
            while ((result_valid !== 1'b1) && cycles < 8) begin
                @(posedge clk); #1;
                cycles = cycles + 1;
            end
            check(result_valid, "validator result timeout");
        end
    endtask

    task automatic check_valid_result(
        input logic [31:0] expected_crc,
        input string vector_name
    );
        begin
            wait_result();
            check(validation_status == STATUS_VALID,
                  {vector_name, " did not return STATUS_VALID"});
            check(validation_pass,
                  {vector_name, " did not return validation pass"});
            check(stored_crc == expected_crc,
                  {vector_name, " stored CRC endian mismatch"});
            check(computed_crc == expected_crc,
                  {vector_name, " computed CRC mismatch"});
            check(accepted_count == 9'd384,
                  {vector_name, " accepted byte count mismatch"});
        end
    endtask

    task automatic test_known_check_value;
        reg [7:0] known [0:8];
        integer known_index;
        begin
            known[0] = "1"; known[1] = "2"; known[2] = "3";
            known[3] = "4"; known[4] = "5"; known[5] = "6";
            known[6] = "7"; known[7] = "8"; known[8] = "9";
            @(negedge clk);
            primitive_clear = 1'b1;
            @(posedge clk); #1;
            primitive_clear = 1'b0;
            for (known_index = 0; known_index < 9; known_index = known_index + 1) begin
                @(negedge clk);
                primitive_valid = 1'b1;
                primitive_byte = known[known_index];
                primitive_final = (known_index == 8);
                @(posedge clk); #1;
            end
            check(primitive_final_valid, "known-vector final_valid missing");
            check(primitive_final_crc == 32'he306_9283,
                  "CRC32C check value for 123456789 mismatch");
            @(negedge clk);
            primitive_valid = 1'b0;
            primitive_final = 1'b0;
        end
    endtask

    initial begin
        $readmemh("afe_descriptor_crc32c_vectors.hex", vector_bytes);

        repeat (4) @(posedge clk);
        @(negedge clk);
        reset_n = 1'b1;
        @(posedge clk); #1;

        check(!validator_ready && !result_valid && !validation_pass,
              "reset was not fail-closed");
        test_known_check_value();

        descriptor_crc_copy = 32'h3d61_6c09;
        send_descriptor(0, 384, 383);
        check_valid_result(32'h3d61_6c09, "abi_structural");
        @(posedge clk); #1;
        check(!result_valid && !validation_pass,
              "validation result/pass was sticky beyond one cycle");

        descriptor_crc_copy = 32'h36c2_6c63;
        send_descriptor(384, 384, 383);
        check_valid_result(32'h36c2_6c63, "crc_only_patterned");

        // Any covered-payload mutation must fail closed.
        vector_bytes[384 + 200] = vector_bytes[384 + 200] ^ 8'h01;
        descriptor_crc_copy = 32'h36c2_6c63;
        send_descriptor(384, 384, 383);
        wait_result();
        check(validation_status == STATUS_CRC_ERROR,
              "payload mutation did not produce CRC error");
        check(!validation_pass, "CRC error exposed validation pass");
        check(computed_crc != stored_crc, "CRC mismatch was not observable");
        vector_bytes[384 + 200] = vector_bytes[384 + 200] ^ 8'h01;

        // CRC bytes are excluded from coverage but are still the comparison
        // value, so mutating only the stored field changes no computed CRC.
        vector_bytes[12] = vector_bytes[12] ^ 8'h80;
        descriptor_crc_copy = 32'h3d61_6c09;
        send_descriptor(0, 384, 383);
        wait_result();
        check(validation_status == STATUS_CRC_ERROR,
              "stored-CRC mutation did not fail");
        check(!validation_pass, "stored-CRC mutation exposed validation pass");
        check(computed_crc == 32'h3d61_6c09,
              "CRC field was not zeroed during coverage");
        vector_bytes[12] = vector_bytes[12] ^ 8'h80;

        // A PS-provided CRC copy is only an independent equality input.  It
        // cannot override the CRC computed from the 384 descriptor bytes.
        descriptor_crc_copy = 32'h3d61_6c08;
        send_descriptor(0, 384, 383);
        wait_result();
        check(validation_status == STATUS_COPY_MISMATCH,
              "submission-control CRC copy mismatch was accepted");
        check(!validation_pass, "CRC copy mismatch exposed validation pass");
        check(computed_crc == stored_crc,
              "copy mismatch incorrectly changed content CRC result");

        // PL2-X-FAILCLOSED: under 4-state simulation neither mutually tainted
        // comparisons nor a tainted control copy may fall through to PASS.
        // The old `!=`/else chain could do exactly that when both comparisons
        // evaluated to X instead of known false.
        saved_vector_byte = vector_bytes[200];
        saved_crc_byte = vector_bytes[12];
        vector_bytes[200] = 8'hxx;
        vector_bytes[12] = 8'hxx;
        descriptor_crc_copy = 32'hxxxx_xxxx;
        send_descriptor(0, 384, 383);
        wait_result();
        check(validation_status == STATUS_CRC_ERROR,
              "X-tainted payload/stored/copy did not reject as CRC error");
        check(validation_pass !== 1'b1,
              "X-tainted payload/stored/copy reached PASS");
        vector_bytes[200] = saved_vector_byte;
        vector_bytes[12] = saved_crc_byte;

        vector_bytes[200] = 8'hzz;
        vector_bytes[12] = 8'hzz;
        descriptor_crc_copy = 32'hzzzz_zzzz;
        send_descriptor(0, 384, 383);
        wait_result();
        check(validation_status == STATUS_CRC_ERROR,
              "Z-tainted payload/stored/copy did not reject as CRC error");
        check(validation_pass !== 1'b1,
              "Z-tainted payload/stored/copy reached PASS");
        vector_bytes[200] = saved_vector_byte;
        vector_bytes[12] = saved_crc_byte;

        // With a clean content CRC, unknown or high-impedance control-copy
        // metadata must still reject through the second exact comparison.
        descriptor_crc_copy = 32'h3d61_xc09;
        send_descriptor(0, 384, 383);
        wait_result();
        check(validation_status == STATUS_COPY_MISMATCH,
              "X-tainted control copy did not produce copy mismatch");
        check(validation_pass !== 1'b1,
              "X-tainted control copy reached PASS");

        descriptor_crc_copy = 32'hzzzz_zzzz;
        send_descriptor(0, 384, 383);
        wait_result();
        check(validation_status == STATUS_COPY_MISMATCH,
              "Z-tainted control copy did not produce copy mismatch");
        check(validation_pass !== 1'b1,
              "Z-tainted control copy reached PASS");

        // Early last: byte count includes the terminal byte and no pass may
        // survive from a prior valid descriptor.
        send_descriptor(0, 100, 99);
        check(result_valid, "early-last error did not complete immediately");
        check(validation_status == STATUS_LENGTH_ERROR,
              "early last did not produce length error");
        check(!validation_pass, "early last exposed validation pass");
        check(accepted_count == 9'd100, "early-last count mismatch");

        // Missing last at byte 383 is also terminal and fail-closed.
        send_descriptor(0, 384, -1);
        check(result_valid, "missing-last error did not complete immediately");
        check(validation_status == STATUS_LENGTH_ERROR,
              "missing last did not produce length error");
        check(!validation_pass, "missing last exposed validation pass");
        check(accepted_count == 9'd384, "missing-last count mismatch");

        // Nested start aborts the partial descriptor and never validates it.
        pulse_validator_start();
        @(negedge clk);
        validator_valid = 1'b1;
        validator_byte = 8'haa;
        @(posedge clk); #1;
        @(negedge clk);
        validator_valid = 1'b0;
        validator_start = 1'b1;
        @(posedge clk); #1;
        validator_start = 1'b0;
        check(result_valid && validation_status == STATUS_PROTOCOL,
              "nested start did not produce protocol error");
        check(!validation_pass, "protocol error exposed validation pass");

        // Recovery after every fail-closed result is explicit and deterministic.
        descriptor_crc_copy = 32'h3d61_6c09;
        send_descriptor(0, 384, 383);
        check_valid_result(32'h3d61_6c09, "restart_after_errors");

        if (errors == 0) begin
            $display("AFE_DESCRIPTOR_CRC32C_SIM_PASS checks=%0d", checks);
            $finish;
        end else begin
            $display("AFE_DESCRIPTOR_CRC32C_SIM_FAIL errors=%0d checks=%0d",
                     errors, checks);
            $fatal(1);
        end
    end
endmodule
