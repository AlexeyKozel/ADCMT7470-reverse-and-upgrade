#include "adcmt7470_controller_arbiter.h"

#include <stddef.h>

static int valid(const adcmt7470_controller_arbiter *a)
{
    return a != NULL && a->self_marker == ADCMT7470_CONTROLLER_ARBITER_SELF_MARKER &&
           a->self_binding == a;
}

static void clear_fault(adcmt7470_controller_arbiter_fault *f)
{
    f->prior_state = ADCMT7470_CONTROLLER_ARBITER_READY;
    f->domain = ADCMT7470_CONTROLLER_FAULT_DOMAIN_NONE;
    f->reason = ADCMT7470_CONTROLLER_REASON_NONE;
    f->coordinate = 0u;
    f->has_coordinate = 0u;
    f->config_reason = ADCMT7470_CONFIG_REASON_NONE;
    f->transaction_reason = ADCMT7470_TRANSACTION_REASON_NONE;
}

static adcmt7470_controller_arbiter_status latch_fault(
    adcmt7470_controller_arbiter *a,
    adcmt7470_controller_arbiter_fault_domain domain,
    adcmt7470_controller_arbiter_reason reason, int has_coordinate,
    uint64_t coordinate)
{
    if (a != NULL && a->state != ADCMT7470_CONTROLLER_ARBITER_FAULTED) {
        a->fault.prior_state = a->state;
        a->fault.domain = domain;
        a->fault.reason = reason;
        a->fault.coordinate = coordinate;
        a->fault.has_coordinate = (uint8_t)has_coordinate;
        a->fault.config_reason = (domain == ADCMT7470_CONTROLLER_FAULT_DOMAIN_CONFIG) ?
            a->config_adapter.session.fault_reason : ADCMT7470_CONFIG_REASON_NONE;
        a->fault.transaction_reason =
            (domain == ADCMT7470_CONTROLLER_FAULT_DOMAIN_TRANSACTION) ?
            a->transaction.fault_reason : ADCMT7470_TRANSACTION_REASON_NONE;
        a->state = ADCMT7470_CONTROLLER_ARBITER_FAULTED;
    }
    return ADCMT7470_CONTROLLER_ARBITER_FAULT;
}

static adcmt7470_controller_arbiter_status reject_rewind(
    adcmt7470_controller_arbiter *a, uint64_t coordinate)
{
    (void)a;
    (void)coordinate;
    return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
}

/* The public watermark is committed progress.  Preflight additionally uses a
 * published v65 batch start and v62's private in-flight edge watermark. */
static uint64_t coordinate_floor(const adcmt7470_controller_arbiter *a)
{
    uint64_t floor = a->coordinate_watermark;
    if (a->state == ADCMT7470_CONTROLLER_ARBITER_CONFIG_ACTIVE &&
        a->config_adapter.has_pending_batch != 0u &&
        a->config_adapter.pending_batch.start_coordinate > floor)
        floor = a->config_adapter.pending_batch.start_coordinate;
    if ((a->state == ADCMT7470_CONTROLLER_ARBITER_TRANSACTION_ACTIVE ||
         a->state == ADCMT7470_CONTROLLER_ARBITER_TRANSACTION_RESULT_PENDING) &&
        a->transaction.sample_watermark > floor)
        floor = a->transaction.sample_watermark;
    return floor;
}

static adcmt7470_controller_arbiter_status map_config(
    adcmt7470_controller_arbiter *a, adcmt7470_config_emission_status status,
    int has_coordinate, uint64_t coordinate)
{
    if (status == ADCMT7470_CONFIG_EMISSION_OK)
        return ADCMT7470_CONTROLLER_ARBITER_OK;
    if (status == ADCMT7470_CONFIG_EMISSION_COMPLETE)
        return ADCMT7470_CONTROLLER_ARBITER_COMPLETE;
    if (status == ADCMT7470_CONFIG_EMISSION_FAULT)
        return latch_fault(a, ADCMT7470_CONTROLLER_FAULT_DOMAIN_CONFIG,
                           ADCMT7470_CONTROLLER_REASON_CHILD_FAULT,
                           has_coordinate, coordinate);
    return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
}

static adcmt7470_controller_arbiter_status map_transaction(
    adcmt7470_controller_arbiter *a, adcmt7470_transaction_status status,
    int has_coordinate, uint64_t coordinate)
{
    if (status == ADCMT7470_TRANSACTION_OK)
        return ADCMT7470_CONTROLLER_ARBITER_OK;
    if (status == ADCMT7470_TRANSACTION_COMPLETE)
        return ADCMT7470_CONTROLLER_ARBITER_COMPLETE;
    if (status == ADCMT7470_TRANSACTION_FAULT)
        return latch_fault(a, ADCMT7470_CONTROLLER_FAULT_DOMAIN_TRANSACTION,
                           ADCMT7470_CONTROLLER_REASON_CHILD_FAULT,
                           has_coordinate, coordinate);
    return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
}

adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_init(
    adcmt7470_controller_arbiter *a,
    const adcmt7470_controller_arbiter_config *config)
{
    adcmt7470_config_emission_status cs;
    adcmt7470_transaction_status ts;
    if (a == NULL || config == NULL || a->self_binding != NULL || a->self_marker != 0u)
        return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
    cs = adcmt7470_config_emission_adapter_init(&a->config_adapter,
                                                &config->config_session);
    if (cs != ADCMT7470_CONFIG_EMISSION_OK)
        return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
    a->state = ADCMT7470_CONTROLLER_ARBITER_READY;
    clear_fault(&a->fault);
    a->coordinate_watermark = config->initial_coordinate;
    a->self_binding = a;
    a->self_marker = ADCMT7470_CONTROLLER_ARBITER_SELF_MARKER;
    ts = adcmt7470_transaction_init(&a->transaction, &config->transaction,
                                    config->initial_coordinate);
    if (ts != ADCMT7470_TRANSACTION_OK)
        return latch_fault(a, ADCMT7470_CONTROLLER_FAULT_DOMAIN_TRANSACTION,
                           ADCMT7470_CONTROLLER_REASON_INITIALIZATION, 1,
                           config->initial_coordinate);
    return ADCMT7470_CONTROLLER_ARBITER_OK;
}

adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_config_begin(
    adcmt7470_controller_arbiter *a, adcmt7470_recipe_selector selector,
    uint8_t range_index, uint64_t operation_id)
{
    adcmt7470_config_emission_status s;
    if (!valid(a)) return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
    if (a->state == ADCMT7470_CONTROLLER_ARBITER_FAULTED)
        return ADCMT7470_CONTROLLER_ARBITER_FAULT;
    if (a->state != ADCMT7470_CONTROLLER_ARBITER_READY)
        return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
    s = adcmt7470_config_emission_adapter_begin(&a->config_adapter, selector,
                                                range_index, operation_id);
    if (s == ADCMT7470_CONFIG_EMISSION_OK)
        a->state = ADCMT7470_CONTROLLER_ARBITER_CONFIG_ACTIVE;
    return map_config(a, s, 0, 0u);
}

adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_config_next_batch(
    adcmt7470_controller_arbiter *a, uint64_t start_coordinate,
    adcmt7470_config_emission_batch *out)
{
    adcmt7470_config_emission_status s;
    if (!valid(a)) return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
    if (a->state == ADCMT7470_CONTROLLER_ARBITER_FAULTED)
        return ADCMT7470_CONTROLLER_ARBITER_FAULT;
    if (a->state != ADCMT7470_CONTROLLER_ARBITER_CONFIG_ACTIVE || out == NULL)
        return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
    if (start_coordinate < a->coordinate_watermark)
        return reject_rewind(a, start_coordinate);
    s = adcmt7470_config_emission_adapter_next_batch(&a->config_adapter,
                                                      start_coordinate, out);
    return map_config(a, s, 1, start_coordinate);
}

adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_config_accept_receipt(
    adcmt7470_controller_arbiter *a,
    const adcmt7470_config_emission_receipt *receipt)
{
    adcmt7470_config_emission_status s;
    if (!valid(a)) return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
    if (a->state == ADCMT7470_CONTROLLER_ARBITER_FAULTED)
        return ADCMT7470_CONTROLLER_ARBITER_FAULT;
    if (a->state != ADCMT7470_CONTROLLER_ARBITER_CONFIG_ACTIVE)
        return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
    /* Receipt validation belongs to the active child.  Do not turn a stale or
     * mismatched receipt, which is terminal there, into a retryable reject. */
    s = adcmt7470_config_emission_adapter_accept_receipt(&a->config_adapter,
                                                          receipt);
    if (s == ADCMT7470_CONFIG_EMISSION_OK ||
        s == ADCMT7470_CONFIG_EMISSION_COMPLETE) {
        a->coordinate_watermark = receipt->observed_end_coordinate;
        if (s == ADCMT7470_CONFIG_EMISSION_COMPLETE)
            a->state = ADCMT7470_CONTROLLER_ARBITER_CONFIG_COMPLETION_PENDING;
    }
    return map_config(a, s, receipt != NULL,
                      receipt != NULL ? receipt->observed_end_coordinate : 0u);
}

adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_config_cancel(
    adcmt7470_controller_arbiter *a)
{
    adcmt7470_config_emission_status s;
    if (!valid(a)) return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
    if (a->state == ADCMT7470_CONTROLLER_ARBITER_FAULTED)
        return ADCMT7470_CONTROLLER_ARBITER_FAULT;
    if (a->state != ADCMT7470_CONTROLLER_ARBITER_CONFIG_ACTIVE)
        return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
    s = adcmt7470_config_emission_adapter_cancel(&a->config_adapter);
    if (s == ADCMT7470_CONFIG_EMISSION_OK)
        a->state = ADCMT7470_CONTROLLER_ARBITER_READY;
    return map_config(a, s, 0, 0u);
}

adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_config_timeout(
    adcmt7470_controller_arbiter *a, uint64_t coordinate)
{
    adcmt7470_config_emission_status s;
    if (!valid(a)) return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
    if (a->state == ADCMT7470_CONTROLLER_ARBITER_FAULTED)
        return ADCMT7470_CONTROLLER_ARBITER_FAULT;
    if (a->state != ADCMT7470_CONTROLLER_ARBITER_CONFIG_ACTIVE)
        return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
    if (coordinate < coordinate_floor(a))
        return reject_rewind(a, coordinate);
    s = adcmt7470_config_emission_adapter_timeout(&a->config_adapter);
    return map_config(a, s, 1, coordinate);
}

int adcmt7470_controller_arbiter_config_take_completion(
    adcmt7470_controller_arbiter *a, adcmt7470_config_completion *out)
{
    if (!valid(a) || out == NULL ||
        a->state != ADCMT7470_CONTROLLER_ARBITER_CONFIG_COMPLETION_PENDING)
        return 0;
    if (!adcmt7470_config_emission_adapter_take_completion(&a->config_adapter,
                                                            out))
        return 0;
    a->state = ADCMT7470_CONTROLLER_ARBITER_READY;
    return 1;
}

adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_transaction_begin(
    adcmt7470_controller_arbiter *a, adcmt7470_transaction_kind kind,
    uint64_t operation_id, uint16_t expected_echo, uint64_t issued_coordinate,
    uint64_t required_end_coordinate, adcmt7470_transaction_ticket *ticket_out)
{
    adcmt7470_transaction_status s;
    if (!valid(a)) return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
    if (a->state == ADCMT7470_CONTROLLER_ARBITER_FAULTED)
        return ADCMT7470_CONTROLLER_ARBITER_FAULT;
    if (a->state != ADCMT7470_CONTROLLER_ARBITER_READY || ticket_out == NULL)
        return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
    if (issued_coordinate < coordinate_floor(a))
        return reject_rewind(a, issued_coordinate);
    s = adcmt7470_transaction_begin(&a->transaction, kind, operation_id,
                                    expected_echo, issued_coordinate,
                                    required_end_coordinate, ticket_out);
    if (s == ADCMT7470_TRANSACTION_OK)
        a->state = ADCMT7470_CONTROLLER_ARBITER_TRANSACTION_ACTIVE;
    return map_transaction(a, s, 1, issued_coordinate);
}

adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_transaction_receipt(
    adcmt7470_controller_arbiter *a,
    const adcmt7470_transaction_ticket *ticket, uint64_t start_coordinate,
    uint64_t end_coordinate)
{
    adcmt7470_transaction_status s;
    if (!valid(a)) return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
    if (a->state == ADCMT7470_CONTROLLER_ARBITER_FAULTED)
        return ADCMT7470_CONTROLLER_ARBITER_FAULT;
    if (a->state != ADCMT7470_CONTROLLER_ARBITER_TRANSACTION_ACTIVE)
        return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
    /* Preserve v62's terminal stale/ticket receipt semantics. */
    s = adcmt7470_transaction_receipt(&a->transaction, ticket,
                                      start_coordinate, end_coordinate);
    if (s == ADCMT7470_TRANSACTION_OK)
        a->coordinate_watermark = end_coordinate;
    return map_transaction(a, s, 1, end_coordinate);
}

adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_transaction_arm_receive_idle(
    adcmt7470_controller_arbiter *a, adcmt7470_edge_line_kind expected_line,
    uint64_t idle_since_coordinate)
{
    adcmt7470_transaction_status s;
    if (!valid(a)) return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
    if (a->state == ADCMT7470_CONTROLLER_ARBITER_FAULTED)
        return ADCMT7470_CONTROLLER_ARBITER_FAULT;
    if (a->state != ADCMT7470_CONTROLLER_ARBITER_TRANSACTION_ACTIVE)
        return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
    if (idle_since_coordinate < coordinate_floor(a))
        return reject_rewind(a, idle_since_coordinate);
    s = adcmt7470_transaction_arm_receive_idle(&a->transaction, expected_line,
                                               idle_since_coordinate);
    return map_transaction(a, s, 1, idle_since_coordinate);
}

adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_transaction_push_edge(
    adcmt7470_controller_arbiter *a, adcmt7470_edge_line_kind line,
    uint64_t coordinate, uint8_t post_edge_level)
{
    adcmt7470_transaction_status s;
    if (!valid(a)) return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
    if (a->state == ADCMT7470_CONTROLLER_ARBITER_FAULTED)
        return ADCMT7470_CONTROLLER_ARBITER_FAULT;
    if (a->state != ADCMT7470_CONTROLLER_ARBITER_TRANSACTION_ACTIVE)
        return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
    if (coordinate < coordinate_floor(a))
        return reject_rewind(a, coordinate);
    s = adcmt7470_transaction_push_edge(&a->transaction, line, coordinate,
                                        post_edge_level);
    return map_transaction(a, s, 1, coordinate);
}

adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_transaction_finish_frame(
    adcmt7470_controller_arbiter *a, adcmt7470_edge_line_kind line,
    uint64_t coordinate)
{
    adcmt7470_transaction_status s;
    if (!valid(a)) return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
    if (a->state == ADCMT7470_CONTROLLER_ARBITER_FAULTED)
        return ADCMT7470_CONTROLLER_ARBITER_FAULT;
    if (a->state != ADCMT7470_CONTROLLER_ARBITER_TRANSACTION_ACTIVE)
        return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
    if (coordinate < coordinate_floor(a))
        return reject_rewind(a, coordinate);
    s = adcmt7470_transaction_finish_frame(&a->transaction, line, coordinate);
    if (s == ADCMT7470_TRANSACTION_COMPLETE) {
        a->coordinate_watermark = coordinate;
        a->state = ADCMT7470_CONTROLLER_ARBITER_TRANSACTION_RESULT_PENDING;
    }
    return map_transaction(a, s, 1, coordinate);
}

adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_transaction_timeout(
    adcmt7470_controller_arbiter *a, uint64_t coordinate)
{
    adcmt7470_transaction_status s;
    if (!valid(a)) return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
    if (a->state == ADCMT7470_CONTROLLER_ARBITER_FAULTED)
        return ADCMT7470_CONTROLLER_ARBITER_FAULT;
    if (a->state != ADCMT7470_CONTROLLER_ARBITER_TRANSACTION_ACTIVE)
        return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
    if (coordinate < coordinate_floor(a))
        return reject_rewind(a, coordinate);
    s = adcmt7470_transaction_timeout(&a->transaction, coordinate);
    return map_transaction(a, s, 1, coordinate);
}

int adcmt7470_controller_arbiter_transaction_take_result(
    adcmt7470_controller_arbiter *a, adcmt7470_transaction_result *out)
{
    if (!valid(a) || out == NULL ||
        a->state != ADCMT7470_CONTROLLER_ARBITER_TRANSACTION_RESULT_PENDING)
        return 0;
    if (!adcmt7470_transaction_take_result(&a->transaction, out)) return 0;
    a->state = ADCMT7470_CONTROLLER_ARBITER_READY;
    return 1;
}

adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_latch_external_fault(
    adcmt7470_controller_arbiter *a, uint64_t coordinate)
{
    if (!valid(a)) return ADCMT7470_CONTROLLER_ARBITER_REJECTED;
    if (a->state == ADCMT7470_CONTROLLER_ARBITER_FAULTED)
        return ADCMT7470_CONTROLLER_ARBITER_FAULT;
    if (coordinate < coordinate_floor(a))
        return reject_rewind(a, coordinate);
    return latch_fault(a, ADCMT7470_CONTROLLER_FAULT_DOMAIN_ARBITER,
                       ADCMT7470_CONTROLLER_REASON_EXTERNAL_FAULT, 1,
                       coordinate);
}

int adcmt7470_controller_arbiter_get_watermark(
    const adcmt7470_controller_arbiter *a, uint64_t *out)
{
    if (!valid(a) || out == NULL) return 0;
    *out = a->coordinate_watermark;
    return 1;
}

int adcmt7470_controller_arbiter_get_fault(
    const adcmt7470_controller_arbiter *a,
    adcmt7470_controller_arbiter_fault *out)
{
    if (!valid(a) || out == NULL ||
        a->state != ADCMT7470_CONTROLLER_ARBITER_FAULTED)
        return 0;
    *out = a->fault;
    return 1;
}
