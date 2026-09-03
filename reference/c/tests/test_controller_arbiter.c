#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>

#include "../adcmt7470_controller_arbiter.h"

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "CHECK failed at line %d\n", __LINE__); return 0; } } while (0)
#define EXPECT_REJECT_UNCHANGED(a, snapshot, call) do { \
    (snapshot) = (a); \
    CHECK((call) == ADCMT7470_CONTROLLER_ARBITER_REJECTED); \
    CHECK(memcmp(&(a), &(snapshot), sizeof(a)) == 0); \
} while (0)
#define EXPECT_ZERO_UNCHANGED(a, snapshot, call) do { \
    (snapshot) = (a); \
    CHECK(!(call)); \
    CHECK(memcmp(&(a), &(snapshot), sizeof(a)) == 0); \
} while (0)

static void shadow_fill(adcmt7470_recipe_shadow *s)
{
    static const uint8_t family[8] = { 0x09u, 0x0Au, 0x0Bu, 0x0Cu, 0x10u, 0x11u, 0x12u, 0x13u };
    size_t i;
    s->known_mask = UINT8_C(0xff);
    s->epoch_id = UINT64_C(0x1020304050607080);
    s->generation = UINT64_C(17);
    for (i = 0u; i < 8u; ++i)
        s->value[i] = (uint16_t)(((uint16_t)family[i] << 8) | (uint16_t)(0x20u + i));
}

static adcmt7470_controller_arbiter_config config_make(uint64_t initial)
{
    adcmt7470_controller_arbiter_config c = { 0 };
    c.config_session.engine_id = UINT32_C(7470);
    c.config_session.instance_epoch_id = UINT64_C(0xABCDEF0123456789);
    c.config_session.initial_session_sequence = UINT64_C(9);
    shadow_fill(&c.config_session.initial_shadow);
    c.transaction.receiver_config.sample_rate_hz = UINT32_C(50000000);
    c.transaction.receiver_config.bit_rate_hz = UINT32_C(1500000);
    c.transaction.receiver_config.tolerance_ppm = UINT32_C(100000);
    c.transaction.receiver_config.framing_gap_half_ticks = UINT32_C(4);
    c.transaction.engine_id = UINT32_C(77);
    c.transaction.queued_result_enabled = 1u;
    c.initial_coordinate = initial;
    return c;
}

static int init_arbiter(adcmt7470_controller_arbiter *a, uint64_t initial)
{
    adcmt7470_controller_arbiter_config c = config_make(initial);
    adcmt7470_controller_arbiter zero = { 0 };
    *a = zero;
    return adcmt7470_controller_arbiter_init(a, &c) == ADCMT7470_CONTROLLER_ARBITER_OK;
}

static void echo_config(const adcmt7470_config_emission_batch *b,
                        adcmt7470_config_emission_receipt *r)
{
    r->ticket = b->ticket;
    memcpy(r->wire_contract_sha256, b->wire_contract_sha256,
           ADCMT7470_CONFIG_EMISSION_WIRE_SHA256_SIZE);
    r->transitions = b->transitions;
    r->start_coordinate = b->start_coordinate;
    r->required_end_coordinate = b->required_end_coordinate;
    r->initial_level = b->initial_level;
    r->final_level = b->final_level;
    r->observed_start_coordinate = b->start_coordinate;
    r->observed_end_coordinate = b->required_end_coordinate;
}

static int same_shadow(const adcmt7470_recipe_shadow *a,
                       const adcmt7470_recipe_shadow *b)
{
    size_t i;
    if (a->known_mask != b->known_mask || a->epoch_id != b->epoch_id ||
        a->generation != b->generation) return 0;
    for (i = 0u; i < 8u; ++i)
        if (a->value[i] != b->value[i]) return 0;
    return 1;
}

static int same_vector(const adcmt7470_transition_vector *a,
                       const adcmt7470_transition_vector *b)
{
    size_t i;
    if (a->count != b->count) return 0;
    for (i = 0u; i < a->count; ++i)
        if (a->ticks[i] != b->ticks[i]) return 0;
    return 1;
}

static uint64_t samples(uint64_t ticks)
{
    return (ticks * UINT64_C(50000000) + UINT64_C(1500000)) /
           UINT64_C(3000000);
}

