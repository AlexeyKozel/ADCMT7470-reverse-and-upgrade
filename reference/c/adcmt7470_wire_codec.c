#include "adcmt7470_wire_codec.h"

static adcmt7470_wire_status put(adcmt7470_transition_vector *out,
                                 size_t *n, unsigned tick)
{
    if (*n >= ADCMT7470_WIRE_MAX_TRANSITIONS) {
        return ADCMT7470_WIRE_CAPACITY;
    }
    out->ticks[*n] = (uint8_t)tick;
    ++*n;
    return ADCMT7470_WIRE_OK;
}

static adcmt7470_wire_status finish(adcmt7470_transition_vector *out,
                                    size_t n)
{
    out->count = n;
    return ADCMT7470_WIRE_OK;
}

static unsigned pop16(uint16_t word)
{
    unsigned n = 0u;
    while (word != 0u) {
        n += (unsigned)(word & 1u);
        word = (uint16_t)(word >> 1);
    }
    return n;
}

static unsigned pop32(uint32_t word)
{
    unsigned n = 0u;
    while (word != 0u) {
        n += (unsigned)(word & 1u);
        word >>= 1;
    }
    return n;
}

static adcmt7470_wire_status validate_vector(const adcmt7470_transition_vector *in,
                                             unsigned max_tick)
{
    size_t i;
    if (in->count > ADCMT7470_WIRE_MAX_TRANSITIONS) {
        return ADCMT7470_WIRE_COUNT;
    }
    for (i = 0u; i < in->count; ++i) {
        if ((unsigned)in->ticks[i] > max_tick) {
            return ADCMT7470_WIRE_RANGE;
        }
        if (i != 0u && in->ticks[i - 1u] >= in->ticks[i]) {
            return ADCMT7470_WIRE_ORDER;
        }
    }
    return ADCMT7470_WIRE_OK;
}

static int has_tick(const adcmt7470_transition_vector *in, unsigned tick)
{
    size_t i;
    for (i = 0u; i < in->count; ++i) {
        if ((unsigned)in->ticks[i] == tick) {
            return 1;
        }
    }
    return 0;
}

adcmt7470_wire_status adcmt7470_cmdt16_encode(
    uint16_t word, adcmt7470_transition_vector *out)
{
    size_t n = 0u;
    unsigned i;
    adcmt7470_wire_status s;
    if (out == NULL) return ADCMT7470_WIRE_NULL;
    for (i = 0u; i < 16u; ++i) {
        s = put(out, &n, 2u * i);
        if (s != ADCMT7470_WIRE_OK) return s;
        if ((word & (uint16_t)(0x8000u >> i)) != 0u) {
            s = put(out, &n, 2u * i + 1u);
            if (s != ADCMT7470_WIRE_OK) return s;
        }
    }
    if ((pop16(word) & 1u) != 0u) {
        s = put(out, &n, 32u);
        if (s != ADCMT7470_WIRE_OK) return s;
    }
    return finish(out, n);
}

adcmt7470_wire_status adcmt7470_cmdt16_decode(
    const adcmt7470_transition_vector *in, uint16_t *word)
{
    unsigned i;
    unsigned ones = 0u;
    uint16_t value = 0u;
    adcmt7470_wire_status s;
    if (in == NULL || word == NULL) return ADCMT7470_WIRE_NULL;
    s = validate_vector(in, 32u);
    if (s != ADCMT7470_WIRE_OK) return s;
    for (i = 0u; i < 16u; ++i) {
        if (!has_tick(in, 2u * i)) return ADCMT7470_WIRE_FRAMING;
        if (has_tick(in, 2u * i + 1u)) {
            value = (uint16_t)(value | (uint16_t)(0x8000u >> i));
            ++ones;
        }
    }
    if (has_tick(in, 32u) != ((ones & 1u) != 0u)) {
        return ADCMT7470_WIRE_PARITY;
    }
    *word = value;
    return ADCMT7470_WIRE_OK;
}

