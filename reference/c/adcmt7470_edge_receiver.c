#include "adcmt7470_edge_receiver.h"
#include "adcmt7470_wire_codec.h"

#include <limits.h>
#include <stddef.h>

/* A receiver tick is one half-bit.  The codec uses line-relative tick zero. */
static uint64_t first_tick_for_line(adcmt7470_edge_line_kind line_kind)
{
    return line_kind == ADCMT7470_EDGE_LINE_STDT ? UINT64_C(1) : UINT64_C(0);
}

static void fill_result(const adcmt7470_edge_receiver *receiver,
                        adcmt7470_edge_receiver_result *result)
{
    if (result != NULL) {
        result->state = receiver->state;
        result->width = receiver->decoded_width;
        result->value = receiver->decoded_value;
        result->first_sample = receiver->first_sample;
        result->last_sample = receiver->last_sample;
        result->violation_flags = receiver->violation_flags;
    }
}

static void invalidate(adcmt7470_edge_receiver *receiver, uint32_t violation)
{
    receiver->violation_flags |= violation;
    receiver->state = ADCMT7470_EDGE_RECEIVER_INVALID;
}

static int tick_rate(const adcmt7470_edge_receiver *receiver, uint32_t *out)
{
    if (receiver->config.bit_rate_hz > UINT32_MAX / 2u) {
        return 0;
    }
    *out = receiver->config.bit_rate_hz * 2u;
    return *out != 0u;
}

/* Round delta * rate / sample_rate without multiplying two uint64_t values. */
static int rounded_ticks(uint64_t delta, uint32_t sample_rate,
                         uint32_t rate, uint64_t *out,
                         uint64_t *residual_numerator)
{
    uint64_t whole = delta / sample_rate;
    uint64_t remainder = delta % sample_rate;
    uint64_t base;
    uint64_t fractional_product;
    uint64_t fractional_ticks;
    uint64_t represented;

    if (whole > UINT64_MAX / rate) {
        return 0;
    }
    base = whole * rate;
    /* Both operands are uint32_t values, so this product fits uint64_t. */
    fractional_product = remainder * (uint64_t)rate;
    fractional_ticks = (fractional_product + sample_rate / 2u) / sample_rate;
    if (base > UINT64_MAX - fractional_ticks) {
        return 0;
    }
    represented = fractional_ticks * (uint64_t)sample_rate;
    *out = base + fractional_ticks;
    if (fractional_product >= represented) {
        *residual_numerator = fractional_product - represented;
    } else {
        *residual_numerator = represented - fractional_product;
    }
    return 1;
}

static int within_tolerance(uint64_t residual_numerator,
                            const adcmt7470_edge_receiver *receiver)
{
    uint64_t observed;
    uint64_t allowed;

    /* residual/sample_rate is expressed in half-ticks. */
    observed = residual_numerator * UINT64_C(1000000);
    allowed = (uint64_t)receiver->config.sample_rate_hz *
              receiver->config.tolerance_ppm;
    return observed <= allowed;
}

static int gap_reached(uint64_t delta, const adcmt7470_edge_receiver *receiver);

static int pre_gap_valid(uint64_t first_sample,
                         const adcmt7470_edge_receiver *receiver)
{
    return first_sample >= receiver->idle_since_sample &&
           gap_reached(first_sample - receiver->idle_since_sample, receiver);
}

static int gap_reached(uint64_t delta, const adcmt7470_edge_receiver *receiver)
{
    uint32_t rate;
    uint64_t whole;
    uint64_t remainder;
    uint64_t base;
    uint64_t fractional;

    if (!tick_rate(receiver, &rate)) {
        return 0;
    }
    whole = delta / receiver->config.sample_rate_hz;
    remainder = delta % receiver->config.sample_rate_hz;
    if (whole > UINT64_MAX / rate) {
        return 1; /* The duration is necessarily beyond a uint32_t gap. */
    }
    base = whole * rate;
    fractional = (remainder * (uint64_t)rate) / receiver->config.sample_rate_hz;
    if (base > UINT64_MAX - fractional) {
        return 1;
    }
    return base + fractional >= receiver->config.framing_gap_half_ticks;
}