static int deliver(adcmt7470_controller_arbiter *a,
                   adcmt7470_edge_line_kind line,
                   const adcmt7470_transition_vector *vector, uint64_t base)
{
    size_t i;
    uint64_t first = base + samples(4u);
    uint64_t first_tick = vector->ticks[0];
    CHECK(adcmt7470_controller_arbiter_transaction_arm_receive_idle(a, line, base) ==
          ADCMT7470_CONTROLLER_ARBITER_OK);
    for (i = 0u; i < vector->count; ++i) {
        CHECK(adcmt7470_controller_arbiter_transaction_push_edge(
                  a, line, first + samples((uint64_t)vector->ticks[i] - first_tick),
                  (uint8_t)(i & 1u)) == ADCMT7470_CONTROLLER_ARBITER_OK);
    }
    return adcmt7470_controller_arbiter_transaction_finish_frame(
               a, line, a->transaction.receiver.last_sample + samples(4u)) ==
           ADCMT7470_CONTROLLER_ARBITER_COMPLETE;
}

static int all_config_routes(void)
{
    unsigned selector, range, total = 0u;
    for (selector = 0u; selector < 3u; ++selector) {
        unsigned limit = selector == 0u ? 5u : 7u;
        for (range = 0u; range < limit; ++range) {
            adcmt7470_controller_arbiter a;
            adcmt7470_config_emission_batch b;
            adcmt7470_config_emission_receipt receipt;
            adcmt7470_config_completion completion;
            adcmt7470_recipe expected;
            adcmt7470_recipe_shadow before;
            uint64_t coordinate = UINT64_C(1000);
            unsigned index = 0u;
            CHECK(init_arbiter(&a, coordinate));
            before = a.config_adapter.session.shadow;
            CHECK(adcmt7470_recipe_compile((adcmt7470_recipe_selector)selector,
                                           (uint8_t)range, &before, &expected) ==
                  ADCMT7470_RECIPE_CONFIG_ONLY);
            CHECK(adcmt7470_controller_arbiter_config_begin(
                      &a, (adcmt7470_recipe_selector)selector, (uint8_t)range,
                      UINT64_C(0x10000) + total) == ADCMT7470_CONTROLLER_ARBITER_OK);
            while (index < expected.word_count) {
                adcmt7470_transition_vector direct;
                uint16_t decoded = 0u;
                CHECK(adcmt7470_controller_arbiter_config_next_batch(&a, coordinate, &b) ==
                      ADCMT7470_CONTROLLER_ARBITER_OK);
                CHECK(b.ticket.word_index == index && b.ticket.word_count == expected.word_count);
                CHECK(b.ticket.word == expected.words[index].word);
                CHECK(adcmt7470_cmdt16_encode(b.ticket.word, &direct) == ADCMT7470_WIRE_OK);
                CHECK(same_vector(&direct, &b.transitions));
                CHECK(adcmt7470_cmdt16_decode(&b.transitions, &decoded) == ADCMT7470_WIRE_OK);
                CHECK(decoded == b.ticket.word);
                echo_config(&b, &receipt);
                CHECK(adcmt7470_controller_arbiter_config_accept_receipt(&a, &receipt) ==
                      (index + 1u == expected.word_count ?
                       ADCMT7470_CONTROLLER_ARBITER_COMPLETE :
                       ADCMT7470_CONTROLLER_ARBITER_OK));
                CHECK(a.coordinate_watermark == b.required_end_coordinate);
                coordinate = b.required_end_coordinate + 5u;
                ++index;
                ++total;
            }
            CHECK(a.state == ADCMT7470_CONTROLLER_ARBITER_CONFIG_COMPLETION_PENDING);
            CHECK(same_shadow(&a.config_adapter.session.shadow, &before) == 0);
            CHECK(adcmt7470_controller_arbiter_config_take_completion(&a, &completion));
            CHECK(completion.confidence == ADCMT7470_CONFIG_REPORTED_FULL_EMISSION_NO_ACK);
            CHECK(completion.committed_shadow.generation == before.generation + 1u);
            CHECK(a.state == ADCMT7470_CONTROLLER_ARBITER_READY);
            CHECK(!adcmt7470_controller_arbiter_config_take_completion(&a, &completion));
        }
    }
    return total == 180u;
}

