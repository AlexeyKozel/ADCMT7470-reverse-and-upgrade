#include <stddef.h>
#include <stdint.h>
#include "../adcmt7470_wire_codec.h"

#define CHECK(condition) do { if (!(condition)) return 0; } while (0)

static int round_trip(void)
{
    static const uint16_t words[] = { 0x0000u, 0x36C4u, 0x6000u, 0x7000u, 0xFFFFu };
    static const uint32_t payloads[] = { 0u, 0x493F701Eu, 0x8660C575u, UINT32_MAX };
    adcmt7470_transition_vector v;
    uint16_t w;
    uint32_t p;
    size_t i;
    for (i = 0u; i < sizeof words / sizeof words[0]; ++i) {
        CHECK(adcmt7470_cmdt16_encode(words[i], &v) == ADCMT7470_WIRE_OK);
        CHECK(adcmt7470_cmdt16_decode(&v, &w) == ADCMT7470_WIRE_OK && w == words[i]);
        CHECK(adcmt7470_stdt16_encode(words[i], &v) == ADCMT7470_WIRE_OK);
        CHECK(adcmt7470_stdt16_decode(&v, &w) == ADCMT7470_WIRE_OK && w == words[i]);
    }
    for (i = 0u; i < sizeof payloads / sizeof payloads[0]; ++i) {
        CHECK(adcmt7470_addt32_encode(payloads[i], &v) == ADCMT7470_WIRE_OK);
        CHECK(adcmt7470_addt32_decode(&v, &p) == ADCMT7470_WIRE_OK && p == payloads[i]);
    }
    return 1;
}

static int exhaustive_round_trip(void)
{
    adcmt7470_transition_vector v;
    uint16_t word;
    uint32_t payload;
    uint32_t i;
    uint32_t state = UINT32_C(0x7470A01);

    for (i = 0u; i <= UINT32_C(0xFFFF); ++i) {
        CHECK(adcmt7470_cmdt16_encode((uint16_t)i, &v) == ADCMT7470_WIRE_OK);
        CHECK(adcmt7470_cmdt16_decode(&v, &word) == ADCMT7470_WIRE_OK);
        CHECK(word == (uint16_t)i);
        CHECK(adcmt7470_stdt16_encode((uint16_t)i, &v) == ADCMT7470_WIRE_OK);
        CHECK(adcmt7470_stdt16_decode(&v, &word) == ADCMT7470_WIRE_OK);
        CHECK(word == (uint16_t)i);
    }
    for (i = 0u; i < 10000u; ++i) {
        state = state * UINT32_C(1664525) + UINT32_C(1013904223);
        CHECK(adcmt7470_addt32_encode(state, &v) == ADCMT7470_WIRE_OK);
        CHECK(adcmt7470_addt32_decode(&v, &payload) == ADCMT7470_WIRE_OK);
        CHECK(payload == state);
    }
    return 1;
}

static int rejects_malformed(void)
{
    adcmt7470_transition_vector v;
    uint16_t w;
    uint32_t p;
    CHECK(adcmt7470_cmdt16_encode(0x0001u, &v) == ADCMT7470_WIRE_OK);
    v.ticks[0] = v.ticks[1];
    CHECK(adcmt7470_cmdt16_decode(&v, &w) == ADCMT7470_WIRE_ORDER);
    CHECK(adcmt7470_cmdt16_encode(0u, &v) == ADCMT7470_WIRE_OK);
    --v.count;
    CHECK(adcmt7470_cmdt16_decode(&v, &w) == ADCMT7470_WIRE_FRAMING);
    CHECK(adcmt7470_stdt16_encode(0x0001u, &v) == ADCMT7470_WIRE_OK);
    --v.count;
    CHECK(adcmt7470_stdt16_decode(&v, &w) == ADCMT7470_WIRE_PARITY);
    CHECK(adcmt7470_stdt16_encode(0u, &v) == ADCMT7470_WIRE_OK);
    {
        size_t i;
        for (i = v.count; i > 0u; --i) v.ticks[i] = v.ticks[i - 1u];
        v.ticks[0] = 0u;
        ++v.count;
    }
    CHECK(adcmt7470_stdt16_decode(&v, &w) == ADCMT7470_WIRE_FRAMING);
    CHECK(adcmt7470_addt32_encode(0u, &v) == ADCMT7470_WIRE_OK);
    v.ticks[0] = 1u;
    CHECK(adcmt7470_addt32_decode(&v, &p) == ADCMT7470_WIRE_FRAMING);
    CHECK(adcmt7470_addt32_encode(0u, &v) == ADCMT7470_WIRE_OK);
    v.ticks[v.count++] = 1u;
    /* Re-sort this deliberately malformed vector so the failure is framing. */
    {
        size_t i;
        for (i = v.count - 1u; i > 0u && v.ticks[i] < v.ticks[i - 1u]; --i) {
            uint8_t t = v.ticks[i];
            v.ticks[i] = v.ticks[i - 1u];
            v.ticks[i - 1u] = t;
        }
    }
    CHECK(adcmt7470_addt32_decode(&v, &p) == ADCMT7470_WIRE_FRAMING);
    CHECK(adcmt7470_cmdt16_encode(0u, NULL) == ADCMT7470_WIRE_NULL);
    CHECK(adcmt7470_cmdt16_decode(NULL, &w) == ADCMT7470_WIRE_NULL);
    v.count = ADCMT7470_WIRE_MAX_TRANSITIONS + 1u;
    CHECK(adcmt7470_stdt16_decode(&v, &w) == ADCMT7470_WIRE_COUNT);
    return 1;
}

int main(void)
{
    return (round_trip() && exhaustive_round_trip() && rejects_malformed()) ? 0 : 1;
}