adcmt7470_edge_receiver_status adcmt7470_edge_receiver_init(
    adcmt7470_edge_receiver *receiver,
    adcmt7470_edge_line_kind line_kind,
    const adcmt7470_edge_receiver_config *config)
{
    uint32_t rate;

    if (receiver == NULL || config == NULL) {
        return ADCMT7470_EDGE_RECEIVER_INVALID_INPUT;
    }
    receiver->config = *config;
    receiver->line_kind = line_kind;
    receiver->state = ADCMT7470_EDGE_RECEIVER_IDLE;
    receiver->first_sample = 0u;
    receiver->last_sample = 0u;
    receiver->idle_since_sample = 0u;
    receiver->edge_count = 0u;
    receiver->expected_level = 0u;
    receiver->idle_armed = 0u;
    receiver->decoded_width = 0u;
    receiver->decoded_value = 0u;
    receiver->violation_flags = ADCMT7470_EDGE_VIOLATION_NONE;

    if ((line_kind != ADCMT7470_EDGE_LINE_CMDT &&
         line_kind != ADCMT7470_EDGE_LINE_ADDT &&
        line_kind != ADCMT7470_EDGE_LINE_STDT) ||
        config->sample_rate_hz == 0u ||
        config->tolerance_ppm > ADCMT7470_EDGE_RECEIVER_MAX_TOLERANCE_PPM ||
        config->framing_gap_half_ticks < ADCMT7470_EDGE_RECEIVER_MIN_GAP_HALF_TICKS ||
        !tick_rate(receiver, &rate)) {
        invalidate(receiver, ADCMT7470_EDGE_VIOLATION_CONFIG);
        return ADCMT7470_EDGE_RECEIVER_INVALID_INPUT;
    }
    return ADCMT7470_EDGE_RECEIVER_OK;
}

adcmt7470_edge_receiver_status adcmt7470_edge_receiver_arm_idle(
    adcmt7470_edge_receiver *receiver,
    uint64_t idle_since_sample)
{
    if (receiver == NULL) {
        return ADCMT7470_EDGE_RECEIVER_INVALID_INPUT;
    }
    if (receiver->state != ADCMT7470_EDGE_RECEIVER_IDLE || receiver->idle_armed != 0u) {
        if (receiver->state != ADCMT7470_EDGE_RECEIVER_INVALID) {
            invalidate(receiver, ADCMT7470_EDGE_VIOLATION_ARM_STATE);
        }
        return ADCMT7470_EDGE_RECEIVER_INVALID_INPUT;
    }
    receiver->idle_since_sample = idle_since_sample;
    receiver->idle_armed = 1u;
    return ADCMT7470_EDGE_RECEIVER_OK;
}

adcmt7470_edge_receiver_status adcmt7470_edge_receiver_push_edge(
    adcmt7470_edge_receiver *receiver,
    uint64_t sample_index,
    uint8_t post_edge_level)
{
    uint32_t rate;
    uint64_t relative_tick;
    uint64_t residual;
    uint64_t tick;

    if (receiver == NULL) {
        return ADCMT7470_EDGE_RECEIVER_INVALID_INPUT;
    }
    if (receiver->state == ADCMT7470_EDGE_RECEIVER_INVALID) {
        return ADCMT7470_EDGE_RECEIVER_INVALID_INPUT;
    }
    if (receiver->state == ADCMT7470_EDGE_RECEIVER_COMPLETE ||
        post_edge_level > 1u) {
        if (receiver->state != ADCMT7470_EDGE_RECEIVER_COMPLETE) {
            invalidate(receiver, ADCMT7470_EDGE_VIOLATION_LEVEL_ALTERNATION);
        }
        return ADCMT7470_EDGE_RECEIVER_INVALID_INPUT;
    }
    if (receiver->state == ADCMT7470_EDGE_RECEIVER_IDLE) {
        if (receiver->idle_armed == 0u) {
            invalidate(receiver, ADCMT7470_EDGE_VIOLATION_NOT_ARMED);
            return ADCMT7470_EDGE_RECEIVER_INVALID_INPUT;
        }
        if (!pre_gap_valid(sample_index, receiver)) {
            invalidate(receiver, ADCMT7470_EDGE_VIOLATION_PRE_GAP);
            return ADCMT7470_EDGE_RECEIVER_INVALID_INPUT;
        }
        if (post_edge_level != 0u) {
            invalidate(receiver, ADCMT7470_EDGE_VIOLATION_FIRST_LEVEL);
            return ADCMT7470_EDGE_RECEIVER_INVALID_INPUT;
        }
        receiver->first_sample = sample_index;
        receiver->last_sample = sample_index;
        receiver->ticks[0] = first_tick_for_line(receiver->line_kind);
        receiver->edge_count = 1u;
        receiver->expected_level = 1u;
        receiver->state = ADCMT7470_EDGE_RECEIVER_BURST;
        return ADCMT7470_EDGE_RECEIVER_OK;
    }
    if (sample_index <= receiver->last_sample) {
        invalidate(receiver, ADCMT7470_EDGE_VIOLATION_NONMONOTONIC);
        return ADCMT7470_EDGE_RECEIVER_INVALID_INPUT;
    }
    if (post_edge_level != receiver->expected_level) {
        invalidate(receiver, ADCMT7470_EDGE_VIOLATION_LEVEL_ALTERNATION);
        return ADCMT7470_EDGE_RECEIVER_INVALID_INPUT;
    }
    if (receiver->edge_count >= ADCMT7470_EDGE_RECEIVER_MAX_EDGES) {
        invalidate(receiver, ADCMT7470_EDGE_VIOLATION_CAPACITY);
        return ADCMT7470_EDGE_RECEIVER_INVALID_INPUT;
    }
    if (!tick_rate(receiver, &rate) ||
        !rounded_ticks(sample_index - receiver->first_sample,
                       receiver->config.sample_rate_hz, rate,
                       &relative_tick, &residual) ||
        relative_tick > UINT64_MAX - first_tick_for_line(receiver->line_kind)) {
        invalidate(receiver, ADCMT7470_EDGE_VIOLATION_ARITHMETIC);
        return ADCMT7470_EDGE_RECEIVER_INVALID_INPUT;
    }
    tick = relative_tick + first_tick_for_line(receiver->line_kind);
    if (!within_tolerance(residual, receiver)) {
        invalidate(receiver, ADCMT7470_EDGE_VIOLATION_TICK_TOLERANCE);
        return ADCMT7470_EDGE_RECEIVER_INVALID_INPUT;
    }
    if (tick <= receiver->ticks[receiver->edge_count - 1u]) {
        invalidate(receiver, ADCMT7470_EDGE_VIOLATION_DUPLICATE_TICK);
        return ADCMT7470_EDGE_RECEIVER_INVALID_INPUT;
    }
    receiver->ticks[receiver->edge_count] = tick;
    ++receiver->edge_count;
    receiver->last_sample = sample_index;
    receiver->expected_level = (uint8_t)(receiver->expected_level ^ 1u);
    return ADCMT7470_EDGE_RECEIVER_OK;
}