static int one_transaction(adcmt7470_transaction_kind kind)
{
    adcmt7470_controller_arbiter a;
    adcmt7470_transaction_ticket ticket;
    adcmt7470_transaction_result result;
    adcmt7470_transition_vector vector;
    uint64_t start = UINT64_C(100);
    uint64_t end = UINT64_C(105);
    uint16_t echo = kind == ADCMT7470_TRANSACTION_LOOPBACK_STDT ? UINT16_C(0x55aa) : 0u;
    adcmt7470_edge_line_kind line =
        (kind == ADCMT7470_TRANSACTION_CONVERSION_ADDT ||
         kind == ADCMT7470_TRANSACTION_QUEUED_RESULT_ADDT) ?
        ADCMT7470_EDGE_LINE_ADDT : ADCMT7470_EDGE_LINE_STDT;
    CHECK(init_arbiter(&a, start));
    CHECK(adcmt7470_controller_arbiter_transaction_begin(
              &a, kind, UINT64_C(0x9876), echo, start, end, &ticket) ==
          ADCMT7470_CONTROLLER_ARBITER_OK);
    CHECK(a.state == ADCMT7470_CONTROLLER_ARBITER_TRANSACTION_ACTIVE);
    CHECK(adcmt7470_controller_arbiter_transaction_receipt(&a, &ticket, start, end) ==
          ADCMT7470_CONTROLLER_ARBITER_OK);
    CHECK(a.coordinate_watermark == end);
    if (line == ADCMT7470_EDGE_LINE_ADDT)
        CHECK(adcmt7470_addt32_encode(UINT32_C(0x10203040), &vector) == ADCMT7470_WIRE_OK);
    else
        CHECK(adcmt7470_stdt16_encode(kind == ADCMT7470_TRANSACTION_LOOPBACK_STDT ?
                                     echo : UINT16_C(0x8103), &vector) == ADCMT7470_WIRE_OK);
    CHECK(deliver(&a, line, &vector, end));
    CHECK(a.state == ADCMT7470_CONTROLLER_ARBITER_TRANSACTION_RESULT_PENDING);
    CHECK(adcmt7470_controller_arbiter_transaction_take_result(&a, &result));
    CHECK(result.kind == kind);
    CHECK(result.value == (line == ADCMT7470_EDGE_LINE_ADDT ?
                           UINT32_C(0x10203040) :
                           (uint32_t)(kind == ADCMT7470_TRANSACTION_LOOPBACK_STDT ?
                                      echo : UINT16_C(0x8103))));
    CHECK(a.state == ADCMT7470_CONTROLLER_ARBITER_READY);
    CHECK(!adcmt7470_controller_arbiter_transaction_take_result(&a, &result));
    return 1;
}

static int transaction_kinds(void)
{
    return one_transaction(ADCMT7470_TRANSACTION_CONVERSION_ADDT) &&
           one_transaction(ADCMT7470_TRANSACTION_QUEUED_RESULT_ADDT) &&
           one_transaction(ADCMT7470_TRANSACTION_STATUS_STDT) &&
           one_transaction(ADCMT7470_TRANSACTION_LOOPBACK_STDT);
}

