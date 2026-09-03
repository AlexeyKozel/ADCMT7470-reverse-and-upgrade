#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>

#include "../adcmt7470_config_emission_adapter.h"

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "CHECK failed at line %d\n", __LINE__); return 0; } } while (0)

static const uint8_t expected_wire_sha256[32] = {
    0x8Fu,0x0Fu,0x4Au,0x66u,0x1Cu,0xCFu,0x5Au,0x7Au,
    0x64u,0x86u,0x93u,0x47u,0xA5u,0x1Eu,0x83u,0xF5u,
    0x8Fu,0x95u,0x12u,0xD5u,0x09u,0xB6u,0x9Eu,0xF7u,
    0xB4u,0x71u,0xB8u,0x51u,0xBEu,0xEEu,0xB5u,0xC0u
};

static void shadow_fill(adcmt7470_recipe_shadow *s)
{
    static const uint8_t f[8] = { 0x09u,0x0Au,0x0Bu,0x0Cu,0x10u,0x11u,0x12u,0x13u };
    size_t i;
    s->known_mask = UINT8_C(0xff); s->epoch_id = UINT64_C(0x1020304050607080);
    s->generation = UINT64_C(17);
    for (i = 0u; i < 8u; ++i) s->value[i] = (uint16_t)(((uint16_t)f[i] << 8) | (uint16_t)(0x20u + i));
}

static adcmt7470_config_session_config cfg_make(void)
{
    adcmt7470_config_session_config c;
    c.engine_id = UINT32_C(7470); c.instance_epoch_id = UINT64_C(0xABCDEF0123456789);
    c.initial_session_sequence = UINT64_C(9); shadow_fill(&c.initial_shadow); return c;
}

static int same_shadow(const adcmt7470_recipe_shadow *a, const adcmt7470_recipe_shadow *b)
{
    size_t i;
    if (a->known_mask != b->known_mask || a->epoch_id != b->epoch_id || a->generation != b->generation) return 0;
    for (i = 0u; i < 8u; ++i) if (a->value[i] != b->value[i]) return 0;
    return 1;
}

static int same_vec(const adcmt7470_transition_vector *a, const adcmt7470_transition_vector *b)
{
    size_t i;
    if (a->count != b->count) return 0;
    for (i = 0u; i < a->count; ++i) if (a->ticks[i] != b->ticks[i]) return 0;
    return 1;
}

static unsigned pop16(uint16_t word)
{
    unsigned n = 0u;
    while (word != 0u) { n += (unsigned)(word & 1u); word = (uint16_t)(word >> 1); }
    return n;
}

static int has_tick(const adcmt7470_transition_vector *v, uint8_t tick)
{
    size_t i;
    for (i = 0u; i < v->count; ++i) if (v->ticks[i] == tick) return 1;
    return 0;
}

static int init_adapter(adcmt7470_config_emission_adapter *a)
{
    adcmt7470_config_session_config c = cfg_make();
    adcmt7470_config_emission_adapter z = { 0 };
    *a = z;
    return adcmt7470_config_emission_adapter_init(a, &c) == ADCMT7470_CONFIG_EMISSION_OK;
}

static void echo(const adcmt7470_config_emission_batch *b, adcmt7470_config_emission_receipt *r,
                 uint64_t observed_start, uint64_t observed_end)
{
    r->ticket = b->ticket; memcpy(r->wire_contract_sha256, b->wire_contract_sha256,
                                  ADCMT7470_CONFIG_EMISSION_WIRE_SHA256_SIZE);
    r->transitions = b->transitions;
    r->start_coordinate = b->start_coordinate; r->required_end_coordinate = b->required_end_coordinate;
    r->initial_level = b->initial_level; r->final_level = b->final_level;
    r->observed_start_coordinate = observed_start; r->observed_end_coordinate = observed_end;
}

