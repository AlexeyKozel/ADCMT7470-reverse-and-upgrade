#include <stddef.h>
#include <stdint.h>
#include <stdio.h>

#include "../adcmt7470_recipe_compiler.h"

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "CHECK failed at %s:%d: %s\n", __FILE__, __LINE__, #condition); \
        return 0; \
    } \
} while (0)

static int bytes_equal(const void *left, const void *right, size_t count)
{
    const unsigned char *a = (const unsigned char *)left;
    const unsigned char *b = (const unsigned char *)right;
    size_t index;
    for (index = 0u; index < count; ++index) if (a[index] != b[index]) return 0;
    return 1;
}

static void fill_bytes(void *target, unsigned char value, size_t count)
{
    unsigned char *bytes = (unsigned char *)target;
    size_t index;
    for (index = 0u; index < count; ++index) bytes[index] = value;
}

static void fill_shadow(adcmt7470_recipe_shadow *shadow, uint16_t seed)
{
    size_t index;
    shadow->known_mask = 0xFFu;
    shadow->epoch_id = UINT64_C(0x0102030405060708);
    shadow->generation = UINT64_C(0x1020304050607080);
    for (index = 0u; index < ADCMT7470_RECIPE_FAMILY_COUNT; ++index)
        shadow->value[index] = (uint16_t)(seed + (uint16_t)(index * 0x111u));
}

static uint32_t mix_byte(uint32_t value, uint8_t byte)
{
    return (value ^ (uint32_t)byte) * UINT32_C(16777619);
}

static uint32_t recipe_hash(const adcmt7470_recipe *recipe)
{
    uint32_t value = UINT32_C(2166136261);
    size_t index;
    value = mix_byte(value, recipe->word_count);
    for (index = 0u; index < recipe->word_count; ++index) {
        const adcmt7470_recipe_word *word = &recipe->words[index];
        value = mix_byte(value, (uint8_t)word->word);
        value = mix_byte(value, (uint8_t)(word->word >> 8));
        value = mix_byte(value, (uint8_t)word->raw);
        value = mix_byte(value, (uint8_t)(word->raw >> 8));
        value = mix_byte(value, (uint8_t)word->mask);
        value = mix_byte(value, (uint8_t)(word->mask >> 8));
        value = mix_byte(value, word->family);
        value = mix_byte(value, (uint8_t)word->opaque_native_delay);
        value = mix_byte(value, (uint8_t)(word->opaque_native_delay >> 8));
        value = mix_byte(value, (uint8_t)(word->opaque_native_delay >> 16));
        value = mix_byte(value, (uint8_t)(word->opaque_native_delay >> 24));
    }
    return value;
}

static int shadow_equal(const adcmt7470_recipe_shadow *left,
                        const adcmt7470_recipe_shadow *right)
{
    size_t index;
    if (left->known_mask != right->known_mask || left->epoch_id != right->epoch_id ||
        left->generation != right->generation) return 0;
    for (index = 0u; index < ADCMT7470_RECIPE_FAMILY_COUNT; ++index)
        if (left->value[index] != right->value[index]) return 0;
    return 1;
}

static int recipe_equal(const adcmt7470_recipe *left, const adcmt7470_recipe *right)
{
    return left->status == right->status && left->word_count == right->word_count &&
           left->selector == right->selector && left->range_index == right->range_index &&
           left->corpus_tag == right->corpus_tag && recipe_hash(left) == recipe_hash(right) &&
           shadow_equal(&left->source_shadow, &right->source_shadow) &&
           shadow_equal(&left->updated_shadow, &right->updated_shadow);
}

