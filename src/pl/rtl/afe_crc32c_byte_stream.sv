`timescale 1ns / 1ps

// Byte-stream CRC32C (Castagnoli), reflected representation.
//
// DESIGN PROPOSAL / OFFLINE ONLY.
// This primitive has no physical-output interface and cannot arm execution.
// clear_i establishes the normative initial value.  final_i is sampled only
// together with byte_valid_i and reports the CRC including that byte.
module afe_crc32c_byte_stream (
    input  logic        clk,
    input  logic        reset_n,
    input  logic        clear_i,
    input  logic        byte_valid_i,
    input  logic [7:0]  byte_i,
    input  logic        final_i,

    output logic [31:0] crc_state_o,
    output logic [31:0] crc32c_o,
    output logic        final_valid_o,
    output logic [31:0] final_crc32c_o
);
    localparam logic [31:0] CRC_INITIAL = 32'hffff_ffff;
    localparam logic [31:0] CRC_XOR_OUT = 32'hffff_ffff;
    localparam logic [31:0] POLY_REFLECTED = 32'h82f6_3b78;

    function automatic logic [31:0] update_byte(
        input logic [31:0] current_crc,
        input logic [7:0]  data_byte
    );
        logic [31:0] next_crc;
        integer bit_index;
        begin
            next_crc = current_crc ^ {24'd0, data_byte};
            for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1) begin
                if (next_crc[0])
                    next_crc = (next_crc >> 1) ^ POLY_REFLECTED;
                else
                    next_crc = next_crc >> 1;
            end
            update_byte = next_crc;
        end
    endfunction

    assign crc32c_o = crc_state_o ^ CRC_XOR_OUT;

    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            crc_state_o      <= CRC_INITIAL;
            final_valid_o    <= 1'b0;
            final_crc32c_o   <= 32'd0;
        end else begin
            final_valid_o <= 1'b0;
            if (clear_i) begin
                crc_state_o    <= CRC_INITIAL;
                final_crc32c_o <= 32'd0;
            end else if (byte_valid_i) begin
                crc_state_o <= update_byte(crc_state_o, byte_i);
                if (final_i) begin
                    final_valid_o  <= 1'b1;
                    final_crc32c_o <= update_byte(crc_state_o, byte_i) ^
                                      CRC_XOR_OUT;
                end
            end
        end
    end
endmodule
