#include "adcmt7470_config_session.h"

#include <stddef.h>

static const uint8_t corpus_sha256[ADCMT7470_CONFIG_CORPUS_SHA256_SIZE] = {
    0x8Cu, 0x0Du, 0x0Au, 0xA2u, 0x1Au, 0xC5u, 0x01u, 0xB9u,
    0x37u, 0xE1u, 0x8Au, 0x45u, 0x67u, 0x54u, 0x1Cu, 0xECu,
    0x7Du, 0xC2u, 0x0Cu, 0xA9u, 0xD5u, 0x91u, 0xB3u, 0x7Cu,
    0xABu, 0x5Au, 0x53u, 0xDAu, 0xC1u, 0xA7u, 0x47u, 0xD7u
};

static const uint8_t expected_families[ADCMT7470_RECIPE_FAMILY_COUNT] = {
    0x09u, 0x0Au, 0x0Bu, 0x0Cu, 0x10u, 0x11u, 0x12u, 0x13u
};

static void clear_ticket(adcmt7470_config_ticket *ticket)
{
    size_t i;
    uint8_t *bytes = (uint8_t *)ticket;
    for (i = 0u; i < sizeof(*ticket); ++i) bytes[i] = 0u;
}

static void clear_fault(adcmt7470_config_fault *fault)
{
    size_t i;
    uint8_t *bytes = (uint8_t *)fault;
    for (i = 0u; i < sizeof(*fault); ++i) bytes[i] = 0u;
}

static void clear_completion(adcmt7470_config_completion *completion)
{
    size_t i;
    uint8_t *bytes = (uint8_t *)completion;
    for (i = 0u; i < sizeof(*completion); ++i) bytes[i] = 0u;
}

static void clear_session(adcmt7470_config_session *session)
{
    size_t i;
    uint8_t *bytes = (uint8_t *)session;
    for (i = 0u; i < sizeof(*session); ++i) bytes[i] = 0u;
}

static int valid_initial_shadow(const adcmt7470_recipe_shadow *shadow)
{
    size_t i;
    if (shadow == NULL || shadow->known_mask != UINT8_C(0xFF)) return 0;
    for (i = 0u; i < ADCMT7470_RECIPE_FAMILY_COUNT; ++i) {
        if ((uint8_t)(shadow->value[i] >> 8) != expected_families[i]) return 0;
    }
    return 1;
}

static int valid_binding(const adcmt7470_config_session *session)
{
    return session != NULL &&
           session->self_marker == ADCMT7470_CONFIG_SESSION_SELF_MARKER &&
           session->self_binding == session;
}

static int same_ticket(const adcmt7470_config_ticket *left,
                       const adcmt7470_config_ticket *right)
{
    size_t i;
    if (left->engine_id != right->engine_id ||
        left->instance_epoch_id != right->instance_epoch_id ||
        left->session_sequence != right->session_sequence ||
        left->operation_id != right->operation_id ||
        left->corpus_tag != right->corpus_tag ||
        left->source_epoch_id != right->source_epoch_id ||
        left->source_generation != right->source_generation ||
        left->target_generation != right->target_generation ||
        left->selector != right->selector || left->range_index != right->range_index ||
        left->word_index != right->word_index || left->word_count != right->word_count ||
        left->word != right->word || left->issued_coordinate != right->issued_coordinate ||
        left->required_end_coordinate != right->required_end_coordinate) return 0;
    for (i = 0u; i < ADCMT7470_CONFIG_CORPUS_SHA256_SIZE; ++i)
        if (left->corpus_sha256[i] != right->corpus_sha256[i]) return 0;
    return 1;
}

static adcmt7470_config_session_status fault(
    adcmt7470_config_session *session, adcmt7470_config_session_reason reason,
    const adcmt7470_config_receipt *receipt)
{
    if (session != NULL && session->state != ADCMT7470_CONFIG_SESSION_FAULTED) {
        session->fault_reason = reason;
        clear_fault(&session->fault);
        session->fault.prior_state = session->state;
        session->fault.reason = reason;
        session->fault.pending_ticket = session->pending_ticket;
        session->fault.has_pending_ticket =
            (uint8_t)(session->state == ADCMT7470_CONFIG_SESSION_RECEIPT_PENDING);
        if (receipt != NULL) {
            session->fault.offending_ticket = receipt->ticket;
            session->fault.observed_start_coordinate = receipt->observed_start_coordinate;
            session->fault.observed_end_coordinate = receipt->observed_end_coordinate;
            session->fault.has_offending_ticket = 1u;
            session->fault.has_receipt_coordinates = 1u;
        }
        session->shadow.known_mask = 0u;
        session->completion_ready = 0u;
        session->state = ADCMT7470_CONFIG_SESSION_FAULTED;
    }
    return ADCMT7470_CONFIG_SESSION_FAULT;
}