static int route_domain_and_counts(void)
{
    adcmt7470_recipe_shadow shadow;
    adcmt7470_recipe output;
    adcmt7470_recipe saved;
    int selector;
    uint8_t range_index;
    size_t route = 0u;
    static const uint32_t golden[19] = {
        0xC59DD1DDu, 0x382B81F9u, 0xB3A3EE85u, 0x35F49E95u, 0xC173CE61u,
        0x85CDBA0Au, 0x1853B86Eu, 0xA459316Eu, 0x9DB90B62u, 0x875A5FD2u,
        0x552A6EDAu, 0x35B936B2u, 0xCCD1222Au, 0x3A71B0FEu, 0xC67729FEu,
        0xF9B1F742u, 0xD07BFC72u, 0x462549FAu, 0x94BCF252u
    };
    fill_shadow(&shadow, 0u);
    for (route = 0u; route < ADCMT7470_RECIPE_FAMILY_COUNT; ++route)
        shadow.value[route] = 0u;
    route = 0u;
    for (selector = 0; selector < 3; ++selector) {
        uint8_t limit = (uint8_t)(selector == 0 ? 5u : 7u);
        for (range_index = 0u; range_index < limit; ++range_index) {
            CHECK(adcmt7470_recipe_compile((adcmt7470_recipe_selector)selector,
                range_index, &shadow, &output) == ADCMT7470_RECIPE_CONFIG_ONLY);
            CHECK(output.status == ADCMT7470_RECIPE_CONFIG_ONLY);
            CHECK(output.word_count == (selector == 0 ? 8u : 10u));
            CHECK(output.selector == (adcmt7470_recipe_selector)selector &&
                  output.range_index == range_index && output.corpus_tag == ADCMT7470_RECIPE_CORPUS_TAG);
            {
                uint32_t actual_hash = recipe_hash(&output);
                if (actual_hash != golden[route]) {
                    size_t dump_index;
                    fprintf(stderr,
                        "route %u hash mismatch: actual=0x%08lX expected=0x%08lX\n",
                        (unsigned int)route, (unsigned long)actual_hash,
                        (unsigned long)golden[route]);
                    for (dump_index = 0u; dump_index < output.word_count; ++dump_index) {
                        const adcmt7470_recipe_word *word = &output.words[dump_index];
                        fprintf(stderr,
                            "  %u word=%04X raw=%04X mask=%04X family=%02X delay=%08lX\n",
                            (unsigned int)dump_index, (unsigned int)word->word,
                            (unsigned int)word->raw, (unsigned int)word->mask,
                            (unsigned int)word->family,
                            (unsigned long)word->opaque_native_delay);
                    }
                    return 0;
                }
                ++route;
            }
        }
    }
    fill_bytes(&output, 0xA5u, sizeof(output));
    saved = output;
    CHECK(adcmt7470_recipe_compile((adcmt7470_recipe_selector)-1, 0u, &shadow, &output) == ADCMT7470_RECIPE_INVALID_ROUTE);
    CHECK(bytes_equal(&output, &saved, sizeof(output)));
    saved = output;
    CHECK(adcmt7470_recipe_compile((adcmt7470_recipe_selector)3, 0u, &shadow, &output) == ADCMT7470_RECIPE_INVALID_ROUTE);
    CHECK(bytes_equal(&output, &saved, sizeof(output)));
    saved = output;
    CHECK(adcmt7470_recipe_compile(ADCMT7470_RECIPE_SELECTOR_DCV, 5u, &shadow, &output) == ADCMT7470_RECIPE_INVALID_ROUTE);
    CHECK(bytes_equal(&output, &saved, sizeof(output)));
    saved = output;
    CHECK(adcmt7470_recipe_compile(ADCMT7470_RECIPE_SELECTOR_2W_OHM, 7u, &shadow, &output) == ADCMT7470_RECIPE_INVALID_ROUTE);
    CHECK(bytes_equal(&output, &saved, sizeof(output)));
    CHECK(route == 19u);
    return 1;
}

