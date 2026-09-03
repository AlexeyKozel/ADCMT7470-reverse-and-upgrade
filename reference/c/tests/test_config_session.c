#include <stdint.h>
#include <stddef.h>

#include "../adcmt7470_config_session.h"

#define CHECK(x) do { if (!(x)) return 0; } while (0)

static void fill_shadow(adcmt7470_recipe_shadow *shadow)
{
    static const uint8_t family[ADCMT7470_RECIPE_FAMILY_COUNT] =
        { 0x09u, 0x0Au, 0x0Bu, 0x0Cu, 0x10u, 0x11u, 0x12u, 0x13u };
    size_t i;
    shadow->known_mask = UINT8_C(0xFF);
    shadow->epoch_id = UINT64_C(0x1122334455667788);
    shadow->generation = UINT64_C(5);
    for (i = 0u; i < ADCMT7470_RECIPE_FAMILY_COUNT; ++i)
        shadow->value[i] = (uint16_t)(((uint16_t)family[i] << 8) | (uint16_t)(0x10u + i));
}

static adcmt7470_config_session_config config(void)
{
    adcmt7470_config_session_config value;
    static uint64_t next_epoch = UINT64_C(0x0123456789ABCDEF);
    value.engine_id = 7u;
    value.instance_epoch_id = next_epoch++;
    value.initial_session_sequence = 1u;
    fill_shadow(&value.initial_shadow);
    return value;
}

static int init_fresh(adcmt7470_config_session *session,
                      adcmt7470_config_session_config *cfg)
{
    adcmt7470_config_session zero = { 0 };
    *session = zero;
    *cfg = config();
    return adcmt7470_config_session_init(session, cfg) == ADCMT7470_CONFIG_SESSION_OK;
}

static int same_shadow(const adcmt7470_recipe_shadow *a, const adcmt7470_recipe_shadow *b)
{
    size_t i;
    if (a->known_mask != b->known_mask || a->epoch_id != b->epoch_id || a->generation != b->generation) return 0;
    for (i = 0u; i < ADCMT7470_RECIPE_FAMILY_COUNT; ++i) if (a->value[i] != b->value[i]) return 0;
    return 1;
}

static int same_ticket(const adcmt7470_config_ticket *a, const adcmt7470_config_ticket *b)
{
    size_t i;
    if (a->engine_id != b->engine_id || a->instance_epoch_id != b->instance_epoch_id ||
        a->session_sequence != b->session_sequence || a->operation_id != b->operation_id ||
        a->corpus_tag != b->corpus_tag || a->source_epoch_id != b->source_epoch_id ||
        a->source_generation != b->source_generation || a->target_generation != b->target_generation ||
        a->selector != b->selector || a->range_index != b->range_index ||
        a->word_index != b->word_index || a->word_count != b->word_count ||
        a->word != b->word || a->issued_coordinate != b->issued_coordinate ||
        a->required_end_coordinate != b->required_end_coordinate) return 0;
    for (i = 0u; i < ADCMT7470_CONFIG_CORPUS_SHA256_SIZE; ++i)
        if (a->corpus_sha256[i] != b->corpus_sha256[i]) return 0;
    return 1;
}

static int emit_all(adcmt7470_config_session *session, uint64_t base,
                    adcmt7470_config_completion *completion)
{
    adcmt7470_config_ticket ticket;
    adcmt7470_config_receipt receipt;
    adcmt7470_config_session_status status;
    do {
        CHECK(adcmt7470_config_session_next_issue(session, base, base + 1u, &ticket) == ADCMT7470_CONFIG_SESSION_OK);
        receipt.ticket = ticket;
        receipt.observed_start_coordinate = base;
        receipt.observed_end_coordinate = base + 1u;
        status = adcmt7470_config_session_accept_receipt(session, &receipt);
        ++base;
    } while (status == ADCMT7470_CONFIG_SESSION_OK);
    CHECK(status == ADCMT7470_CONFIG_SESSION_COMPLETE);
    CHECK(adcmt7470_config_session_take_completion(session, completion));
    return 1;
}