static int active_state(adcmt7470_config_session_state state)
{
    return state == ADCMT7470_CONFIG_SESSION_ISSUE_READY ||
           state == ADCMT7470_CONFIG_SESSION_RECEIPT_PENDING;
}

static void make_ticket(adcmt7470_config_session *session,
                        uint64_t issued_coordinate,
                        uint64_t required_end_coordinate,
                        adcmt7470_config_ticket *ticket)
{
    size_t i;
    const adcmt7470_recipe_word *word =
        &session->private_recipe.words[session->next_word_index];
    clear_ticket(ticket);
    ticket->engine_id = session->config.engine_id;
    ticket->instance_epoch_id = session->config.instance_epoch_id;
    ticket->session_sequence = session->active_session_sequence;
    ticket->operation_id = session->operation_id;
    for (i = 0u; i < ADCMT7470_CONFIG_CORPUS_SHA256_SIZE; ++i)
        ticket->corpus_sha256[i] = corpus_sha256[i];
    ticket->corpus_tag = ADCMT7470_RECIPE_CORPUS_TAG;
    ticket->source_epoch_id = session->private_recipe.source_shadow.epoch_id;
    ticket->source_generation = session->private_recipe.source_shadow.generation;
    ticket->target_generation = ticket->source_generation + UINT64_C(1);
    ticket->selector = session->private_recipe.selector;
    ticket->range_index = session->private_recipe.range_index;
    ticket->word_index = session->next_word_index;
    ticket->word_count = session->private_recipe.word_count;
    ticket->word = word->word;
    ticket->issued_coordinate = issued_coordinate;
    ticket->required_end_coordinate = required_end_coordinate;
}

adcmt7470_config_session_status adcmt7470_config_session_init(
    adcmt7470_config_session *session,
    const adcmt7470_config_session_config *config)
{
    adcmt7470_config_session temporary;
    if (session == NULL || config == NULL || session->self_binding != NULL ||
        session->self_marker != 0u || config->engine_id == 0u ||
        config->instance_epoch_id == 0u || config->initial_session_sequence == 0u ||
        !valid_initial_shadow(&config->initial_shadow))
        return ADCMT7470_CONFIG_SESSION_REJECTED;
    clear_session(&temporary);
    temporary.config = *config;
    temporary.state = ADCMT7470_CONFIG_SESSION_READY;
    temporary.fault_reason = ADCMT7470_CONFIG_REASON_NONE;
    clear_fault(&temporary.fault);
    temporary.fault.prior_state = ADCMT7470_CONFIG_SESSION_READY;
    temporary.fault.reason = ADCMT7470_CONFIG_REASON_NONE;
    temporary.shadow = config->initial_shadow;
    temporary.private_recipe.status = ADCMT7470_RECIPE_INVALID_ARGUMENT;
    temporary.private_recipe.word_count = 0u;
    temporary.private_recipe.selector = ADCMT7470_RECIPE_SELECTOR_DCV;
    temporary.private_recipe.range_index = 0u;
    temporary.private_recipe.corpus_tag = 0u;
    clear_ticket(&temporary.pending_ticket);
    clear_completion(&temporary.completion);
    temporary.next_session_sequence = config->initial_session_sequence;
    temporary.active_session_sequence = 0u;
    temporary.self_binding = session;
    temporary.self_marker = ADCMT7470_CONFIG_SESSION_SELF_MARKER;
    temporary.accepted_coordinate_watermark = 0u;
    temporary.operation_id = 0u;
    temporary.next_word_index = 0u;
    temporary.published_ticket = 0u;
    temporary.completion_ready = 0u;
    *session = temporary;
    return ADCMT7470_CONFIG_SESSION_OK;
}