static int state_exclusion_and_pending_barriers(void)
{
    adcmt7470_controller_arbiter a, snapshot;
    adcmt7470_config_emission_batch batch;
    adcmt7470_config_emission_receipt receipt;
    adcmt7470_config_completion completion;
    adcmt7470_transaction_ticket ticket;
    adcmt7470_transaction_result result;
    adcmt7470_transition_vector vector;
    CHECK(init_arbiter(&a, 100u));
    CHECK(adcmt7470_controller_arbiter_config_begin(
              &a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONTROLLER_ARBITER_OK);
    snapshot = a;
    CHECK(adcmt7470_controller_arbiter_transaction_begin(
              &a, ADCMT7470_TRANSACTION_STATUS_STDT, 2u, 0u, 100u, 100u, &ticket) ==
          ADCMT7470_CONTROLLER_ARBITER_REJECTED);
    CHECK(memcmp(&a, &snapshot, sizeof(a)) == 0);
    CHECK(adcmt7470_controller_arbiter_config_next_batch(&a, 100u, &batch) ==
          ADCMT7470_CONTROLLER_ARBITER_OK);
    do {
        echo_config(&batch, &receipt);
        if (adcmt7470_controller_arbiter_config_accept_receipt(&a, &receipt) ==
            ADCMT7470_CONTROLLER_ARBITER_COMPLETE) break;
        CHECK(adcmt7470_controller_arbiter_config_next_batch(
                  &a, receipt.observed_end_coordinate + 1u, &batch) ==
              ADCMT7470_CONTROLLER_ARBITER_OK);
    } while (1);
    snapshot = a;
    CHECK(adcmt7470_controller_arbiter_transaction_begin(
              &a, ADCMT7470_TRANSACTION_STATUS_STDT, 2u, 0u,
              a.coordinate_watermark, a.coordinate_watermark, &ticket) ==
          ADCMT7470_CONTROLLER_ARBITER_REJECTED);
    CHECK(memcmp(&a, &snapshot, sizeof(a)) == 0);
    CHECK(adcmt7470_controller_arbiter_config_take_completion(&a, &completion));

    CHECK(adcmt7470_controller_arbiter_transaction_begin(
              &a, ADCMT7470_TRANSACTION_STATUS_STDT, 3u, 0u,
              a.coordinate_watermark, a.coordinate_watermark, &ticket) ==
          ADCMT7470_CONTROLLER_ARBITER_OK);
    snapshot = a;
    CHECK(adcmt7470_controller_arbiter_config_begin(
              &a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 4u) ==
          ADCMT7470_CONTROLLER_ARBITER_REJECTED);
    CHECK(memcmp(&a, &snapshot, sizeof(a)) == 0);
    CHECK(adcmt7470_controller_arbiter_transaction_receipt(
              &a, &ticket, a.coordinate_watermark, a.coordinate_watermark) ==
          ADCMT7470_CONTROLLER_ARBITER_OK);
    CHECK(adcmt7470_stdt16_encode(UINT16_C(0x8003), &vector) == ADCMT7470_WIRE_OK);
    CHECK(deliver(&a, ADCMT7470_EDGE_LINE_STDT, &vector, a.coordinate_watermark));
    snapshot = a;
    CHECK(adcmt7470_controller_arbiter_config_begin(
              &a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 5u) ==
          ADCMT7470_CONTROLLER_ARBITER_REJECTED);
    CHECK(memcmp(&a, &snapshot, sizeof(a)) == 0);
    CHECK(adcmt7470_controller_arbiter_transaction_take_result(&a, &result));
    return 1;
}

static int wrong_state_api_matrix(void)
{
    adcmt7470_controller_arbiter a, snapshot;
    adcmt7470_config_emission_batch batch;
    adcmt7470_config_emission_receipt receipt = { 0 };
    adcmt7470_config_completion completion;
    adcmt7470_transaction_ticket ticket = { 0 };
    adcmt7470_transaction_result result;
    CHECK(init_arbiter(&a, 100u));
    EXPECT_REJECT_UNCHANGED(a, snapshot,
        adcmt7470_controller_arbiter_config_next_batch(&a, 100u, &batch));
    EXPECT_REJECT_UNCHANGED(a, snapshot,
        adcmt7470_controller_arbiter_config_accept_receipt(&a, &receipt));
    EXPECT_REJECT_UNCHANGED(a, snapshot,
        adcmt7470_controller_arbiter_config_cancel(&a));
    EXPECT_REJECT_UNCHANGED(a, snapshot,
        adcmt7470_controller_arbiter_config_timeout(&a, 100u));
    EXPECT_ZERO_UNCHANGED(a, snapshot,
        adcmt7470_controller_arbiter_config_take_completion(&a, &completion));
    EXPECT_REJECT_UNCHANGED(a, snapshot,
        adcmt7470_controller_arbiter_transaction_receipt(&a, &ticket, 100u, 100u));
    EXPECT_REJECT_UNCHANGED(a, snapshot,
        adcmt7470_controller_arbiter_transaction_arm_receive_idle(
            &a, ADCMT7470_EDGE_LINE_STDT, 100u));
    EXPECT_REJECT_UNCHANGED(a, snapshot,
        adcmt7470_controller_arbiter_transaction_push_edge(
            &a, ADCMT7470_EDGE_LINE_STDT, 100u, 0u));
    EXPECT_REJECT_UNCHANGED(a, snapshot,
        adcmt7470_controller_arbiter_transaction_finish_frame(
            &a, ADCMT7470_EDGE_LINE_STDT, 100u));
    EXPECT_REJECT_UNCHANGED(a, snapshot,
        adcmt7470_controller_arbiter_transaction_timeout(&a, 100u));
    EXPECT_ZERO_UNCHANGED(a, snapshot,
        adcmt7470_controller_arbiter_transaction_take_result(&a, &result));

    CHECK(adcmt7470_controller_arbiter_config_begin(
              &a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONTROLLER_ARBITER_OK);
    EXPECT_REJECT_UNCHANGED(a, snapshot,
        adcmt7470_controller_arbiter_transaction_begin(
            &a, ADCMT7470_TRANSACTION_STATUS_STDT, 2u, 0u, 100u, 100u, &ticket));
    EXPECT_REJECT_UNCHANGED(a, snapshot,
        adcmt7470_controller_arbiter_transaction_receipt(&a, &ticket, 100u, 100u));
    EXPECT_REJECT_UNCHANGED(a, snapshot,
        adcmt7470_controller_arbiter_transaction_arm_receive_idle(
            &a, ADCMT7470_EDGE_LINE_STDT, 100u));
    EXPECT_REJECT_UNCHANGED(a, snapshot,
        adcmt7470_controller_arbiter_transaction_push_edge(
            &a, ADCMT7470_EDGE_LINE_STDT, 100u, 0u));
    EXPECT_REJECT_UNCHANGED(a, snapshot,
        adcmt7470_controller_arbiter_transaction_finish_frame(
            &a, ADCMT7470_EDGE_LINE_STDT, 100u));
    EXPECT_REJECT_UNCHANGED(a, snapshot,
        adcmt7470_controller_arbiter_transaction_timeout(&a, 100u));
    EXPECT_ZERO_UNCHANGED(a, snapshot,
        adcmt7470_controller_arbiter_transaction_take_result(&a, &result));
    CHECK(adcmt7470_controller_arbiter_config_cancel(&a) ==
          ADCMT7470_CONTROLLER_ARBITER_OK);

    CHECK(adcmt7470_controller_arbiter_transaction_begin(
              &a, ADCMT7470_TRANSACTION_STATUS_STDT, 3u, 0u, 100u, 100u, &ticket) ==
          ADCMT7470_CONTROLLER_ARBITER_OK);
    EXPECT_REJECT_UNCHANGED(a, snapshot,
        adcmt7470_controller_arbiter_config_begin(
            &a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 4u));
    EXPECT_REJECT_UNCHANGED(a, snapshot,
        adcmt7470_controller_arbiter_config_next_batch(&a, 100u, &batch));
    EXPECT_REJECT_UNCHANGED(a, snapshot,
        adcmt7470_controller_arbiter_config_accept_receipt(&a, &receipt));
    EXPECT_REJECT_UNCHANGED(a, snapshot,
        adcmt7470_controller_arbiter_config_cancel(&a));
    EXPECT_REJECT_UNCHANGED(a, snapshot,
        adcmt7470_controller_arbiter_config_timeout(&a, 100u));
    EXPECT_ZERO_UNCHANGED(a, snapshot,
        adcmt7470_controller_arbiter_config_take_completion(&a, &completion));
    return 1;
}

static int watermark_and_receipt_guards(void)
{
    adcmt7470_controller_arbiter a, snapshot;
    adcmt7470_config_emission_batch batch;
    adcmt7470_config_emission_receipt receipt;
    adcmt7470_transaction_ticket ticket, changed;
    CHECK(init_arbiter(&a, 100u));
    CHECK(adcmt7470_controller_arbiter_config_begin(
              &a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONTROLLER_ARBITER_OK);
    snapshot = a;
    CHECK(adcmt7470_controller_arbiter_config_next_batch(&a, 99u, &batch) ==
          ADCMT7470_CONTROLLER_ARBITER_REJECTED);
    CHECK(memcmp(&a, &snapshot, sizeof(a)) == 0);

    CHECK(init_arbiter(&a, 100u));
    CHECK(adcmt7470_controller_arbiter_transaction_begin(
              &a, ADCMT7470_TRANSACTION_STATUS_STDT, 1u, 0u, 100u, 105u, &ticket) ==
          ADCMT7470_CONTROLLER_ARBITER_OK);
    changed = ticket;
    ++changed.sequence;
    CHECK(adcmt7470_controller_arbiter_transaction_receipt(&a, &changed, 100u, 105u) ==
          ADCMT7470_CONTROLLER_ARBITER_FAULT);
    CHECK(a.fault.domain == ADCMT7470_CONTROLLER_FAULT_DOMAIN_TRANSACTION &&
          a.fault.transaction_reason == ADCMT7470_TRANSACTION_REASON_RECEIPT_TICKET);

    CHECK(init_arbiter(&a, 100u));
    CHECK(adcmt7470_controller_arbiter_config_begin(
              &a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONTROLLER_ARBITER_OK);
    CHECK(adcmt7470_controller_arbiter_config_next_batch(&a, 100u, &batch) ==
          ADCMT7470_CONTROLLER_ARBITER_OK);
    echo_config(&batch, &receipt);
    receipt.ticket.word ^= UINT16_C(1);
    CHECK(adcmt7470_controller_arbiter_config_accept_receipt(&a, &receipt) ==
          ADCMT7470_CONTROLLER_ARBITER_FAULT);
    CHECK(a.fault.domain == ADCMT7470_CONTROLLER_FAULT_DOMAIN_CONFIG &&
          a.fault.config_reason == ADCMT7470_CONFIG_REASON_TICKET_MISMATCH &&
          a.config_adapter.session.shadow.known_mask == 0u);

    /* A correct config receipt with stale observed coordinates must retain
     * v65/v64 terminal semantics, not become a retryable arbiter reject. */
    CHECK(init_arbiter(&a, 100u));
    CHECK(adcmt7470_controller_arbiter_config_begin(
              &a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 2u) == ADCMT7470_CONTROLLER_ARBITER_OK);
    CHECK(adcmt7470_controller_arbiter_config_next_batch(&a, 100u, &batch) ==
          ADCMT7470_CONTROLLER_ARBITER_OK);
    echo_config(&batch, &receipt);
    receipt.observed_start_coordinate = 99u;
    CHECK(adcmt7470_controller_arbiter_config_accept_receipt(&a, &receipt) ==
          ADCMT7470_CONTROLLER_ARBITER_FAULT);
    CHECK(a.fault.domain == ADCMT7470_CONTROLLER_FAULT_DOMAIN_CONFIG &&
          a.fault.config_reason == ADCMT7470_CONFIG_REASON_RECEIPT_COORDINATE);

    /* V62 owns fault ordering for a receipt that is both rewound and carries
     * a mismatched ticket; the arbiter must not preflight either condition. */
    CHECK(init_arbiter(&a, 100u));
    CHECK(adcmt7470_controller_arbiter_transaction_begin(
              &a, ADCMT7470_TRANSACTION_STATUS_STDT, 3u, 0u, 100u, 105u, &ticket) ==
          ADCMT7470_CONTROLLER_ARBITER_OK);
    changed = ticket;
    ++changed.sequence;
    CHECK(adcmt7470_controller_arbiter_transaction_receipt(&a, &changed, 99u, 104u) ==
          ADCMT7470_CONTROLLER_ARBITER_FAULT);
    CHECK(a.fault.domain == ADCMT7470_CONTROLLER_FAULT_DOMAIN_TRANSACTION &&
          a.fault.transaction_reason == ADCMT7470_TRANSACTION_REASON_RECEIPT_TICKET);

    CHECK(init_arbiter(&a, 100u));
    CHECK(adcmt7470_controller_arbiter_transaction_begin(
              &a, ADCMT7470_TRANSACTION_STATUS_STDT, 4u, 0u, 100u, 105u, &ticket) ==
          ADCMT7470_CONTROLLER_ARBITER_OK);
    CHECK(adcmt7470_controller_arbiter_transaction_receipt(&a, &ticket, 99u, 104u) ==
          ADCMT7470_CONTROLLER_ARBITER_FAULT);
    CHECK(a.fault.domain == ADCMT7470_CONTROLLER_FAULT_DOMAIN_TRANSACTION &&
          a.fault.transaction_reason == ADCMT7470_TRANSACTION_REASON_STALE_SAMPLE);
    return 1;
}

static int timeout_and_getters(void)
{
    adcmt7470_controller_arbiter a, snapshot;
    adcmt7470_config_emission_adapter config_child;
    adcmt7470_transaction_fsm transaction_child;
    adcmt7470_config_emission_batch batch;
    adcmt7470_transaction_ticket ticket;
    adcmt7470_transition_vector vector;
    adcmt7470_controller_arbiter_fault fault;
    uint64_t watermark = 0u;
    uint64_t first_edge;
    CHECK(init_arbiter(&a, 100u));
    CHECK(adcmt7470_controller_arbiter_get_watermark(&a, &watermark) && watermark == 100u);
    CHECK(!adcmt7470_controller_arbiter_get_fault(&a, &fault));
    CHECK(adcmt7470_controller_arbiter_config_begin(
              &a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONTROLLER_ARBITER_OK);
    CHECK(adcmt7470_controller_arbiter_config_next_batch(&a, 100u, &batch) ==
          ADCMT7470_CONTROLLER_ARBITER_OK);
    CHECK(adcmt7470_controller_arbiter_config_timeout(&a, 100u) ==
          ADCMT7470_CONTROLLER_ARBITER_FAULT);
    CHECK(adcmt7470_controller_arbiter_get_fault(&a, &fault));
    CHECK(fault.domain == ADCMT7470_CONTROLLER_FAULT_DOMAIN_CONFIG &&
          fault.reason == ADCMT7470_CONTROLLER_REASON_CHILD_FAULT &&
          fault.config_reason == ADCMT7470_CONFIG_REASON_TIMEOUT);

    /* A published CONFIG start is a private in-flight floor; the public
     * getter still reports committed progress only. */
    CHECK(init_arbiter(&a, 100u));
    CHECK(adcmt7470_controller_arbiter_config_begin(
              &a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 11u) ==
          ADCMT7470_CONTROLLER_ARBITER_OK);
    CHECK(adcmt7470_controller_arbiter_config_next_batch(&a, 1000u, &batch) ==
          ADCMT7470_CONTROLLER_ARBITER_OK);
    CHECK(adcmt7470_controller_arbiter_get_watermark(&a, &watermark) && watermark == 100u);
    snapshot = a;
    CHECK(adcmt7470_controller_arbiter_config_timeout(&a, 999u) ==
          ADCMT7470_CONTROLLER_ARBITER_REJECTED);
    CHECK(memcmp(&a, &snapshot, sizeof(a)) == 0);
    CHECK(adcmt7470_controller_arbiter_latch_external_fault(&a, 999u) ==
          ADCMT7470_CONTROLLER_ARBITER_REJECTED);
    CHECK(memcmp(&a, &snapshot, sizeof(a)) == 0);
    CHECK(adcmt7470_controller_arbiter_latch_external_fault(&a, 1000u) ==
          ADCMT7470_CONTROLLER_ARBITER_FAULT);
    CHECK(adcmt7470_controller_arbiter_get_fault(&a, &fault) &&
          fault.domain == ADCMT7470_CONTROLLER_FAULT_DOMAIN_ARBITER &&
          fault.coordinate == 1000u);

    CHECK(init_arbiter(&a, 100u));
    CHECK(adcmt7470_controller_arbiter_config_begin(
              &a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 12u) ==
          ADCMT7470_CONTROLLER_ARBITER_OK);
    CHECK(adcmt7470_controller_arbiter_config_next_batch(&a, 1000u, &batch) ==
          ADCMT7470_CONTROLLER_ARBITER_OK);
    CHECK(adcmt7470_controller_arbiter_config_timeout(&a, 1000u) ==
          ADCMT7470_CONTROLLER_ARBITER_FAULT);
    CHECK(adcmt7470_controller_arbiter_get_fault(&a, &fault) &&
          fault.domain == ADCMT7470_CONTROLLER_FAULT_DOMAIN_CONFIG &&
          fault.coordinate == 1000u &&
          fault.config_reason == ADCMT7470_CONFIG_REASON_TIMEOUT);

    CHECK(init_arbiter(&a, 100u));
    CHECK(adcmt7470_controller_arbiter_transaction_begin(
              &a, ADCMT7470_TRANSACTION_STATUS_STDT, 2u, 0u, 100u, 105u, &ticket) ==
          ADCMT7470_CONTROLLER_ARBITER_OK);
    CHECK(adcmt7470_controller_arbiter_transaction_receipt(&a, &ticket, 100u, 105u) ==
          ADCMT7470_CONTROLLER_ARBITER_OK);
    CHECK(adcmt7470_controller_arbiter_transaction_timeout(&a, 106u) ==
          ADCMT7470_CONTROLLER_ARBITER_FAULT);
    CHECK(adcmt7470_controller_arbiter_get_fault(&a, &fault));
    CHECK(fault.domain == ADCMT7470_CONTROLLER_FAULT_DOMAIN_TRANSACTION &&
          fault.reason == ADCMT7470_CONTROLLER_REASON_CHILD_FAULT &&
          fault.transaction_reason == ADCMT7470_TRANSACTION_REASON_TIMEOUT);

    /* v62's stricter private edge watermark also rejects a rewind unchanged. */
    CHECK(init_arbiter(&a, 100u));
    CHECK(adcmt7470_controller_arbiter_transaction_begin(
              &a, ADCMT7470_TRANSACTION_STATUS_STDT, 3u, 0u, 100u, 105u, &ticket) ==
          ADCMT7470_CONTROLLER_ARBITER_OK);
    CHECK(adcmt7470_controller_arbiter_transaction_receipt(&a, &ticket, 100u, 105u) ==
          ADCMT7470_CONTROLLER_ARBITER_OK);
    CHECK(adcmt7470_controller_arbiter_transaction_arm_receive_idle(
              &a, ADCMT7470_EDGE_LINE_STDT, 105u) == ADCMT7470_CONTROLLER_ARBITER_OK);
    CHECK(adcmt7470_stdt16_encode(UINT16_C(0x8003), &vector) == ADCMT7470_WIRE_OK);
    first_edge = 105u + samples(4u);
    CHECK(adcmt7470_controller_arbiter_transaction_push_edge(
              &a, ADCMT7470_EDGE_LINE_STDT, first_edge, 0u) ==
          ADCMT7470_CONTROLLER_ARBITER_OK);
    snapshot = a;
    CHECK(adcmt7470_controller_arbiter_latch_external_fault(&a, first_edge - 1u) ==
          ADCMT7470_CONTROLLER_ARBITER_REJECTED);
    CHECK(memcmp(&a, &snapshot, sizeof(a)) == 0);
    CHECK(adcmt7470_controller_arbiter_get_watermark(&a, &watermark) && watermark == 105u);
    config_child = a.config_adapter;
    transaction_child = a.transaction;
    CHECK(adcmt7470_controller_arbiter_latch_external_fault(&a, first_edge) ==
          ADCMT7470_CONTROLLER_ARBITER_FAULT);
    CHECK(memcmp(&config_child, &a.config_adapter, sizeof(config_child)) == 0);
    CHECK(memcmp(&transaction_child, &a.transaction, sizeof(transaction_child)) == 0);
    CHECK(adcmt7470_controller_arbiter_get_fault(&a, &fault));
    CHECK(fault.prior_state == ADCMT7470_CONTROLLER_ARBITER_TRANSACTION_ACTIVE &&
          fault.domain == ADCMT7470_CONTROLLER_FAULT_DOMAIN_ARBITER &&
          fault.reason == ADCMT7470_CONTROLLER_REASON_EXTERNAL_FAULT &&
          fault.transaction_reason == ADCMT7470_TRANSACTION_REASON_NONE);
    return 1;
}

static int first_fault_copy_reinit_and_history(void)
{
    adcmt7470_controller_arbiter a, copy;
    adcmt7470_controller_arbiter_config c = config_make(100u);
    adcmt7470_config_emission_batch batch;
    adcmt7470_config_emission_receipt receipt;
    adcmt7470_config_completion saved;
    adcmt7470_config_emission_adapter child_before;
    adcmt7470_transaction_fsm txn_before;
    adcmt7470_controller_arbiter_fault first;
    adcmt7470_transaction_ticket ticket;
    CHECK(init_arbiter(&a, 100u));
    copy = a;
    CHECK(adcmt7470_controller_arbiter_latch_external_fault(&copy, 100u) ==
          ADCMT7470_CONTROLLER_ARBITER_REJECTED);
    CHECK(adcmt7470_controller_arbiter_init(&a, &c) ==
          ADCMT7470_CONTROLLER_ARBITER_REJECTED);

    child_before = a.config_adapter;
    txn_before = a.transaction;
    CHECK(adcmt7470_controller_arbiter_latch_external_fault(&a, 101u) ==
          ADCMT7470_CONTROLLER_ARBITER_FAULT);
    CHECK(a.fault.domain == ADCMT7470_CONTROLLER_FAULT_DOMAIN_ARBITER &&
          a.fault.reason == ADCMT7470_CONTROLLER_REASON_EXTERNAL_FAULT &&
          a.transaction.fault_reason == ADCMT7470_TRANSACTION_REASON_NONE);
    CHECK(memcmp(&child_before, &a.config_adapter, sizeof(child_before)) == 0);
    CHECK(memcmp(&txn_before, &a.transaction, sizeof(txn_before)) == 0);
    first = a.fault;
    CHECK(adcmt7470_controller_arbiter_get_fault(&a, &first));
    CHECK(adcmt7470_controller_arbiter_latch_external_fault(&a, 200u) ==
          ADCMT7470_CONTROLLER_ARBITER_FAULT);
    CHECK(memcmp(&first, &a.fault, sizeof(first)) == 0);
    CHECK(adcmt7470_controller_arbiter_config_begin(
              &a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) ==
          ADCMT7470_CONTROLLER_ARBITER_FAULT);
    CHECK(adcmt7470_controller_arbiter_transaction_begin(
              &a, ADCMT7470_TRANSACTION_STATUS_STDT, 1u, 0u, 200u, 200u, &ticket) ==
          ADCMT7470_CONTROLLER_ARBITER_FAULT);

    CHECK(init_arbiter(&a, 100u));
    CHECK(adcmt7470_controller_arbiter_config_begin(
              &a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 9u) == ADCMT7470_CONTROLLER_ARBITER_OK);
    CHECK(adcmt7470_controller_arbiter_config_next_batch(&a, 100u, &batch) ==
          ADCMT7470_CONTROLLER_ARBITER_OK);
    do {
        echo_config(&batch, &receipt);
        if (adcmt7470_controller_arbiter_config_accept_receipt(&a, &receipt) ==
            ADCMT7470_CONTROLLER_ARBITER_COMPLETE) break;
        CHECK(adcmt7470_controller_arbiter_config_next_batch(
                  &a, receipt.observed_end_coordinate + 1u, &batch) ==
              ADCMT7470_CONTROLLER_ARBITER_OK);
    } while (1);
    saved = a.config_adapter.session.completion;
    CHECK(a.config_adapter.session.completion_ready != 0u);
    CHECK(adcmt7470_controller_arbiter_latch_external_fault(
              &a, a.coordinate_watermark) == ADCMT7470_CONTROLLER_ARBITER_FAULT);
    CHECK(a.config_adapter.session.completion_ready != 0u);
    CHECK(memcmp(&saved, &a.config_adapter.session.completion, sizeof(saved)) == 0);
    CHECK(adcmt7470_controller_arbiter_config_begin(
              &a, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 10u) ==
          ADCMT7470_CONTROLLER_ARBITER_FAULT);
    return 1;
}

int main(void)
{
    return all_config_routes() && transaction_kinds() &&
           state_exclusion_and_pending_barriers() && wrong_state_api_matrix() &&
           watermark_and_receipt_guards() &&
           timeout_and_getters() && first_fault_copy_reinit_and_history() ? 0 : 1;
}