static int routes_and_words(void)
{
    adcmt7470_config_session session = { 0 };
    adcmt7470_config_session_config cfg = config();
    adcmt7470_recipe expected;
    adcmt7470_config_ticket ticket;
    adcmt7470_config_receipt receipt;
    adcmt7470_config_completion completion;
    unsigned int selector;
    uint8_t range;
    uint64_t coordinate = 0u;
    CHECK(init_fresh(&session, &cfg));
    for (selector = 0u; selector < 3u; ++selector) {
        uint8_t limit = selector == 0u ? 5u : 7u;
        for (range = 0u; range < limit; ++range) {
            uint8_t index;
            uint64_t session_sequence;
            CHECK(adcmt7470_config_session_begin(&session, (adcmt7470_recipe_selector)selector, range, coordinate) == ADCMT7470_CONFIG_SESSION_OK);
            CHECK(adcmt7470_recipe_compile((adcmt7470_recipe_selector)selector, range, &cfg.initial_shadow, &expected) == ADCMT7470_RECIPE_CONFIG_ONLY);
            for (index = 0u; index < expected.word_count; ++index) {
                CHECK(adcmt7470_config_session_next_issue(&session, coordinate, coordinate, &ticket) == ADCMT7470_CONFIG_SESSION_OK);
                if (index == 0u) session_sequence = ticket.session_sequence;
                else CHECK(ticket.session_sequence == session_sequence);
                CHECK(ticket.word_index == index && ticket.word_count == expected.word_count && ticket.word == expected.words[index].word);
                CHECK(ticket.corpus_tag == ADCMT7470_RECIPE_CORPUS_TAG && ticket.corpus_sha256[0] == 0x8Cu && ticket.corpus_sha256[31] == 0xD7u);
                receipt.ticket = ticket; receipt.observed_start_coordinate = coordinate; receipt.observed_end_coordinate = coordinate;
                if (index + 1u == expected.word_count) CHECK(adcmt7470_config_session_accept_receipt(&session, &receipt) == ADCMT7470_CONFIG_SESSION_COMPLETE);
                else CHECK(adcmt7470_config_session_accept_receipt(&session, &receipt) == ADCMT7470_CONFIG_SESSION_OK);
                ++coordinate;
            }
            CHECK(adcmt7470_config_session_take_completion(&session, &completion));
            CHECK(completion.confidence == ADCMT7470_CONFIG_REPORTED_FULL_EMISSION_NO_ACK && completion.committed_shadow.generation == cfg.initial_shadow.generation + 1u);
            CHECK(completion.committed_shadow.epoch_id == cfg.initial_shadow.epoch_id &&
                  completion.final_ticket.source_epoch_id == cfg.initial_shadow.epoch_id &&
                  completion.final_ticket.source_generation == cfg.initial_shadow.generation &&
                  completion.final_ticket.target_generation == completion.committed_shadow.generation);
            cfg.initial_shadow = completion.committed_shadow;
        }
    }
    return 1;
}

