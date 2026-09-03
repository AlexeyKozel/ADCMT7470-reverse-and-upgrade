#ifndef ADCMT7470_WIRE_CODEC_H
#define ADCMT7470_WIRE_CODEC_H

#include <stddef.h>
#include <stdint.h>

#define ADCMT7470_WIRE_MAX_TRANSITIONS 68u

typedef enum adcmt7470_wire_status {
    ADCMT7470_WIRE_OK = 0,
    ADCMT7470_WIRE_NULL = 1,
    ADCMT7470_WIRE_CAPACITY = 2,
    ADCMT7470_WIRE_COUNT = 3,
    ADCMT7470_WIRE_ORDER = 4,
    ADCMT7470_WIRE_RANGE = 5,
    ADCMT7470_WIRE_FRAMING = 6,
    ADCMT7470_WIRE_PARITY = 7,
    ADCMT7470_WIRE_ARGUMENT = 8
} adcmt7470_wire_status;

typedef struct adcmt7470_transition_vector {
    uint8_t ticks[ADCMT7470_WIRE_MAX_TRANSITIONS];
    size_t count;
} adcmt7470_transition_vector;

/*
 * These decoders accept only the canonical native digital-board schedule:
 * the frame starts and ends idle-high, so the parity-dependent terminal
 * restoration edge is mandatory when needed and forbidden otherwise.
 * More permissive physical-capture clustering belongs outside this codec.
 */

adcmt7470_wire_status adcmt7470_cmdt16_encode(
    uint16_t word, adcmt7470_transition_vector *out);
adcmt7470_wire_status adcmt7470_cmdt16_decode(
    const adcmt7470_transition_vector *in, uint16_t *word);

adcmt7470_wire_status adcmt7470_addt32_encode(
    uint32_t payload, adcmt7470_transition_vector *out);
adcmt7470_wire_status adcmt7470_addt32_decode(
    const adcmt7470_transition_vector *in, uint32_t *payload);

adcmt7470_wire_status adcmt7470_stdt16_encode(
    uint16_t word, adcmt7470_transition_vector *out);
adcmt7470_wire_status adcmt7470_stdt16_decode(
    const adcmt7470_transition_vector *in, uint16_t *word);

/* Short names retained as convenient aliases for callers of the reference API. */
#define adcmt7470_cmdt_encode adcmt7470_cmdt16_encode
#define adcmt7470_cmdt_decode adcmt7470_cmdt16_decode
#define adcmt7470_addt_encode adcmt7470_addt32_encode
#define adcmt7470_addt_decode adcmt7470_addt32_decode
#define adcmt7470_stdt_encode adcmt7470_stdt16_encode
#define adcmt7470_stdt_decode adcmt7470_stdt16_decode

#endif