static int order_shadow_and_golden(void)
{
    adcmt7470_recipe_shadow shadow;
    adcmt7470_recipe output;
    static const uint8_t family[8] = { 0x12u, 0x10u, 0x11u, 0x10u, 0x11u, 0x13u, 0x0Au, 0x09u };
    static const uint16_t raw[8] = { 0x1200u, 0x1000u, 0x1180u, 0x1040u, 0x1110u, 0x1301u, 0x0A01u, 0x0900u };
    static const uint16_t mask[8] = { 0x00F8u, 0u, 0u, 0u, 0x0080u, 0x00F8u, 0x00C0u, 0x0080u };
    uint16_t expected[8];
    size_t index;
    fill_shadow(&shadow, 0x00FFu);
    CHECK(adcmt7470_recipe_compile(ADCMT7470_RECIPE_SELECTOR_DCV, 0u,
          &shadow, &output) == ADCMT7470_RECIPE_CONFIG_ONLY);
    for (index = 0u; index < 8u; ++index) {
        int slot = family[index] == 0x09u ? 0 : family[index] == 0x0Au ? 1 :
            family[index] == 0x10u ? 4 : family[index] == 0x11u ? 5 :
            family[index] == 0x12u ? 6 : 7;
        expected[index] = (uint16_t)(raw[index] | (uint16_t)(shadow.value[(unsigned int)slot] & mask[index]));
        shadow.value[(unsigned int)slot] = expected[index];
        CHECK(output.words[index].family == family[index] && output.words[index].raw == raw[index] &&
              output.words[index].mask == mask[index] && output.words[index].word == expected[index] &&
              output.words[index].opaque_native_delay == 0u);
    }
    CHECK(shadow_equal(&output.updated_shadow, &shadow));
    CHECK(adcmt7470_recipe_source_matches(&output, &output.source_shadow));
    ++shadow.generation;
    CHECK(!adcmt7470_recipe_source_matches(&output, &shadow));
    return 1;
}

static int no_partial_output_and_known_guards(void)
{
    adcmt7470_recipe_shadow shadow;
    adcmt7470_recipe output;
    adcmt7470_recipe saved;
    static const uint8_t masked_bits[6] = { 0u, 1u, 3u, 5u, 6u, 7u };
    size_t index;
    fill_shadow(&shadow, 0x0100u);
    for (index = 0u; index < 6u; ++index) {
        uint8_t bit = masked_bits[index];
        shadow.known_mask = (uint8_t)(0xFFu & (uint8_t)~(uint8_t)(1u << bit));
        fill_bytes(&output, 0xA5u, sizeof(output));
        saved = output;
        CHECK(adcmt7470_recipe_compile(ADCMT7470_RECIPE_SELECTOR_4W_OHM, 0u,
              &shadow, &output) == ADCMT7470_RECIPE_UNKNOWN_SHADOW);
        CHECK(bytes_equal(&output, &saved, sizeof(output)));
    }
    shadow.known_mask = 0xFFu;
    fill_bytes(&output, 0x5Au, sizeof(output));
    saved = output;
    CHECK(adcmt7470_recipe_compile(ADCMT7470_RECIPE_SELECTOR_DCV, 0u, NULL, &output) == ADCMT7470_RECIPE_INVALID_ARGUMENT);
    CHECK(bytes_equal(&output, &saved, sizeof(output)));
    return 1;
}

static int deterministic_many_shadows(void)
{
    adcmt7470_recipe_shadow left;
    adcmt7470_recipe_shadow right;
    adcmt7470_recipe a;
    adcmt7470_recipe b;
    uint32_t seed;
    for (seed = 0u; seed < 65536u; ++seed) {
        fill_shadow(&left, (uint16_t)seed);
        right = left;
        CHECK(adcmt7470_recipe_compile(ADCMT7470_RECIPE_SELECTOR_4W_OHM, 6u, &left, &a) == ADCMT7470_RECIPE_CONFIG_ONLY);
        CHECK(adcmt7470_recipe_compile(ADCMT7470_RECIPE_SELECTOR_4W_OHM, 6u, &right, &b) == ADCMT7470_RECIPE_CONFIG_ONLY);
        CHECK(recipe_equal(&a, &b));
    }
    return 1;
}

int main(void)
{
    return (route_domain_and_counts() && order_shadow_and_golden() &&
            no_partial_output_and_known_guards() && deterministic_many_shadows()) ? 0 : 1;
}