static int guards_and_commit(void)
{
    adcmt7470_config_session session = { 0 };
    adcmt7470_config_session_config cfg = config();
    adcmt7470_config_ticket ticket, saved;
    adcmt7470_config_receipt receipt;
    adcmt7470_config_completion completion;
    adcmt7470_recipe_shadow before, after;
    CHECK(init_fresh(&session, &cfg));
    CHECK(adcmt7470_config_session_begin(&session, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 9u) == ADCMT7470_CONFIG_SESSION_OK);
    CHECK(adcmt7470_config_session_get_shadow(&session, &before));
    CHECK(adcmt7470_config_session_cancel(&session) == ADCMT7470_CONFIG_SESSION_OK && session.state == ADCMT7470_CONFIG_SESSION_READY);
    CHECK(same_shadow(&before, &session.shadow));
    CHECK(adcmt7470_config_session_begin(&session, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 9u) == ADCMT7470_CONFIG_SESSION_OK);
    CHECK(adcmt7470_config_session_next_issue(&session, 10u, 11u, &ticket) == ADCMT7470_CONFIG_SESSION_OK);
    CHECK(ticket.session_sequence == 2u);
    saved = ticket;
    CHECK(adcmt7470_config_session_next_issue(&session, 12u, 12u, &ticket) == ADCMT7470_CONFIG_SESSION_REJECTED && ticket.session_sequence == saved.session_sequence);
    receipt.ticket = saved; receipt.observed_start_coordinate = 10u; receipt.observed_end_coordinate = 11u;
    CHECK(adcmt7470_config_session_accept_receipt(&session, &receipt) == ADCMT7470_CONFIG_SESSION_OK);
    CHECK(adcmt7470_config_session_get_shadow(&session, &after) && same_shadow(&before, &after));
    CHECK(adcmt7470_config_session_accept_receipt(&session, &receipt) == ADCMT7470_CONFIG_SESSION_FAULT);
    CHECK(session.shadow.known_mask == 0u && session.fault_reason == ADCMT7470_CONFIG_REASON_DUPLICATE_OR_STALE_RECEIPT);
    CHECK(init_fresh(&session, &cfg));
    CHECK(adcmt7470_config_session_begin(&session, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 3u) == ADCMT7470_CONFIG_SESSION_OK);
    CHECK(emit_all(&session, 0u, &completion));
    CHECK(!adcmt7470_config_session_take_completion(&session, &completion));
    CHECK(adcmt7470_config_session_begin(&session, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 4u) == ADCMT7470_CONFIG_SESSION_OK);
    for (ticket.word_index = 0u; ticket.word_index < 8u; ++ticket.word_index) {
        CHECK(adcmt7470_config_session_next_issue(&session, 100u + ticket.word_index,
              100u + ticket.word_index, &saved) == ADCMT7470_CONFIG_SESSION_OK);
        receipt.ticket = saved;
        receipt.observed_start_coordinate = saved.issued_coordinate;
        receipt.observed_end_coordinate = saved.required_end_coordinate;
        if (ticket.word_index == 7u) {
            CHECK(adcmt7470_config_session_accept_receipt(&session, &receipt) == ADCMT7470_CONFIG_SESSION_COMPLETE);
            CHECK(adcmt7470_config_session_accept_receipt(&session, &receipt) == ADCMT7470_CONFIG_SESSION_REJECTED &&
                  session.state == ADCMT7470_CONFIG_SESSION_COMMIT_RESULT_PENDING);
        } else CHECK(adcmt7470_config_session_accept_receipt(&session, &receipt) == ADCMT7470_CONFIG_SESSION_OK);
    }
    CHECK(adcmt7470_config_session_take_completion(&session, &completion));
    return 1;
}

