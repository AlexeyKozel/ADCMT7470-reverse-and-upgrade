`timescale 1ns / 1ps

// Exact 384-byte AFE_PL_ABI_V2 acquisition-descriptor CRC prevalidator.
//
// DESIGN PROPOSAL / OFFLINE ONLY.
// The descriptor CRC field is little-endian at byte offsets 12..15 and those
// four bytes are forced to zero for CRC coverage.  validation_pass_o asserts
// only for an exact-length descriptor with two exact known-true CRC matches.
// Unknown/high-impedance simulation values cannot authorize a pass.  This module deliberately
// exposes no run, arm, sink-enable or physical-output signal.
module afe_descriptor_crc32c_validator (
    input  logic        clk,
    input  logic        reset_n,

    input  logic        start_i,
    // Snapshot metadata copied from submission_control.  This is an
    // independent anti-mixup comparison; it is not trusted as content CRC.
    input  logic [31:0] descriptor_crc32c_copy_i,
    input  logic        byte_valid_i,
    input  logic [7:0]  byte_i,
    input  logic        byte_last_i,
    output logic        byte_ready_o,

    output logic        result_valid_o,
    output logic [7:0]  validation_status_o,
    output logic        validation_pass_o,
    output logic [31:0] stored_crc32c_o,
    output logic [31:0] computed_crc32c_o,
    output logic [8:0]  accepted_byte_count_o
);
    localparam logic [1:0] STATE_IDLE     = 2'd0;
    localparam logic [1:0] STATE_RECEIVE  = 2'd1;
    localparam logic [1:0] STATE_WAIT_CRC = 2'd2;

    localparam logic [7:0] STATUS_IDLE         = 8'h00;
    localparam logic [7:0] STATUS_BUSY         = 8'h01;
    localparam logic [7:0] STATUS_VALID        = 8'h02;
    localparam logic [7:0] STATUS_LENGTH_ERROR = 8'he1;
    localparam logic [7:0] STATUS_CRC_ERROR    = 8'he2;
    localparam logic [7:0] STATUS_PROTOCOL     = 8'he3;
    localparam logic [7:0] STATUS_COPY_MISMATCH = 8'he4;

    localparam integer LAST_BYTE_INDEX = 383;

    logic [1:0] state;
    logic       crc_clear;
    logic       crc_byte_valid;
    logic [7:0] crc_byte;
    logic       crc_final;
    logic       crc_final_valid;
    logic [31:0] crc_final_value;
    logic [31:0] unused_crc_state;
    logic [31:0] unused_running_crc;
    logic [31:0] descriptor_crc32c_copy_snapshot;

    assign byte_ready_o = (state == STATE_RECEIVE);
    assign crc_clear = (state == STATE_IDLE) && start_i;
    assign crc_byte_valid = (state == STATE_RECEIVE) && byte_valid_i;
    assign crc_final = crc_byte_valid &&
                       (accepted_byte_count_o == LAST_BYTE_INDEX) &&
                       byte_last_i;
    assign crc_byte = ((accepted_byte_count_o >= 9'd12) &&
                       (accepted_byte_count_o <= 9'd15)) ? 8'd0 : byte_i;

    afe_crc32c_byte_stream crc32c_engine (
        .clk(clk),
        .reset_n(reset_n),
        .clear_i(crc_clear),
        .byte_valid_i(crc_byte_valid),
        .byte_i(crc_byte),
        .final_i(crc_final),
        .crc_state_o(unused_crc_state),
        .crc32c_o(unused_running_crc),
        .final_valid_o(crc_final_valid),
        .final_crc32c_o(crc_final_value)
    );

    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            state                   <= STATE_IDLE;
            result_valid_o          <= 1'b0;
            validation_status_o     <= STATUS_IDLE;
            validation_pass_o       <= 1'b0;
            stored_crc32c_o         <= 32'd0;
            computed_crc32c_o       <= 32'd0;
            accepted_byte_count_o   <= 9'd0;
            descriptor_crc32c_copy_snapshot <= 32'd0;
        end else begin
            result_valid_o <= 1'b0;
            // Acceptance is a one-cycle result-qualified pulse, never sticky
            // authorization that a downstream owner could consume later.
            validation_pass_o <= 1'b0;

            case (state)
                STATE_IDLE: begin
                    if (start_i) begin
                        state                 <= STATE_RECEIVE;
                        validation_status_o   <= STATUS_BUSY;
                        validation_pass_o     <= 1'b0;
                        stored_crc32c_o       <= 32'd0;
                        computed_crc32c_o     <= 32'd0;
                        accepted_byte_count_o <= 9'd0;
                        descriptor_crc32c_copy_snapshot <=
                            descriptor_crc32c_copy_i;
                    end
                end

                STATE_RECEIVE: begin
                    // A nested start is an unambiguous protocol failure.  No
                    // partially accumulated descriptor may survive it.
                    if (start_i) begin
                        state               <= STATE_IDLE;
                        result_valid_o      <= 1'b1;
                        validation_status_o <= STATUS_PROTOCOL;
                        validation_pass_o   <= 1'b0;
                    end else if (byte_valid_i) begin
                        accepted_byte_count_o <= accepted_byte_count_o + 1'b1;

                        case (accepted_byte_count_o)
                            9'd12: stored_crc32c_o[7:0]   <= byte_i;
                            9'd13: stored_crc32c_o[15:8]  <= byte_i;
                            9'd14: stored_crc32c_o[23:16] <= byte_i;
                            9'd15: stored_crc32c_o[31:24] <= byte_i;
                            default: stored_crc32c_o <= stored_crc32c_o;
                        endcase

                        if (byte_last_i &&
                            (accepted_byte_count_o != LAST_BYTE_INDEX)) begin
                            state               <= STATE_IDLE;
                            result_valid_o      <= 1'b1;
                            validation_status_o <= STATUS_LENGTH_ERROR;
                            validation_pass_o   <= 1'b0;
                        end else if (accepted_byte_count_o == LAST_BYTE_INDEX) begin
                            if (byte_last_i) begin
                                state <= STATE_WAIT_CRC;
                            end else begin
                                state               <= STATE_IDLE;
                                result_valid_o      <= 1'b1;
                                validation_status_o <= STATUS_LENGTH_ERROR;
                                validation_pass_o   <= 1'b0;
                            end
                        end
                    end
                end

                STATE_WAIT_CRC: begin
                    if (start_i) begin
                        state               <= STATE_IDLE;
                        result_valid_o      <= 1'b1;
                        validation_status_o <= STATUS_PROTOCOL;
                        validation_pass_o   <= 1'b0;
                    end else if (crc_final_valid) begin
                        state               <= STATE_IDLE;
                        result_valid_o      <= 1'b1;
                        computed_crc32c_o   <= crc_final_value;
                        // Case equality is intentional for fail-closed 4-state
                        // simulation: PASS requires both comparisons to be
                        // exactly known true.  In synthesized 2-state hardware
                        // this reduces to the same bitwise equality contract.
                        if ((crc_final_value === stored_crc32c_o) &&
                            (descriptor_crc32c_copy_snapshot ===
                             stored_crc32c_o)) begin
                            validation_status_o <= STATUS_VALID;
                            validation_pass_o   <= 1'b1;
                        end else if (crc_final_value === stored_crc32c_o) begin
                            validation_status_o <= STATUS_COPY_MISMATCH;
                            validation_pass_o   <= 1'b0;
                        end else begin
                            validation_status_o <= STATUS_CRC_ERROR;
                            validation_pass_o   <= 1'b0;
                        end
                    end
                end

                default: begin
                    state               <= STATE_IDLE;
                    result_valid_o      <= 1'b1;
                    validation_status_o <= STATUS_PROTOCOL;
                    validation_pass_o   <= 1'b0;
                end
            endcase
        end
    end
endmodule