adcmt7470_wire_status adcmt7470_addt32_encode(
    uint32_t payload, adcmt7470_transition_vector *out)
{
    size_t n = 0u;
    unsigned i;
    adcmt7470_wire_status s;
    if (out == NULL) return ADCMT7470_WIRE_NULL;
    for (i = 0u; i < 34u; ++i) {
        s = put(out, &n, 2u * i);
        if (s != ADCMT7470_WIRE_OK) return s;
        if (i != 0u && i != 33u &&
            (payload & (UINT32_C(0x80000000) >> (i - 1u))) != 0u) {
            s = put(out, &n, 2u * i + 1u);
            if (s != ADCMT7470_WIRE_OK) return s;
        }
    }
    if ((pop32(payload) & 1u) != 0u) {
        s = put(out, &n, 68u);
        if (s != ADCMT7470_WIRE_OK) return s;
    }
    return finish(out, n);
}

adcmt7470_wire_status adcmt7470_addt32_decode(
    const adcmt7470_transition_vector *in, uint32_t *payload)
{
    unsigned i, ones = 0u;
    uint32_t value = 0u;
    adcmt7470_wire_status s;
    if (in == NULL || payload == NULL) return ADCMT7470_WIRE_NULL;
    s = validate_vector(in, 68u);
    if (s != ADCMT7470_WIRE_OK) return s;
    for (i = 0u; i < 34u; ++i) {
        if (!has_tick(in, 2u * i)) return ADCMT7470_WIRE_FRAMING;
        if ((i == 0u || i == 33u) && has_tick(in, 2u * i + 1u)) {
            return ADCMT7470_WIRE_FRAMING;
        }
        if (i != 0u && i != 33u && has_tick(in, 2u * i + 1u)) {
            value |= UINT32_C(0x80000000) >> (i - 1u);
            ++ones;
        }
    }
    if (has_tick(in, 68u) != ((ones & 1u) != 0u)) {
        return ADCMT7470_WIRE_PARITY;
    }
    *payload = value;
    return ADCMT7470_WIRE_OK;
}

adcmt7470_wire_status adcmt7470_stdt16_encode(
    uint16_t word, adcmt7470_transition_vector *out)
{
    size_t n = 0u;
    unsigned i;
    adcmt7470_wire_status s;
    if (out == NULL) return ADCMT7470_WIRE_NULL;
    for (i = 0u; i < 16u; ++i) {
        s = put(out, &n, 2u * i + 1u);
        if (s != ADCMT7470_WIRE_OK) return s;
        if ((word & (uint16_t)(0x8000u >> i)) != 0u) {
            s = put(out, &n, 2u * i + 2u);
            if (s != ADCMT7470_WIRE_OK) return s;
        }
    }
    if ((pop16(word) & 1u) != 0u) {
        s = put(out, &n, 33u);
        if (s != ADCMT7470_WIRE_OK) return s;
    }
    return finish(out, n);
}

adcmt7470_wire_status adcmt7470_stdt16_decode(
    const adcmt7470_transition_vector *in, uint16_t *word)
{
    unsigned i, ones = 0u;
    uint16_t value = 0u;
    adcmt7470_wire_status s;
    if (in == NULL || word == NULL) return ADCMT7470_WIRE_NULL;
    s = validate_vector(in, 33u);
    if (s != ADCMT7470_WIRE_OK) return s;
    if (has_tick(in, 0u)) return ADCMT7470_WIRE_FRAMING;
    for (i = 0u; i < 16u; ++i) {
        if (!has_tick(in, 2u * i + 1u)) return ADCMT7470_WIRE_FRAMING;
        if (has_tick(in, 2u * i + 2u)) {
            value = (uint16_t)(value | (uint16_t)(0x8000u >> i));
            ++ones;
        }
    }
    if (has_tick(in, 33u) != ((ones & 1u) != 0u)) {
        return ADCMT7470_WIRE_PARITY;
    }
    *word = value;
    return ADCMT7470_WIRE_OK;
}