static int tamper_and_faults(void)
{
    adcmt7470_config_session session = { 0 };
    adcmt7470_config_session_config cfg = config();
    adcmt7470_config_ticket ticket;
    adcmt7470_config_receipt receipt;
    size_t i;
    for (i = 0u; i < 32u; ++i) {
        CHECK(init_fresh(&session, &cfg));
        CHECK(adcmt7470_config_session_begin(&session, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONFIG_SESSION_OK);
        CHECK(adcmt7470_config_session_next_issue(&session, 0u, 0u, &ticket) == ADCMT7470_CONFIG_SESSION_OK);
        receipt.ticket = ticket; receipt.ticket.corpus_sha256[i] ^= 1u; receipt.observed_start_coordinate = 0u; receipt.observed_end_coordinate = 0u;
        CHECK(adcmt7470_config_session_accept_receipt(&session, &receipt) == ADCMT7470_CONFIG_SESSION_FAULT && session.shadow.known_mask == 0u);
    }
    for (i = 0u; i < 15u; ++i) {
        CHECK(init_fresh(&session, &cfg));
        CHECK(adcmt7470_config_session_begin(&session, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONFIG_SESSION_OK);
        CHECK(adcmt7470_config_session_next_issue(&session, 0u, 0u, &ticket) == ADCMT7470_CONFIG_SESSION_OK);
        receipt.ticket = ticket;
        receipt.observed_start_coordinate = 0u;
        receipt.observed_end_coordinate = 0u;
        switch (i) {
        case 0u: ++receipt.ticket.engine_id; break;
        case 1u: ++receipt.ticket.instance_epoch_id; break;
        case 2u: ++receipt.ticket.session_sequence; break;
        case 3u: ++receipt.ticket.operation_id; break;
        case 4u: ++receipt.ticket.corpus_tag; break;
        case 5u: ++receipt.ticket.source_epoch_id; break;
        case 6u: ++receipt.ticket.source_generation; break;
        case 7u: ++receipt.ticket.target_generation; break;
        case 8u: receipt.ticket.selector = ADCMT7470_RECIPE_SELECTOR_2W_OHM; break;
        case 9u: ++receipt.ticket.range_index; break;
        case 10u: ++receipt.ticket.word_index; break;
        case 11u: ++receipt.ticket.word_count; break;
        case 12u: ++receipt.ticket.word; break;
        case 13u: ++receipt.ticket.issued_coordinate; break;
        default: ++receipt.ticket.required_end_coordinate; break;
        }
        CHECK(adcmt7470_config_session_accept_receipt(&session, &receipt) == ADCMT7470_CONFIG_SESSION_FAULT &&
              session.fault_reason == ADCMT7470_CONFIG_REASON_TICKET_MISMATCH && session.shadow.known_mask == 0u);
    }
    CHECK(init_fresh(&session, &cfg));
    CHECK(adcmt7470_config_session_begin(&session, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONFIG_SESSION_OK);
    CHECK(adcmt7470_config_session_next_issue(&session, 10u, 12u, &ticket) == ADCMT7470_CONFIG_SESSION_OK);
    receipt.ticket = ticket; receipt.observed_start_coordinate = 9u; receipt.observed_end_coordinate = 12u;
    CHECK(adcmt7470_config_session_accept_receipt(&session, &receipt) == ADCMT7470_CONFIG_SESSION_FAULT && session.fault_reason == ADCMT7470_CONFIG_REASON_RECEIPT_COORDINATE);
    CHECK(init_fresh(&session, &cfg));
    CHECK(adcmt7470_config_session_begin(&session, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONFIG_SESSION_OK);
    CHECK(adcmt7470_config_session_next_issue(&session, 0u, 0u, &ticket) == ADCMT7470_CONFIG_SESSION_OK);
    CHECK(adcmt7470_config_session_timeout(&session) == ADCMT7470_CONFIG_SESSION_FAULT && session.fault_reason == ADCMT7470_CONFIG_REASON_TIMEOUT);
    CHECK(init_fresh(&session, &cfg));
    CHECK(adcmt7470_config_session_begin(&session, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONFIG_SESSION_OK);
    CHECK(adcmt7470_config_session_next_issue(&session, 0u, 0u, &ticket) == ADCMT7470_CONFIG_SESSION_OK);
    CHECK(adcmt7470_config_session_accept_receipt(&session, NULL) == ADCMT7470_CONFIG_SESSION_FAULT &&
          session.shadow.known_mask == 0u);
    CHECK(!adcmt7470_config_session_get_shadow(&session, &cfg.initial_shadow));
    return 1;
}

static int issue_position_and_state_guards(void)
{
    adcmt7470_config_session session = { 0 };
    adcmt7470_config_session_config cfg = config();
    adcmt7470_config_ticket ticket, rejected;
    adcmt7470_config_receipt receipt;
    uint8_t position;
    CHECK(init_fresh(&session, &cfg));
    rejected.session_sequence = UINT64_C(0x8877665544332211);
    CHECK(adcmt7470_config_session_accept_receipt(&session, NULL) == ADCMT7470_CONFIG_SESSION_REJECTED);
    CHECK(adcmt7470_config_session_next_issue(&session, 0u, 0u, &rejected) == ADCMT7470_CONFIG_SESSION_REJECTED &&
          rejected.session_sequence == UINT64_C(0x8877665544332211));
    for (position = 0u; position < 8u; ++position) {
        uint8_t index;
        CHECK(init_fresh(&session, &cfg));
        CHECK(adcmt7470_config_session_begin(&session, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, position) == ADCMT7470_CONFIG_SESSION_OK);
        for (index = 0u; index <= position; ++index) {
            CHECK(adcmt7470_config_session_next_issue(&session, index, index, &ticket) == ADCMT7470_CONFIG_SESSION_OK);
            if (index != position) {
                receipt.ticket = ticket; receipt.observed_start_coordinate = index; receipt.observed_end_coordinate = index;
                CHECK(adcmt7470_config_session_accept_receipt(&session, &receipt) == ADCMT7470_CONFIG_SESSION_OK);
            }
        }
        CHECK(adcmt7470_config_session_latch_external_fault(&session) == ADCMT7470_CONFIG_SESSION_FAULT &&
              session.shadow.known_mask == 0u && session.fault_reason == ADCMT7470_CONFIG_REASON_EXTERNAL_FAULT);
    }
    CHECK(init_fresh(&session, &cfg));
    CHECK(adcmt7470_config_session_begin(&session, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONFIG_SESSION_OK);
    CHECK(adcmt7470_config_session_next_issue(&session, 10u, 10u, &ticket) == ADCMT7470_CONFIG_SESSION_OK);
    receipt.ticket = ticket; receipt.observed_start_coordinate = 10u; receipt.observed_end_coordinate = 10u;
    CHECK(adcmt7470_config_session_accept_receipt(&session, &receipt) == ADCMT7470_CONFIG_SESSION_OK);
    rejected = ticket;
    CHECK(adcmt7470_config_session_next_issue(&session, 9u, 10u, &rejected) == ADCMT7470_CONFIG_SESSION_REJECTED &&
          rejected.session_sequence == ticket.session_sequence);
    CHECK(adcmt7470_config_session_finish(&session) == ADCMT7470_CONFIG_SESSION_FAULT &&
          session.fault_reason == ADCMT7470_CONFIG_REASON_INCOMPLETE_FINISH && session.shadow.known_mask == 0u);
    CHECK(init_fresh(&session, &cfg));
    CHECK(adcmt7470_config_session_begin(&session, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONFIG_SESSION_OK);
    CHECK(adcmt7470_config_session_next_issue(&session, 0u, 0u, &ticket) == ADCMT7470_CONFIG_SESSION_OK);
    CHECK(adcmt7470_config_session_cancel(&session) == ADCMT7470_CONFIG_SESSION_FAULT &&
          session.fault_reason == ADCMT7470_CONFIG_REASON_CANCELLED_AFTER_ISSUE && session.shadow.known_mask == 0u);
    return 1;
}

static int rejected_paths_and_coordinates(void)
{
    adcmt7470_config_session session = { 0 };
    adcmt7470_config_session_config cfg = config();
    adcmt7470_config_ticket ticket, sentinel;
    adcmt7470_config_receipt receipt;
    adcmt7470_recipe_shadow source;
    CHECK(init_fresh(&session, &cfg));
    source = session.shadow;
    CHECK(adcmt7470_config_session_begin(&session, (adcmt7470_recipe_selector)-1, 0u, 1u) == ADCMT7470_CONFIG_SESSION_REJECTED &&
          session.state == ADCMT7470_CONFIG_SESSION_READY && session.next_session_sequence == 1u && same_shadow(&source, &session.shadow));
    CHECK(adcmt7470_config_session_begin(&session, ADCMT7470_RECIPE_SELECTOR_DCV, 5u, 1u) == ADCMT7470_CONFIG_SESSION_REJECTED &&
          session.state == ADCMT7470_CONFIG_SESSION_READY && session.next_session_sequence == 1u);
    CHECK(adcmt7470_config_session_begin(&session, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONFIG_SESSION_OK &&
          session.active_session_sequence == 1u && session.next_session_sequence == 2u);
    CHECK(adcmt7470_config_session_begin(&session, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 2u) == ADCMT7470_CONFIG_SESSION_REJECTED &&
          session.operation_id == 1u && session.active_session_sequence == 1u);
    CHECK(adcmt7470_config_session_timeout(&session) == ADCMT7470_CONFIG_SESSION_REJECTED &&
          adcmt7470_config_session_finish(&session) == ADCMT7470_CONFIG_SESSION_REJECTED &&
          adcmt7470_config_session_latch_external_fault(&session) == ADCMT7470_CONFIG_SESSION_REJECTED);
    CHECK(adcmt7470_config_session_cancel(&session) == ADCMT7470_CONFIG_SESSION_OK);
    CHECK(adcmt7470_config_session_begin(&session, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 2u) == ADCMT7470_CONFIG_SESSION_OK);
    CHECK(adcmt7470_config_session_next_issue(&session, 10u, 12u, &ticket) == ADCMT7470_CONFIG_SESSION_OK && ticket.session_sequence == 2u);
    receipt.ticket = ticket; receipt.observed_start_coordinate = 10u; receipt.observed_end_coordinate = 9u;
    CHECK(adcmt7470_config_session_accept_receipt(&session, &receipt) == ADCMT7470_CONFIG_SESSION_FAULT &&
          session.fault_reason == ADCMT7470_CONFIG_REASON_RECEIPT_COORDINATE && session.shadow.known_mask == 0u);
    CHECK(init_fresh(&session, &cfg));
    CHECK(adcmt7470_config_session_begin(&session, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 2u) == ADCMT7470_CONFIG_SESSION_OK);
    CHECK(adcmt7470_config_session_next_issue(&session, 10u, 12u, &ticket) == ADCMT7470_CONFIG_SESSION_OK);
    receipt.ticket = ticket; receipt.observed_start_coordinate = 10u; receipt.observed_end_coordinate = 11u;
    CHECK(adcmt7470_config_session_accept_receipt(&session, &receipt) == ADCMT7470_CONFIG_SESSION_FAULT &&
          session.fault_reason == ADCMT7470_CONFIG_REASON_RECEIPT_COORDINATE);
    CHECK(init_fresh(&session, &cfg));
    CHECK(adcmt7470_config_session_begin(&session, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 2u) == ADCMT7470_CONFIG_SESSION_OK);
    CHECK(adcmt7470_config_session_next_issue(&session, 10u, 10u, &ticket) == ADCMT7470_CONFIG_SESSION_OK);
    receipt.ticket = ticket; receipt.observed_start_coordinate = 10u; receipt.observed_end_coordinate = 10u;
    CHECK(adcmt7470_config_session_accept_receipt(&session, &receipt) == ADCMT7470_CONFIG_SESSION_OK);
    sentinel = ticket;
    CHECK(adcmt7470_config_session_next_issue(&session, 9u, 10u, &sentinel) == ADCMT7470_CONFIG_SESSION_REJECTED &&
          same_ticket(&sentinel, &ticket));
    return 1;
}

static int init_and_exhaustion(void)
{
    adcmt7470_config_session session = { 0 };
    adcmt7470_config_session_config cfg = config();
    adcmt7470_config_ticket ticket;
    cfg.initial_shadow.known_mask = 0x7Fu;
    CHECK(adcmt7470_config_session_init(&session, &cfg) == ADCMT7470_CONFIG_SESSION_REJECTED);
    cfg = config(); cfg.initial_shadow.value[3] = 0x0D00u;
    CHECK(adcmt7470_config_session_init(&session, &cfg) == ADCMT7470_CONFIG_SESSION_REJECTED);
    cfg = config(); cfg.initial_session_sequence = UINT64_MAX;
    CHECK(adcmt7470_config_session_init(&session, &cfg) == ADCMT7470_CONFIG_SESSION_OK);
    CHECK(adcmt7470_config_session_begin(&session, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 1u) == ADCMT7470_CONFIG_SESSION_OK);
    CHECK(adcmt7470_config_session_next_issue(&session, 0u, 0u, &ticket) == ADCMT7470_CONFIG_SESSION_OK && ticket.session_sequence == UINT64_MAX && session.next_session_sequence == 0u);
    cfg = config(); cfg.initial_shadow.generation = UINT64_MAX;
    {
        adcmt7470_config_session zero = { 0 };
        session = zero;
    }
    CHECK(adcmt7470_config_session_init(&session, &cfg) == ADCMT7470_CONFIG_SESSION_OK);
    CHECK(adcmt7470_config_session_begin(&session, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 0u) == ADCMT7470_CONFIG_SESSION_REJECTED &&
          session.state == ADCMT7470_CONFIG_SESSION_READY);
    return 1;
}

static int one_shot_and_copy_boundary(void)
{
    adcmt7470_config_session session = { 0 };
    adcmt7470_config_session copied;
    adcmt7470_config_session_config cfg = config();
    adcmt7470_config_ticket ticket, out;
    adcmt7470_config_receipt receipt;
    adcmt7470_config_completion completion;
    adcmt7470_recipe_shadow source, shadow_out;
    adcmt7470_config_session_state state;
    adcmt7470_config_session_reason reason;
    CHECK(adcmt7470_config_session_init(&session, &cfg) == ADCMT7470_CONFIG_SESSION_OK);
    CHECK(adcmt7470_config_session_begin(&session, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 3u) == ADCMT7470_CONFIG_SESSION_OK);
    CHECK(adcmt7470_config_session_next_issue(&session, 0u, 0u, &ticket) == ADCMT7470_CONFIG_SESSION_OK);
    source = session.shadow;
    state = session.state;
    CHECK(adcmt7470_config_session_init(&session, &cfg) == ADCMT7470_CONFIG_SESSION_REJECTED &&
          session.state == state && same_shadow(&source, &session.shadow));
    copied = session;
    out = ticket;
    receipt.ticket = ticket;
    receipt.observed_start_coordinate = 0u;
    receipt.observed_end_coordinate = 0u;
    completion.confidence = ADCMT7470_CONFIG_CONFIDENCE_NONE;
    shadow_out = source;
    CHECK(adcmt7470_config_session_init(&copied, &cfg) == ADCMT7470_CONFIG_SESSION_REJECTED);
    CHECK(adcmt7470_config_session_begin(&copied, ADCMT7470_RECIPE_SELECTOR_DCV, 0u, 4u) == ADCMT7470_CONFIG_SESSION_REJECTED);
    CHECK(adcmt7470_config_session_next_issue(&copied, 1u, 1u, &out) == ADCMT7470_CONFIG_SESSION_REJECTED &&
          same_ticket(&out, &ticket));
    CHECK(adcmt7470_config_session_accept_receipt(&copied, &receipt) == ADCMT7470_CONFIG_SESSION_REJECTED);
    CHECK(adcmt7470_config_session_cancel(&copied) == ADCMT7470_CONFIG_SESSION_REJECTED &&
          adcmt7470_config_session_timeout(&copied) == ADCMT7470_CONFIG_SESSION_REJECTED &&
          adcmt7470_config_session_latch_external_fault(&copied) == ADCMT7470_CONFIG_SESSION_REJECTED &&
          adcmt7470_config_session_finish(&copied) == ADCMT7470_CONFIG_SESSION_REJECTED);
    CHECK(!adcmt7470_config_session_take_completion(&copied, &completion) &&
          completion.confidence == ADCMT7470_CONFIG_CONFIDENCE_NONE);
    CHECK(!adcmt7470_config_session_get_shadow(&copied, &shadow_out) && same_shadow(&shadow_out, &source));
    CHECK(copied.state == state && session.state == state && same_shadow(&session.shadow, &source));
    CHECK(adcmt7470_config_session_latch_external_fault(&session) == ADCMT7470_CONFIG_SESSION_FAULT);
    reason = session.fault_reason;
    CHECK(adcmt7470_config_session_init(&session, &cfg) == ADCMT7470_CONFIG_SESSION_REJECTED &&
          session.state == ADCMT7470_CONFIG_SESSION_FAULTED && session.fault_reason == reason &&
          session.shadow.known_mask == 0u);
    CHECK(adcmt7470_config_session_timeout(&session) == ADCMT7470_CONFIG_SESSION_FAULT &&
          session.fault_reason == reason);
    return 1;
}

int main(void)
{
    return (routes_and_words() && guards_and_commit() && tamper_and_faults() &&
            issue_position_and_state_guards() && rejected_paths_and_coordinates() &&
            init_and_exhaustion() && one_shot_and_copy_boundary()) ? 0 : 1;
}
