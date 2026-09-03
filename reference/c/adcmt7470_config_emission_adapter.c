#include "adcmt7470_config_emission_adapter.h"

#include <stddef.h>

static const uint8_t wire_contract_sha256[ADCMT7470_CONFIG_EMISSION_WIRE_SHA256_SIZE] = {
    0x8Fu, 0x0Fu, 0x4Au, 0x66u, 0x1Cu, 0xCFu, 0x5Au, 0x7Au,
    0x64u, 0x86u, 0x93u, 0x47u, 0xA5u, 0x1Eu, 0x83u, 0xF5u,
    0x8Fu, 0x95u, 0x12u, 0xD5u, 0x09u, 0xB6u, 0x9Eu, 0xF7u,
    0xB4u, 0x71u, 0xB8u, 0x51u, 0xBEu, 0xEEu, 0xB5u, 0xC0u
};

static int valid(const adcmt7470_config_emission_adapter *a)
{
    return a != NULL && a->self_marker == ADCMT7470_CONFIG_EMISSION_ADAPTER_SELF_MARKER &&
           a->self_binding == a;
}

static adcmt7470_config_emission_status map_status(adcmt7470_config_session_status s)
{
    if (s == ADCMT7470_CONFIG_SESSION_COMPLETE) return ADCMT7470_CONFIG_EMISSION_COMPLETE;
    if (s == ADCMT7470_CONFIG_SESSION_FAULT) return ADCMT7470_CONFIG_EMISSION_FAULT;
    if (s == ADCMT7470_CONFIG_SESSION_OK) return ADCMT7470_CONFIG_EMISSION_OK;
    return ADCMT7470_CONFIG_EMISSION_REJECTED;
}

static int same_ticket(const adcmt7470_config_ticket *a,
                       const adcmt7470_config_ticket *b)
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

static int same_transitions(const adcmt7470_transition_vector *a,
                            const adcmt7470_transition_vector *b)
{
    size_t i;
    if (a->count > ADCMT7470_WIRE_MAX_TRANSITIONS ||
        b->count > ADCMT7470_WIRE_MAX_TRANSITIONS || a->count != b->count) return 0;
    for (i = 0u; i < a->count; ++i) if (a->ticks[i] != b->ticks[i]) return 0;
    return 1;
}

static int same_wire_identity(const uint8_t *a, const uint8_t *b)
{
    size_t i;
    for (i = 0u; i < ADCMT7470_CONFIG_EMISSION_WIRE_SHA256_SIZE; ++i)
        if (a[i] != b[i]) return 0;
    return 1;
}

static void clear_batch(adcmt7470_config_emission_batch *b)
{
    size_t i;
    uint8_t *p = (uint8_t *)b;
    for (i = 0u; i < sizeof(*b); ++i) p[i] = 0u;
}

adcmt7470_config_emission_status adcmt7470_config_emission_adapter_init(
    adcmt7470_config_emission_adapter *adapter,
    const adcmt7470_config_session_config *config)
{
    adcmt7470_config_session_status s;
    if (adapter == NULL || config == NULL || adapter->self_binding != NULL ||
        adapter->self_marker != 0u) return ADCMT7470_CONFIG_EMISSION_REJECTED;
    s = adcmt7470_config_session_init(&adapter->session, config);
    if (s != ADCMT7470_CONFIG_SESSION_OK) return map_status(s);
    clear_batch(&adapter->pending_batch);
    adapter->self_binding = adapter;
    adapter->self_marker = ADCMT7470_CONFIG_EMISSION_ADAPTER_SELF_MARKER;
    adapter->has_pending_batch = 0u;
    return ADCMT7470_CONFIG_EMISSION_OK;
}

adcmt7470_config_emission_status adcmt7470_config_emission_adapter_begin(
    adcmt7470_config_emission_adapter *adapter, adcmt7470_recipe_selector selector,
    uint8_t range_index, uint64_t operation_id)
{
    if (!valid(adapter)) return ADCMT7470_CONFIG_EMISSION_REJECTED;
    return map_status(adcmt7470_config_session_begin(&adapter->session, selector,
                                                     range_index, operation_id));
}

adcmt7470_config_emission_status adcmt7470_config_emission_adapter_next_batch(
    adcmt7470_config_emission_adapter *adapter, uint64_t start_coordinate,
    adcmt7470_config_emission_batch *out)
{
    adcmt7470_config_ticket ticket;
    adcmt7470_transition_vector transitions;
    uint64_t end;
    size_t i;
    adcmt7470_config_session_status s;
    if (!valid(adapter) || out == NULL || adapter->has_pending_batch != 0u)
        return ADCMT7470_CONFIG_EMISSION_REJECTED;
    if (start_coordinate > UINT64_MAX - ADCMT7470_CONFIG_EMISSION_BATCH_HALF_TICKS)
        return ADCMT7470_CONFIG_EMISSION_REJECTED;
    end = start_coordinate + ADCMT7470_CONFIG_EMISSION_BATCH_HALF_TICKS;
    s = adcmt7470_config_session_next_issue(&adapter->session, start_coordinate, end, &ticket);
    if (s != ADCMT7470_CONFIG_SESSION_OK) return map_status(s);
    if (adcmt7470_cmdt16_encode(ticket.word, &transitions) != ADCMT7470_WIRE_OK) {
        return map_status(adcmt7470_config_session_latch_external_fault(&adapter->session));
    }
    clear_batch(&adapter->pending_batch);
    adapter->pending_batch.ticket = ticket;
    for (i = 0u; i < ADCMT7470_CONFIG_EMISSION_WIRE_SHA256_SIZE; ++i)
        adapter->pending_batch.wire_contract_sha256[i] = wire_contract_sha256[i];
    adapter->pending_batch.transitions = transitions;
    adapter->pending_batch.start_coordinate = start_coordinate;
    adapter->pending_batch.required_end_coordinate = end;
    adapter->pending_batch.initial_level = 1u;
    adapter->pending_batch.final_level = 1u;
    adapter->has_pending_batch = 1u;
    *out = adapter->pending_batch;
    return ADCMT7470_CONFIG_EMISSION_OK;
}