adcmt7470_edge_receiver_status adcmt7470_edge_receiver_finish(
    adcmt7470_edge_receiver *receiver,
    uint64_t now_sample,
    adcmt7470_edge_receiver_result *result)
{
    adcmt7470_transition_vector vector;
    adcmt7470_wire_status wire_status;
    uint16_t word16 = 0u;
    uint32_t word32 = 0u;
    size_t i;

    if (receiver == NULL || result == NULL) {
        return ADCMT7470_EDGE_RECEIVER_INVALID_INPUT;
    }
    if (receiver->state == ADCMT7470_EDGE_RECEIVER_COMPLETE) {
        fill_result(receiver, result);
        return ADCMT7470_EDGE_RECEIVER_OK;
    }
    if (receiver->state == ADCMT7470_EDGE_RECEIVER_INVALID ||
        receiver->state == ADCMT7470_EDGE_RECEIVER_IDLE) {
        fill_result(receiver, result);
        return ADCMT7470_EDGE_RECEIVER_INVALID_INPUT;
    }
    if (now_sample < receiver->last_sample) {
        invalidate(receiver, ADCMT7470_EDGE_VIOLATION_NONMONOTONIC);
        fill_result(receiver, result);
        return ADCMT7470_EDGE_RECEIVER_INVALID_INPUT;
    }
    if (!gap_reached(now_sample - receiver->last_sample, receiver)) {
        receiver->violation_flags |= ADCMT7470_EDGE_VIOLATION_FINISH_EARLY;
        fill_result(receiver, result);
        return ADCMT7470_EDGE_RECEIVER_NEED_GAP;
    }
    vector.count = receiver->edge_count;
    for (i = 0u; i < vector.count; ++i) {
        if (receiver->ticks[i] > UINT8_MAX) {
            invalidate(receiver, ADCMT7470_EDGE_VIOLATION_CODEC);
            fill_result(receiver, result);
            return ADCMT7470_EDGE_RECEIVER_DECODE_REJECTED;
        }
        vector.ticks[i] = (uint8_t)receiver->ticks[i];
    }
    if (receiver->line_kind == ADCMT7470_EDGE_LINE_CMDT) {
        wire_status = adcmt7470_cmdt16_decode(&vector, &word16);
    } else if (receiver->line_kind == ADCMT7470_EDGE_LINE_ADDT) {
        wire_status = adcmt7470_addt32_decode(&vector, &word32);
    } else {
        wire_status = adcmt7470_stdt16_decode(&vector, &word16);
    }
    if (wire_status != ADCMT7470_WIRE_OK) {
        invalidate(receiver, ADCMT7470_EDGE_VIOLATION_CODEC);
        fill_result(receiver, result);
        return ADCMT7470_EDGE_RECEIVER_DECODE_REJECTED;
    }
    if (receiver->line_kind == ADCMT7470_EDGE_LINE_ADDT) {
        receiver->decoded_width = 32u;
        receiver->decoded_value = word32;
    } else {
        receiver->decoded_width = 16u;
        receiver->decoded_value = word16;
    }
    receiver->state = ADCMT7470_EDGE_RECEIVER_COMPLETE;
    fill_result(receiver, result);
    return ADCMT7470_EDGE_RECEIVER_OK;
}