static int all_routes(void)
{
    unsigned sel, range, words = 0u;
    uint64_t coordinate = UINT64_C(1000);
    for (sel = 0u; sel < 3u; ++sel) {
        unsigned limit = sel == 0u ? 5u : 7u;
        for (range = 0u; range < limit; ++range) {
            adcmt7470_config_emission_adapter a = { 0 };
            adcmt7470_config_emission_batch b, saved;
            adcmt7470_config_emission_receipt r;
            adcmt7470_config_completion done;
            adcmt7470_recipe expected;
            adcmt7470_recipe_shadow before, after;
            unsigned n = 0u;
            CHECK(init_adapter(&a));
            CHECK(adcmt7470_config_emission_adapter_begin(&a, (adcmt7470_recipe_selector)sel,
                                                          (uint8_t)range, UINT64_C(0x5000) + words)
                  == ADCMT7470_CONFIG_EMISSION_OK);
            CHECK(adcmt7470_recipe_compile((adcmt7470_recipe_selector)sel, (uint8_t)range,
                                           &a.session.shadow, &expected) == ADCMT7470_RECIPE_CONFIG_ONLY);
            before = a.session.shadow;
            for (;;) {
                adcmt7470_transition_vector native = { 0 };
                uint16_t decoded = 0u;
                size_t digest_index;
                CHECK(adcmt7470_config_emission_adapter_next_batch(&a, coordinate, &b) == ADCMT7470_CONFIG_EMISSION_OK);
                CHECK(b.start_coordinate == coordinate && b.required_end_coordinate == coordinate + 32u);
                CHECK(b.initial_level == 1u && b.final_level == 1u);
                for (digest_index = 0u; digest_index < 32u; ++digest_index)
                    CHECK(b.wire_contract_sha256[digest_index] == expected_wire_sha256[digest_index]);
                CHECK(adcmt7470_cmdt16_encode(expected.words[n].word, &native) == ADCMT7470_WIRE_OK);
                CHECK(same_vec(&b.transitions, &native));
                CHECK(adcmt7470_cmdt16_decode(&b.transitions, &decoded) == ADCMT7470_WIRE_OK);
                CHECK(decoded == expected.words[n].word);
                CHECK(has_tick(&b.transitions, 32u) == ((pop16(b.ticket.word) & 1u) != 0u));
                CHECK(b.ticket.word_index == n && b.ticket.word_count == expected.word_count);
                CHECK(b.ticket.word == expected.words[n].word);
                CHECK(adcmt7470_config_emission_adapter_next_batch(&a, coordinate, &saved) == ADCMT7470_CONFIG_EMISSION_REJECTED);
                CHECK(same_vec(&a.pending_batch.transitions, &b.transitions));
                echo(&b, &r, coordinate, coordinate + 32u);
                CHECK(adcmt7470_config_emission_adapter_accept_receipt(&a, &r) ==
                      (n + 1u == expected.word_count ? ADCMT7470_CONFIG_EMISSION_COMPLETE : ADCMT7470_CONFIG_EMISSION_OK));
                if (n + 1u != expected.word_count) { CHECK(same_shadow(&a.session.shadow, &before)); }
                ++n; ++words; coordinate += 37u;
                if (n == expected.word_count) break;
            }
            CHECK(adcmt7470_config_emission_adapter_take_completion(&a, &done));
            CHECK(!adcmt7470_config_emission_adapter_take_completion(&a, &done));
            CHECK(done.confidence == ADCMT7470_CONFIG_REPORTED_FULL_EMISSION_NO_ACK);
            CHECK(done.committed_shadow.generation == before.generation + 1u);
            CHECK(same_shadow(&done.committed_shadow, &a.session.shadow));
            CHECK(adcmt7470_config_emission_adapter_get_shadow(&a, &after));
            CHECK(same_shadow(&after, &done.committed_shadow));
        }
    }
    return words == 180u;
}