adcmt7470_config_emission_status adcmt7470_config_emission_adapter_accept_receipt(
    adcmt7470_config_emission_adapter *adapter,
    const adcmt7470_config_emission_receipt *receipt)
{
    adcmt7470_config_receipt v64_receipt;
    adcmt7470_config_session_status s;
    int exact;
    if (!valid(adapter) || receipt == NULL) {
        if (valid(adapter) && adapter->has_pending_batch != 0u && receipt == NULL)
            return map_status(adcmt7470_config_session_accept_receipt(&adapter->session, NULL));
        return ADCMT7470_CONFIG_EMISSION_REJECTED;
    }
    if (adapter->has_pending_batch == 0u) {
        v64_receipt.ticket = receipt->ticket;
        v64_receipt.observed_start_coordinate = receipt->observed_start_coordinate;
        v64_receipt.observed_end_coordinate = receipt->observed_end_coordinate;
        return map_status(adcmt7470_config_session_accept_receipt(&adapter->session,
                                                                  &v64_receipt));
    }
    exact = same_ticket(&receipt->ticket, &adapter->pending_batch.ticket) &&
            same_wire_identity(receipt->wire_contract_sha256,
                               adapter->pending_batch.wire_contract_sha256) &&
            same_transitions(&receipt->transitions, &adapter->pending_batch.transitions) &&
            receipt->start_coordinate == adapter->pending_batch.start_coordinate &&
            receipt->required_end_coordinate == adapter->pending_batch.required_end_coordinate &&
            receipt->initial_level == 1u && receipt->final_level == 1u;
    v64_receipt.ticket = receipt->ticket;
    v64_receipt.observed_start_coordinate = receipt->observed_start_coordinate;
    v64_receipt.observed_end_coordinate = receipt->observed_end_coordinate;
    if (!exact) {
        if (!same_ticket(&receipt->ticket, &adapter->pending_batch.ticket))
            s = adcmt7470_config_session_accept_receipt(&adapter->session, &v64_receipt);
        else
            s = adcmt7470_config_session_latch_external_fault(&adapter->session);
        return map_status(s);
    }
    s = adcmt7470_config_session_accept_receipt(&adapter->session, &v64_receipt);
    if (s == ADCMT7470_CONFIG_SESSION_OK || s == ADCMT7470_CONFIG_SESSION_COMPLETE)
        adapter->has_pending_batch = 0u;
    return map_status(s);
}

adcmt7470_config_emission_status adcmt7470_config_emission_adapter_cancel(
    adcmt7470_config_emission_adapter *adapter)
{
    adcmt7470_config_session_status s;
    if (!valid(adapter)) return ADCMT7470_CONFIG_EMISSION_REJECTED;
    s = adcmt7470_config_session_cancel(&adapter->session);
    if (s == ADCMT7470_CONFIG_SESSION_OK) adapter->has_pending_batch = 0u;
    return map_status(s);
}

adcmt7470_config_emission_status adcmt7470_config_emission_adapter_timeout(
    adcmt7470_config_emission_adapter *adapter)
{
    if (!valid(adapter)) return ADCMT7470_CONFIG_EMISSION_REJECTED;
    return map_status(adcmt7470_config_session_timeout(&adapter->session));
}

adcmt7470_config_emission_status adcmt7470_config_emission_adapter_finish(
    adcmt7470_config_emission_adapter *adapter)
{
    if (!valid(adapter)) return ADCMT7470_CONFIG_EMISSION_REJECTED;
    return map_status(adcmt7470_config_session_finish(&adapter->session));
}

adcmt7470_config_emission_status adcmt7470_config_emission_adapter_latch_external_fault(
    adcmt7470_config_emission_adapter *adapter)
{
    if (!valid(adapter)) return ADCMT7470_CONFIG_EMISSION_REJECTED;
    return map_status(adcmt7470_config_session_latch_external_fault(&adapter->session));
}

int adcmt7470_config_emission_adapter_take_completion(
    adcmt7470_config_emission_adapter *adapter, adcmt7470_config_completion *out)
{
    if (!valid(adapter)) return 0;
    return adcmt7470_config_session_take_completion(&adapter->session, out);
}

int adcmt7470_config_emission_adapter_get_shadow(
    const adcmt7470_config_emission_adapter *adapter, adcmt7470_recipe_shadow *out)
{
    if (!valid(adapter)) return 0;
    return adcmt7470_config_session_get_shadow(&adapter->session, out);
}