adcmt7470_config_session_status adcmt7470_config_session_begin(
    adcmt7470_config_session *session, adcmt7470_recipe_selector selector,
    uint8_t range_index, uint64_t operation_id)
{
    adcmt7470_recipe recipe;
    if (!valid_binding(session)) return ADCMT7470_CONFIG_SESSION_REJECTED;
    if (session->state == ADCMT7470_CONFIG_SESSION_FAULTED) return ADCMT7470_CONFIG_SESSION_FAULT;
    if (session->state != ADCMT7470_CONFIG_SESSION_READY || session->completion_ready != 0u)
        return ADCMT7470_CONFIG_SESSION_REJECTED;
    if (session->next_session_sequence == 0u || session->shadow.generation == UINT64_MAX ||
        !valid_initial_shadow(&session->shadow)) return ADCMT7470_CONFIG_SESSION_REJECTED;
    if (adcmt7470_recipe_compile(selector, range_index, &session->shadow, &recipe) !=
        ADCMT7470_RECIPE_CONFIG_ONLY || recipe.status != ADCMT7470_RECIPE_CONFIG_ONLY ||
        recipe.corpus_tag != ADCMT7470_RECIPE_CORPUS_TAG ||
        recipe.word_count == 0u || recipe.word_count > ADCMT7470_RECIPE_MAX_WORDS ||
        !adcmt7470_recipe_source_matches(&recipe, &session->shadow))
        return ADCMT7470_CONFIG_SESSION_REJECTED;
    session->private_recipe = recipe;
    session->active_session_sequence = session->next_session_sequence;
    if (session->next_session_sequence == UINT64_MAX) session->next_session_sequence = 0u;
    else ++session->next_session_sequence;
    session->operation_id = operation_id;
    session->next_word_index = 0u;
    session->published_ticket = 0u;
    session->state = ADCMT7470_CONFIG_SESSION_ISSUE_READY;
    return ADCMT7470_CONFIG_SESSION_OK;
}

adcmt7470_config_session_status adcmt7470_config_session_next_issue(
    adcmt7470_config_session *session, uint64_t issued_coordinate,
    uint64_t required_end_coordinate, adcmt7470_config_ticket *ticket_out)
{
    adcmt7470_config_ticket ticket;
    if (!valid_binding(session) || ticket_out == NULL) return ADCMT7470_CONFIG_SESSION_REJECTED;
    if (session->state == ADCMT7470_CONFIG_SESSION_FAULTED) return ADCMT7470_CONFIG_SESSION_FAULT;
    if (session->state != ADCMT7470_CONFIG_SESSION_ISSUE_READY ||
        session->next_word_index >= session->private_recipe.word_count ||
        issued_coordinate < session->accepted_coordinate_watermark ||
        required_end_coordinate < issued_coordinate) return ADCMT7470_CONFIG_SESSION_REJECTED;
    make_ticket(session, issued_coordinate, required_end_coordinate, &ticket);
    session->pending_ticket = ticket;
    session->published_ticket = 1u;
    session->state = ADCMT7470_CONFIG_SESSION_RECEIPT_PENDING;
    *ticket_out = ticket;
    return ADCMT7470_CONFIG_SESSION_OK;
}

adcmt7470_config_session_status adcmt7470_config_session_accept_receipt(
    adcmt7470_config_session *session, const adcmt7470_config_receipt *receipt)
{
    if (!valid_binding(session)) return ADCMT7470_CONFIG_SESSION_REJECTED;
    if (session->state == ADCMT7470_CONFIG_SESSION_FAULTED) return ADCMT7470_CONFIG_SESSION_FAULT;
    if (receipt == NULL) {
        if (active_state(session->state) && session->published_ticket != 0u)
            return fault(session, ADCMT7470_CONFIG_REASON_TICKET_MISMATCH, NULL);
        return ADCMT7470_CONFIG_SESSION_REJECTED;
    }
    if (session->state == ADCMT7470_CONFIG_SESSION_READY ||
        session->state == ADCMT7470_CONFIG_SESSION_COMMIT_RESULT_PENDING)
        return ADCMT7470_CONFIG_SESSION_REJECTED;
    if (session->state == ADCMT7470_CONFIG_SESSION_ISSUE_READY) {
        if (session->published_ticket != 0u)
            return fault(session, ADCMT7470_CONFIG_REASON_DUPLICATE_OR_STALE_RECEIPT, receipt);
        return ADCMT7470_CONFIG_SESSION_REJECTED;
    }
    if (!same_ticket(&receipt->ticket, &session->pending_ticket) ||
        receipt->ticket.session_sequence == 0u)
        return fault(session, ADCMT7470_CONFIG_REASON_TICKET_MISMATCH, receipt);
    if (receipt->observed_start_coordinate != receipt->ticket.issued_coordinate ||
        receipt->observed_end_coordinate < receipt->observed_start_coordinate ||
        receipt->observed_end_coordinate < receipt->ticket.required_end_coordinate ||
        receipt->observed_start_coordinate < session->accepted_coordinate_watermark)
        return fault(session, ADCMT7470_CONFIG_REASON_RECEIPT_COORDINATE, receipt);
    session->accepted_coordinate_watermark = receipt->observed_end_coordinate;
    if ((uint8_t)(session->next_word_index + 1u) == session->private_recipe.word_count) {
        session->shadow = session->private_recipe.updated_shadow;
        session->shadow.generation = session->private_recipe.source_shadow.generation + UINT64_C(1);
        session->completion.final_ticket = session->pending_ticket;
        session->completion.committed_shadow = session->shadow;
        session->completion.confidence = ADCMT7470_CONFIG_REPORTED_FULL_EMISSION_NO_ACK;
        session->completion_ready = 1u;
        session->state = ADCMT7470_CONFIG_SESSION_COMMIT_RESULT_PENDING;
        return ADCMT7470_CONFIG_SESSION_COMPLETE;
    }
    ++session->next_word_index;
    session->state = ADCMT7470_CONFIG_SESSION_ISSUE_READY;
    return ADCMT7470_CONFIG_SESSION_OK;
}

