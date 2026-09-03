/* Bounded, allocation-free edge receiver for ADCMT7470 wire captures. */
#ifndef ADCMT7470_EDGE_RECEIVER_H
#define ADCMT7470_EDGE_RECEIVER_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define ADCMT7470_EDGE_RECEIVER_MAX_EDGES 68u
#define ADCMT7470_EDGE_RECEIVER_MIN_GAP_HALF_TICKS 3u
#define ADCMT7470_EDGE_RECEIVER_MAX_TOLERANCE_PPM 499999u

typedef enum adcmt7470_edge_line_kind {
    ADCMT7470_EDGE_LINE_CMDT = 0,
    ADCMT7470_EDGE_LINE_ADDT = 1,
    ADCMT7470_EDGE_LINE_STDT = 2
} adcmt7470_edge_line_kind;

typedef enum adcmt7470_edge_receiver_state {
    ADCMT7470_EDGE_RECEIVER_IDLE = 0,
    ADCMT7470_EDGE_RECEIVER_BURST = 1,
    ADCMT7470_EDGE_RECEIVER_COMPLETE = 2,
    ADCMT7470_EDGE_RECEIVER_INVALID = 3
} adcmt7470_edge_receiver_state;

typedef enum adcmt7470_edge_receiver_status {
    ADCMT7470_EDGE_RECEIVER_OK = 0,
    ADCMT7470_EDGE_RECEIVER_NEED_GAP = 1,
    ADCMT7470_EDGE_RECEIVER_INVALID_INPUT = 2,
    ADCMT7470_EDGE_RECEIVER_DECODE_REJECTED = 3
} adcmt7470_edge_receiver_status;

enum {
    ADCMT7470_EDGE_VIOLATION_NONE = 0u,
    ADCMT7470_EDGE_VIOLATION_CONFIG = 1u << 0,
    ADCMT7470_EDGE_VIOLATION_NONMONOTONIC = 1u << 1,
    ADCMT7470_EDGE_VIOLATION_FIRST_LEVEL = 1u << 2,
    ADCMT7470_EDGE_VIOLATION_LEVEL_ALTERNATION = 1u << 3,
    ADCMT7470_EDGE_VIOLATION_TICK_TOLERANCE = 1u << 4,
    ADCMT7470_EDGE_VIOLATION_DUPLICATE_TICK = 1u << 5,
    ADCMT7470_EDGE_VIOLATION_CAPACITY = 1u << 6,
    ADCMT7470_EDGE_VIOLATION_ARITHMETIC = 1u << 7,
    ADCMT7470_EDGE_VIOLATION_FINISH_EARLY = 1u << 8,
    ADCMT7470_EDGE_VIOLATION_CODEC = 1u << 9,
    ADCMT7470_EDGE_VIOLATION_NOT_ARMED = 1u << 10,
    ADCMT7470_EDGE_VIOLATION_PRE_GAP = 1u << 11,
    ADCMT7470_EDGE_VIOLATION_ARM_STATE = 1u << 12
};

typedef struct adcmt7470_edge_receiver_config {
    uint32_t sample_rate_hz;
    uint32_t bit_rate_hz;
    uint32_t tolerance_ppm;
    uint32_t framing_gap_half_ticks;
} adcmt7470_edge_receiver_config;

typedef struct adcmt7470_edge_receiver_result {
    adcmt7470_edge_receiver_state state;
    uint8_t width;
    uint32_t value;
    uint64_t first_sample;
    uint64_t last_sample;
    uint32_t violation_flags;
} adcmt7470_edge_receiver_result;

typedef struct adcmt7470_edge_receiver {
    adcmt7470_edge_receiver_config config;
    adcmt7470_edge_line_kind line_kind;
    adcmt7470_edge_receiver_state state;
    uint64_t first_sample;
    uint64_t last_sample;
    uint64_t idle_since_sample;
    uint64_t ticks[ADCMT7470_EDGE_RECEIVER_MAX_EDGES];
    uint16_t edge_count;
    uint8_t expected_level;
    uint8_t idle_armed;
    uint8_t decoded_width;
    uint32_t decoded_value;
    uint32_t violation_flags;
} adcmt7470_edge_receiver;

adcmt7470_edge_receiver_status adcmt7470_edge_receiver_init(
    adcmt7470_edge_receiver *receiver,
    adcmt7470_edge_line_kind line_kind,
    const adcmt7470_edge_receiver_config *config);

/*
 * Arm the receiver while the native digital-board input is observed idle high.
 * The first accepted falling edge must arrive at least framing_gap_half_ticks
 * later.  The caller, not this API, guarantees that no unreported edge
 * occurred from idle_since_sample until that falling edge.  A falsely claimed
 * older idle_since_sample cannot reveal an omitted edge.  This absolute-
 * polarity receiver boundary does not constrain the polarity-independent
 * differential STDT logical decoder.
 */
adcmt7470_edge_receiver_status adcmt7470_edge_receiver_arm_idle(
    adcmt7470_edge_receiver *receiver,
    uint64_t idle_since_sample);

adcmt7470_edge_receiver_status adcmt7470_edge_receiver_push_edge(
    adcmt7470_edge_receiver *receiver,
    uint64_t sample_index,
    uint8_t post_edge_level);

adcmt7470_edge_receiver_status adcmt7470_edge_receiver_finish(
    adcmt7470_edge_receiver *receiver,
    uint64_t now_sample,
    adcmt7470_edge_receiver_result *result);

#ifdef __cplusplus
}
#endif

#endif
