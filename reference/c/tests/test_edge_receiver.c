#include <stddef.h>
#include <stdint.h>

#include "../adcmt7470_edge_receiver.h"
#include "../adcmt7470_wire_codec.h"

#define CHECK(condition) do { if (!(condition)) return 0; } while (0)

static const adcmt7470_edge_receiver_config config = {
    50000000u, 1500000u, 100000u, 4u
};

static uint64_t rounded_samples(uint64_t half_ticks)
{
    return (half_ticks * UINT64_C(50000000) + UINT64_C(1500000)) /
           UINT64_C(3000000);
}

static int arm_before_first(adcmt7470_edge_receiver *receiver, uint64_t first_sample)
{
    uint64_t gap_samples = rounded_samples(config.framing_gap_half_ticks);
    if (first_sample < gap_samples) return 0;
    return adcmt7470_edge_receiver_arm_idle(receiver, first_sample - gap_samples) ==
           ADCMT7470_EDGE_RECEIVER_OK;
}

static int receive_vector(adcmt7470_edge_line_kind line,
                          const adcmt7470_transition_vector *vector,
                          uint8_t width, uint32_t expected)
{
    adcmt7470_edge_receiver receiver;
    adcmt7470_edge_receiver_result result;
    uint64_t first_tick;
    uint64_t first_sample;
    size_t i;

    CHECK(adcmt7470_edge_receiver_init(&receiver, line, &config) ==
          ADCMT7470_EDGE_RECEIVER_OK);
    first_tick = vector->ticks[0];
    first_sample = UINT64_C(1000000) + rounded_samples(first_tick);
    CHECK(adcmt7470_edge_receiver_arm_idle(
              &receiver, first_sample - rounded_samples(
                  config.framing_gap_half_ticks + 5u)) == ADCMT7470_EDGE_RECEIVER_OK);
    for (i = 0u; i < vector->count; ++i) {
        uint64_t delta = (uint64_t)vector->ticks[i] - first_tick;
        uint8_t level = (uint8_t)(i & 1u);
        CHECK(adcmt7470_edge_receiver_push_edge(
                  &receiver, first_sample + rounded_samples(delta), level) ==
              ADCMT7470_EDGE_RECEIVER_OK);
    }
    CHECK(adcmt7470_edge_receiver_finish(
              &receiver, receiver.last_sample + rounded_samples(config.framing_gap_half_ticks),
              &result) == ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(result.state == ADCMT7470_EDGE_RECEIVER_COMPLETE);
    CHECK(result.width == width && result.value == expected);
    CHECK(result.first_sample == first_sample && result.last_sample == receiver.last_sample);
    CHECK(result.violation_flags == ADCMT7470_EDGE_VIOLATION_NONE);
    return 1;
}

static int accepts_all_lines(void)
{
    adcmt7470_transition_vector vector;
    CHECK(adcmt7470_cmdt16_encode(0x36C4u, &vector) == ADCMT7470_WIRE_OK);
    CHECK(receive_vector(ADCMT7470_EDGE_LINE_CMDT, &vector, 16u, 0x36C4u));
    CHECK(adcmt7470_addt32_encode(UINT32_C(0x493F701E), &vector) == ADCMT7470_WIRE_OK);
    CHECK(receive_vector(ADCMT7470_EDGE_LINE_ADDT, &vector, 32u, UINT32_C(0x493F701E)));
    CHECK(adcmt7470_stdt16_encode(0x8003u, &vector) == ADCMT7470_WIRE_OK);
    CHECK(receive_vector(ADCMT7470_EDGE_LINE_STDT, &vector, 16u, 0x8003u));
    return 1;
}

static int rejects_bad_edges(void)
{
    adcmt7470_edge_receiver receiver;
    adcmt7470_edge_receiver_result result;
    adcmt7470_edge_receiver_config strict = config;

    strict.framing_gap_half_ticks =
        ADCMT7470_EDGE_RECEIVER_MIN_GAP_HALF_TICKS - 1u;
    CHECK(adcmt7470_edge_receiver_init(&receiver, ADCMT7470_EDGE_LINE_CMDT, &strict) ==
          ADCMT7470_EDGE_RECEIVER_INVALID_INPUT);
    CHECK((receiver.violation_flags & ADCMT7470_EDGE_VIOLATION_CONFIG) != 0u);
    strict = config;
    strict.tolerance_ppm = ADCMT7470_EDGE_RECEIVER_MAX_TOLERANCE_PPM + 1u;
    CHECK(adcmt7470_edge_receiver_init(&receiver, ADCMT7470_EDGE_LINE_CMDT, &strict) ==
          ADCMT7470_EDGE_RECEIVER_INVALID_INPUT);
    CHECK((receiver.violation_flags & ADCMT7470_EDGE_VIOLATION_CONFIG) != 0u);
    strict = config;

    CHECK(adcmt7470_edge_receiver_init(&receiver, ADCMT7470_EDGE_LINE_CMDT, &config) ==
          ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(arm_before_first(&receiver, 1000u));
    CHECK(adcmt7470_edge_receiver_push_edge(&receiver, 1000u, 1u) ==
          ADCMT7470_EDGE_RECEIVER_INVALID_INPUT);
    CHECK((receiver.violation_flags & ADCMT7470_EDGE_VIOLATION_FIRST_LEVEL) != 0u);

    CHECK(adcmt7470_edge_receiver_init(&receiver, ADCMT7470_EDGE_LINE_CMDT, &config) ==
          ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(arm_before_first(&receiver, 1000u));
    CHECK(adcmt7470_edge_receiver_push_edge(&receiver, 1000u, 0u) == ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(adcmt7470_edge_receiver_push_edge(&receiver, 1000u, 1u) ==
          ADCMT7470_EDGE_RECEIVER_INVALID_INPUT);
    CHECK((receiver.violation_flags & ADCMT7470_EDGE_VIOLATION_NONMONOTONIC) != 0u);

    CHECK(adcmt7470_edge_receiver_init(&receiver, ADCMT7470_EDGE_LINE_CMDT, &config) ==
          ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(arm_before_first(&receiver, 1000u));
    CHECK(adcmt7470_edge_receiver_push_edge(&receiver, 1000u, 0u) == ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(adcmt7470_edge_receiver_push_edge(&receiver, 1017u, 1u) == ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(adcmt7470_edge_receiver_push_edge(&receiver, 1033u, 1u) ==
          ADCMT7470_EDGE_RECEIVER_INVALID_INPUT);
    CHECK((receiver.violation_flags & ADCMT7470_EDGE_VIOLATION_LEVEL_ALTERNATION) != 0u);

    strict.tolerance_ppm = 100000u;
    CHECK(adcmt7470_edge_receiver_init(&receiver, ADCMT7470_EDGE_LINE_CMDT, &strict) ==
          ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(arm_before_first(&receiver, 1000u));
    CHECK(adcmt7470_edge_receiver_push_edge(&receiver, 1000u, 0u) == ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(adcmt7470_edge_receiver_push_edge(&receiver, 1037u, 1u) ==
          ADCMT7470_EDGE_RECEIVER_INVALID_INPUT);
    CHECK((receiver.violation_flags & ADCMT7470_EDGE_VIOLATION_TICK_TOLERANCE) != 0u);

    CHECK(adcmt7470_edge_receiver_init(&receiver, ADCMT7470_EDGE_LINE_CMDT, &config) ==
          ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(arm_before_first(&receiver, 1000u));
    CHECK(adcmt7470_edge_receiver_push_edge(&receiver, 1000u, 0u) == ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(adcmt7470_edge_receiver_push_edge(&receiver, 1001u, 1u) ==
          ADCMT7470_EDGE_RECEIVER_INVALID_INPUT);
    CHECK((receiver.violation_flags & ADCMT7470_EDGE_VIOLATION_DUPLICATE_TICK) != 0u);

    CHECK(adcmt7470_edge_receiver_init(&receiver, ADCMT7470_EDGE_LINE_CMDT, &config) ==
          ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(arm_before_first(&receiver, 1000u));
    CHECK(adcmt7470_edge_receiver_push_edge(&receiver, 1000u, 0u) == ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(adcmt7470_edge_receiver_finish(&receiver, 1000u, &result) ==
          ADCMT7470_EDGE_RECEIVER_NEED_GAP);
    CHECK((result.violation_flags & ADCMT7470_EDGE_VIOLATION_FINISH_EARLY) != 0u);

    CHECK(adcmt7470_edge_receiver_init(&receiver, ADCMT7470_EDGE_LINE_CMDT, &config) ==
          ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(arm_before_first(&receiver, 1000u));
    CHECK(adcmt7470_edge_receiver_push_edge(&receiver, 1000u, 0u) == ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(adcmt7470_edge_receiver_finish(
              &receiver, 1000u + rounded_samples(config.framing_gap_half_ticks), &result) ==
          ADCMT7470_EDGE_RECEIVER_DECODE_REJECTED);
    CHECK(result.state == ADCMT7470_EDGE_RECEIVER_INVALID && result.width == 0u &&
          result.value == 0u);
    CHECK((result.violation_flags & ADCMT7470_EDGE_VIOLATION_CODEC) != 0u);
    return 1;
}

static int rejects_limits(void)
{
    adcmt7470_edge_receiver receiver;
    adcmt7470_edge_receiver_config overflow_config = {
        1000000000u, 2147483647u, ADCMT7470_EDGE_RECEIVER_MAX_TOLERANCE_PPM,
        4u
    };
    size_t i;

    CHECK(adcmt7470_edge_receiver_init(&receiver, ADCMT7470_EDGE_LINE_CMDT,
                                       &overflow_config) == ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(adcmt7470_edge_receiver_arm_idle(&receiver, 0u) == ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(adcmt7470_edge_receiver_push_edge(&receiver, 1u, 0u) == ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(adcmt7470_edge_receiver_push_edge(&receiver, UINT64_MAX, 1u) ==
          ADCMT7470_EDGE_RECEIVER_INVALID_INPUT);
    CHECK((receiver.violation_flags & ADCMT7470_EDGE_VIOLATION_ARITHMETIC) != 0u);

    CHECK(adcmt7470_edge_receiver_init(&receiver, ADCMT7470_EDGE_LINE_CMDT, &config) ==
          ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(arm_before_first(&receiver, UINT64_C(10000)));
    for (i = 0u; i < ADCMT7470_EDGE_RECEIVER_MAX_EDGES; ++i) {
        CHECK(adcmt7470_edge_receiver_push_edge(&receiver,
                  UINT64_C(10000) + rounded_samples(i), (uint8_t)(i & 1u)) ==
              ADCMT7470_EDGE_RECEIVER_OK);
    }
    CHECK(adcmt7470_edge_receiver_push_edge(
              &receiver, UINT64_C(10000) + rounded_samples(ADCMT7470_EDGE_RECEIVER_MAX_EDGES),
              0u) == ADCMT7470_EDGE_RECEIVER_INVALID_INPUT);
    CHECK((receiver.violation_flags & ADCMT7470_EDGE_VIOLATION_CAPACITY) != 0u);
    return 1;
}

static int rejects_unarmed_and_pre_frame_aliases(void)
{
    adcmt7470_edge_receiver receiver;
    adcmt7470_edge_receiver_result result;
    adcmt7470_transition_vector vector;
    uint64_t idle_since = UINT64_C(2000000);
    uint64_t last_suffix_sample;
    size_t i;

    CHECK(adcmt7470_edge_receiver_init(&receiver, ADCMT7470_EDGE_LINE_CMDT, &config) ==
          ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(adcmt7470_edge_receiver_push_edge(&receiver, UINT64_C(2000067), 0u) ==
          ADCMT7470_EDGE_RECEIVER_INVALID_INPUT);
    CHECK((receiver.violation_flags & ADCMT7470_EDGE_VIOLATION_NOT_ARMED) != 0u);

    CHECK(adcmt7470_edge_receiver_init(&receiver, ADCMT7470_EDGE_LINE_CMDT, &config) ==
          ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(adcmt7470_edge_receiver_arm_idle(&receiver, idle_since) == ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(adcmt7470_edge_receiver_arm_idle(&receiver, idle_since) ==
          ADCMT7470_EDGE_RECEIVER_INVALID_INPUT);
    CHECK((receiver.violation_flags & ADCMT7470_EDGE_VIOLATION_ARM_STATE) != 0u);

    CHECK(adcmt7470_edge_receiver_init(&receiver, ADCMT7470_EDGE_LINE_CMDT, &config) ==
          ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(adcmt7470_edge_receiver_arm_idle(&receiver, idle_since) == ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(adcmt7470_edge_receiver_push_edge(
              &receiver, idle_since + rounded_samples(config.framing_gap_half_ticks), 0u) ==
          ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(adcmt7470_edge_receiver_arm_idle(&receiver, idle_since) ==
          ADCMT7470_EDGE_RECEIVER_INVALID_INPUT);
    CHECK((receiver.violation_flags & ADCMT7470_EDGE_VIOLATION_ARM_STATE) != 0u);

    CHECK(adcmt7470_edge_receiver_init(&receiver, ADCMT7470_EDGE_LINE_CMDT, &config) ==
          ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(adcmt7470_edge_receiver_arm_idle(&receiver, idle_since) == ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(adcmt7470_edge_receiver_push_edge(
              &receiver, idle_since + rounded_samples(2u), 0u) ==
          ADCMT7470_EDGE_RECEIVER_INVALID_INPUT);
    CHECK((receiver.violation_flags & ADCMT7470_EDGE_VIOLATION_PRE_GAP) != 0u);

    CHECK(adcmt7470_edge_receiver_init(&receiver, ADCMT7470_EDGE_LINE_CMDT, &config) ==
          ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(adcmt7470_edge_receiver_arm_idle(&receiver, idle_since) == ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(adcmt7470_edge_receiver_push_edge(
              &receiver,
              idle_since + rounded_samples(config.framing_gap_half_ticks + 1u),
              0u) == ADCMT7470_EDGE_RECEIVER_OK);

    /* Arm after observed tick 1 of a CMDT: omitted 0/1 makes tick 2 too early. */
    CHECK(adcmt7470_cmdt16_encode(0x8000u, &vector) == ADCMT7470_WIRE_OK);
    CHECK(vector.ticks[0] == 0u && vector.ticks[1] == 1u && vector.ticks[2] == 2u);
    CHECK(adcmt7470_edge_receiver_init(&receiver, ADCMT7470_EDGE_LINE_CMDT, &config) ==
          ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(adcmt7470_edge_receiver_arm_idle(
              &receiver, idle_since + rounded_samples(vector.ticks[1])) ==
          ADCMT7470_EDGE_RECEIVER_OK);
    last_suffix_sample = idle_since + rounded_samples(vector.ticks[2]);
    for (i = 2u; i < vector.count; ++i) {
        last_suffix_sample = idle_since + rounded_samples(vector.ticks[i]);
        CHECK(adcmt7470_edge_receiver_push_edge(&receiver, last_suffix_sample,
              (uint8_t)(i & 1u)) == ADCMT7470_EDGE_RECEIVER_INVALID_INPUT);
    }
    CHECK((receiver.violation_flags & ADCMT7470_EDGE_VIOLATION_PRE_GAP) != 0u);
    CHECK(adcmt7470_edge_receiver_finish(
              &receiver, last_suffix_sample + rounded_samples(config.framing_gap_half_ticks),
              &result) == ADCMT7470_EDGE_RECEIVER_INVALID_INPUT);
    CHECK(result.state == ADCMT7470_EDGE_RECEIVER_INVALID);

    CHECK(adcmt7470_edge_receiver_init(&receiver, ADCMT7470_EDGE_LINE_CMDT, &config) ==
          ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(arm_before_first(&receiver, 1000u));
    CHECK(adcmt7470_edge_receiver_push_edge(&receiver, 1000u, 0u) == ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(adcmt7470_edge_receiver_push_edge(&receiver, 1017u, 1u) == ADCMT7470_EDGE_RECEIVER_OK);
    CHECK(adcmt7470_edge_receiver_finish(&receiver, 1016u, &result) ==
          ADCMT7470_EDGE_RECEIVER_INVALID_INPUT);
    CHECK(result.state == ADCMT7470_EDGE_RECEIVER_INVALID);
    CHECK((result.violation_flags & ADCMT7470_EDGE_VIOLATION_NONMONOTONIC) != 0u);
    return 1;
}

int main(void)
{
    return (accepts_all_lines() && rejects_bad_edges() && rejects_limits() &&
            rejects_unarmed_and_pre_frame_aliases()) ? 0 : 1;
}