adcmt7470_config_session_status adcmt7470_config_session_cancel(
    adcmt7470_config_session *session)
{
    if (!valid_binding(session)) return ADCMT7470_CONFIG_SESSION_REJECTED;
    if (session->state == ADCMT7470_CONFIG_SESSION_FAULTED) return ADCMT7470_CONFIG_SESSION_FAULT;
    if (session->state == ADCMT7470_CONFIG_SESSION_ISSUE_READY && session->published_ticket == 0u) {
        session->state = ADCMT7470_CONFIG_SESSION_READY;
        return ADCMT7470_CONFIG_SESSION_OK;
    }
    if (active_state(session->state) && session->published_ticket != 0u)
        return fault(session, ADCMT7470_CONFIG_REASON_CANCELLED_AFTER_ISSUE, NULL);
    return ADCMT7470_CONFIG_SESSION_REJECTED;
}

adcmt7470_config_session_status adcmt7470_config_session_timeout(
    adcmt7470_config_session *session)
{
    if (!valid_binding(session)) return ADCMT7470_CONFIG_SESSION_REJECTED;
    if (session->state == ADCMT7470_CONFIG_SESSION_FAULTED) return ADCMT7470_CONFIG_SESSION_FAULT;
    if (active_state(session->state) && session->published_ticket != 0u)
        return fault(session, ADCMT7470_CONFIG_REASON_TIMEOUT, NULL);
    return ADCMT7470_CONFIG_SESSION_REJECTED;
}

adcmt7470_config_session_status adcmt7470_config_session_latch_external_fault(
    adcmt7470_config_session *session)
{
    if (!valid_binding(session)) return ADCMT7470_CONFIG_SESSION_REJECTED;
    if (session->state == ADCMT7470_CONFIG_SESSION_FAULTED) return ADCMT7470_CONFIG_SESSION_FAULT;
    if (active_state(session->state) && session->published_ticket != 0u)
        return fault(session, ADCMT7470_CONFIG_REASON_EXTERNAL_FAULT, NULL);
    return ADCMT7470_CONFIG_SESSION_REJECTED;
}

adcmt7470_config_session_status adcmt7470_config_session_finish(
    adcmt7470_config_session *session)
{
    if (!valid_binding(session)) return ADCMT7470_CONFIG_SESSION_REJECTED;
    if (session->state == ADCMT7470_CONFIG_SESSION_FAULTED) return ADCMT7470_CONFIG_SESSION_FAULT;
    if (active_state(session->state) && session->published_ticket != 0u)
        return fault(session, ADCMT7470_CONFIG_REASON_INCOMPLETE_FINISH, NULL);
    return ADCMT7470_CONFIG_SESSION_REJECTED;
}

int adcmt7470_config_session_take_completion(
    adcmt7470_config_session *session, adcmt7470_config_completion *out)
{
    if (!valid_binding(session) || out == NULL || session->state != ADCMT7470_CONFIG_SESSION_COMMIT_RESULT_PENDING ||
        session->completion_ready == 0u) return 0;
    *out = session->completion;
    session->completion_ready = 0u;
    session->state = ADCMT7470_CONFIG_SESSION_READY;
    return 1;
}

int adcmt7470_config_session_get_shadow(const adcmt7470_config_session *session,
                                        adcmt7470_recipe_shadow *out)
{
    if (!valid_binding(session) || out == NULL || session->state == ADCMT7470_CONFIG_SESSION_FAULTED)
        return 0;
    *out = session->shadow;
    return 1;
}