static int coordinates_and_terminal_guards(void)
{
    adcmt7470_config_emission_adapter a = { 0 };
    adcmt7470_config_emission_adapter edge = { 0 };
    adcmt7470_config_emission_batch b;
    adcmt7470_config_emission_receipt r;
    adcmt7470_recipe_shadow known;
    CHECK(init_adapter(&a)); known = a.session.shadow;
    CHECK(adcmt7470_config_emission_adapter_begin(&a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONFIG_EMISSION_OK);
    CHECK(adcmt7470_config_emission_adapter_next_batch(&a, UINT64_MAX - 31u, &b) == ADCMT7470_CONFIG_EMISSION_REJECTED);
    CHECK(adcmt7470_config_emission_adapter_get_shadow(&a, &known));
    CHECK(adcmt7470_config_emission_adapter_cancel(&a) == ADCMT7470_CONFIG_EMISSION_OK);
    CHECK(same_shadow(&known, &a.session.shadow));
    CHECK(adcmt7470_config_emission_adapter_begin(&a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 2u) == ADCMT7470_CONFIG_EMISSION_OK);
    CHECK(adcmt7470_config_emission_adapter_next_batch(&a, 10u, &b) == ADCMT7470_CONFIG_EMISSION_OK);
    echo(&b, &r, 9u, 42u);
    CHECK(adcmt7470_config_emission_adapter_accept_receipt(&a, &r) == ADCMT7470_CONFIG_EMISSION_FAULT);
    CHECK(a.session.fault.reason == ADCMT7470_CONFIG_REASON_RECEIPT_COORDINATE);
    CHECK(a.session.shadow.known_mask == 0u);
    CHECK(adcmt7470_config_emission_adapter_init(&a, &a.session.config) == ADCMT7470_CONFIG_EMISSION_REJECTED);
    CHECK(adcmt7470_config_emission_adapter_timeout(&a) == ADCMT7470_CONFIG_EMISSION_FAULT);
    CHECK(init_adapter(&edge));
    CHECK(adcmt7470_config_emission_adapter_begin(&edge, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 3u) == ADCMT7470_CONFIG_EMISSION_OK);
    CHECK(adcmt7470_config_emission_adapter_next_batch(&edge, UINT64_MAX - 32u, &b) == ADCMT7470_CONFIG_EMISSION_OK);
    CHECK(b.required_end_coordinate == UINT64_MAX);
    echo(&b, &r, UINT64_MAX - 32u, UINT64_MAX);
    CHECK(adcmt7470_config_emission_adapter_accept_receipt(&edge, &r) == ADCMT7470_CONFIG_EMISSION_OK);
    CHECK(adcmt7470_config_emission_adapter_cancel(&edge) == ADCMT7470_CONFIG_EMISSION_FAULT);
    return 1;
}

static int tamper_and_faults(void)
{
    adcmt7470_config_emission_adapter a, copy;
    adcmt7470_config_emission_batch b;
    adcmt7470_config_emission_receipt r;
    size_t i;
    static const size_t ticket_offsets[] = {
        offsetof(adcmt7470_config_ticket, engine_id),
        offsetof(adcmt7470_config_ticket, instance_epoch_id),
        offsetof(adcmt7470_config_ticket, session_sequence),
        offsetof(adcmt7470_config_ticket, operation_id),
        offsetof(adcmt7470_config_ticket, corpus_sha256),
        offsetof(adcmt7470_config_ticket, corpus_tag),
        offsetof(adcmt7470_config_ticket, source_epoch_id),
        offsetof(adcmt7470_config_ticket, source_generation),
        offsetof(adcmt7470_config_ticket, target_generation),
        offsetof(adcmt7470_config_ticket, selector),
        offsetof(adcmt7470_config_ticket, range_index),
        offsetof(adcmt7470_config_ticket, word_index),
        offsetof(adcmt7470_config_ticket, word_count),
        offsetof(adcmt7470_config_ticket, word),
        offsetof(adcmt7470_config_ticket, issued_coordinate),
        offsetof(adcmt7470_config_ticket, required_end_coordinate)
    };
    for (i = 0u; i < sizeof(ticket_offsets) / sizeof(ticket_offsets[0]); ++i) {
        CHECK(init_adapter(&a));
        CHECK(adcmt7470_config_emission_adapter_begin(&a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONFIG_EMISSION_OK);
        CHECK(adcmt7470_config_emission_adapter_next_batch(&a, 0u, &b) == ADCMT7470_CONFIG_EMISSION_OK);
        echo(&b, &r, 0u, 32u); ((uint8_t *)&r.ticket)[ticket_offsets[i]] ^= 1u;
        if (adcmt7470_config_emission_adapter_accept_receipt(&a, &r) != ADCMT7470_CONFIG_EMISSION_FAULT) return (int)(40u + i);
        if (a.session.shadow.known_mask != 0u) return (int)(60u + i);
    }
    for (i = 0u; i < 32u; ++i) {
        CHECK(init_adapter(&a));
        CHECK(adcmt7470_config_emission_adapter_begin(&a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONFIG_EMISSION_OK);
        CHECK(adcmt7470_config_emission_adapter_next_batch(&a, 0u, &b) == ADCMT7470_CONFIG_EMISSION_OK);
        echo(&b, &r, 0u, 32u); r.ticket.corpus_sha256[i] ^= 1u;
        if (adcmt7470_config_emission_adapter_accept_receipt(&a, &r) != ADCMT7470_CONFIG_EMISSION_FAULT) return 31;
    }
    for (i = 0u; i < 32u; ++i) {
        CHECK(init_adapter(&a));
        CHECK(adcmt7470_config_emission_adapter_begin(&a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONFIG_EMISSION_OK);
        CHECK(adcmt7470_config_emission_adapter_next_batch(&a, 0u, &b) == ADCMT7470_CONFIG_EMISSION_OK);
        echo(&b, &r, 0u, 32u); r.wire_contract_sha256[i] ^= 1u;
        if (adcmt7470_config_emission_adapter_accept_receipt(&a, &r) != ADCMT7470_CONFIG_EMISSION_FAULT) return 32;
    }
    CHECK(init_adapter(&a));
    CHECK(adcmt7470_config_emission_adapter_begin(&a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONFIG_EMISSION_OK);
    CHECK(adcmt7470_config_emission_adapter_next_batch(&a, 0u, &b) == ADCMT7470_CONFIG_EMISSION_OK);
    echo(&b, &r, 0u, 32u); r.transitions.ticks[0] ^= 1u;
    CHECK(adcmt7470_config_emission_adapter_accept_receipt(&a, &r) == ADCMT7470_CONFIG_EMISSION_FAULT);
    CHECK(init_adapter(&a));
    CHECK(adcmt7470_config_emission_adapter_begin(&a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONFIG_EMISSION_OK);
    CHECK(adcmt7470_config_emission_adapter_next_batch(&a, 0u, &b) == ADCMT7470_CONFIG_EMISSION_OK);
    echo(&b, &r, 0u, 32u); r.transitions.count--;
    CHECK(adcmt7470_config_emission_adapter_accept_receipt(&a, &r) == ADCMT7470_CONFIG_EMISSION_FAULT);
    CHECK(init_adapter(&a));
    CHECK(adcmt7470_config_emission_adapter_begin(&a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONFIG_EMISSION_OK);
    CHECK(adcmt7470_config_emission_adapter_next_batch(&a, 0u, &b) == ADCMT7470_CONFIG_EMISSION_OK);
    echo(&b, &r, 0u, 32u); r.initial_level = 0u;
    CHECK(adcmt7470_config_emission_adapter_accept_receipt(&a, &r) == ADCMT7470_CONFIG_EMISSION_FAULT);
    CHECK(init_adapter(&a));
    CHECK(adcmt7470_config_emission_adapter_begin(&a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONFIG_EMISSION_OK);
    CHECK(adcmt7470_config_emission_adapter_next_batch(&a, 0u, &b) == ADCMT7470_CONFIG_EMISSION_OK);
    echo(&b, &r, 0u, 32u); r.final_level = 0u;
    CHECK(adcmt7470_config_emission_adapter_accept_receipt(&a, &r) == ADCMT7470_CONFIG_EMISSION_FAULT);
    CHECK(init_adapter(&a));
    CHECK(adcmt7470_config_emission_adapter_begin(&a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONFIG_EMISSION_OK);
    CHECK(adcmt7470_config_emission_adapter_next_batch(&a, 0u, &b) == ADCMT7470_CONFIG_EMISSION_OK);
    echo(&b, &r, 0u, 32u); r.start_coordinate++;
    CHECK(adcmt7470_config_emission_adapter_accept_receipt(&a, &r) == ADCMT7470_CONFIG_EMISSION_FAULT);
    CHECK(init_adapter(&a));
    CHECK(adcmt7470_config_emission_adapter_begin(&a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONFIG_EMISSION_OK);
    CHECK(adcmt7470_config_emission_adapter_next_batch(&a, 0u, &b) == ADCMT7470_CONFIG_EMISSION_OK);
    echo(&b, &r, 0u, 32u); r.required_end_coordinate++;
    CHECK(adcmt7470_config_emission_adapter_accept_receipt(&a, &r) == ADCMT7470_CONFIG_EMISSION_FAULT);
    CHECK(init_adapter(&a));
    CHECK(adcmt7470_config_emission_adapter_begin(&a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONFIG_EMISSION_OK);
    CHECK(adcmt7470_config_emission_adapter_next_batch(&a, 0u, &b) == ADCMT7470_CONFIG_EMISSION_OK);
    echo(&b, &r, 0u, 31u);
    CHECK(adcmt7470_config_emission_adapter_accept_receipt(&a, &r) == ADCMT7470_CONFIG_EMISSION_FAULT);
    CHECK(init_adapter(&a));
    CHECK(adcmt7470_config_emission_adapter_begin(&a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONFIG_EMISSION_OK);
    CHECK(adcmt7470_config_emission_adapter_next_batch(&a, 0u, &b) == ADCMT7470_CONFIG_EMISSION_OK);
    echo(&b, &r, 0u, 32u);
    CHECK(adcmt7470_config_emission_adapter_accept_receipt(&a, &r) == ADCMT7470_CONFIG_EMISSION_OK);
    CHECK(adcmt7470_config_emission_adapter_accept_receipt(&a, &r) == ADCMT7470_CONFIG_EMISSION_FAULT);
    CHECK(a.session.shadow.known_mask == 0u);
    CHECK(init_adapter(&a));
    CHECK(adcmt7470_config_emission_adapter_begin(&a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONFIG_EMISSION_OK);
    CHECK(adcmt7470_config_emission_adapter_next_batch(&a, 0u, &b) == ADCMT7470_CONFIG_EMISSION_OK);
    copy = a; echo(&b, &r, 0u, 32u);
    CHECK(adcmt7470_config_emission_adapter_accept_receipt(&copy, &r) == ADCMT7470_CONFIG_EMISSION_REJECTED);
    CHECK(adcmt7470_config_emission_adapter_cancel(&a) == ADCMT7470_CONFIG_EMISSION_FAULT);
    CHECK(init_adapter(&a));
    CHECK(adcmt7470_config_emission_adapter_begin(&a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONFIG_EMISSION_OK);
    CHECK(adcmt7470_config_emission_adapter_next_batch(&a, 0u, &b) == ADCMT7470_CONFIG_EMISSION_OK);
    CHECK(adcmt7470_config_emission_adapter_timeout(&a) == ADCMT7470_CONFIG_EMISSION_FAULT);
    CHECK(init_adapter(&a));
    CHECK(adcmt7470_config_emission_adapter_begin(&a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONFIG_EMISSION_OK);
    CHECK(adcmt7470_config_emission_adapter_next_batch(&a, 0u, &b) == ADCMT7470_CONFIG_EMISSION_OK);
    CHECK(adcmt7470_config_emission_adapter_finish(&a) == ADCMT7470_CONFIG_EMISSION_FAULT);
    CHECK(init_adapter(&a));
    CHECK(adcmt7470_config_emission_adapter_begin(&a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONFIG_EMISSION_OK);
    CHECK(adcmt7470_config_emission_adapter_next_batch(&a, 0u, &b) == ADCMT7470_CONFIG_EMISSION_OK);
    CHECK(adcmt7470_config_emission_adapter_latch_external_fault(&a) == ADCMT7470_CONFIG_EMISSION_FAULT);
    return 1;
}

int main(void)
{
    return (all_routes() && coordinates_and_terminal_guards() && tamper_and_faults()) ? 0 : 1;
}
