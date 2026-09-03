#include "adcmt7470_transaction_fsm.h"

#include <stddef.h>

static adcmt7470_transaction_status fault(adcmt7470_transaction_fsm *fsm,
                                          adcmt7470_transaction_reason reason,
                                          int has_line, adcmt7470_edge_line_kind line,
                                          int has_sample, uint64_t sample,
                                          int has_value, uint32_t value)
{
    if (fsm != NULL && fsm->state != ADCMT7470_TRANSACTION_FAULTED) {
        fsm->fault_reason = reason;
        fsm->fault.prior_state = fsm->state;
        fsm->fault.reason = reason;
        fsm->fault.pending_ticket = fsm->pending_ticket;
        fsm->fault.pending_kind = fsm->pending_kind;
        fsm->fault.has_pending = (uint8_t)(fsm->state != ADCMT7470_TRANSACTION_READY);
        fsm->fault.offending_line = line;
        fsm->fault.offending_sample = sample;
        fsm->fault.offending_value = value;
        fsm->fault.has_line = (uint8_t)has_line;
        fsm->fault.has_sample = (uint8_t)has_sample;
        fsm->fault.has_value = (uint8_t)has_value;
        fsm->result_ready = 0u;
        fsm->state = ADCMT7470_TRANSACTION_FAULTED;
    }
    return ADCMT7470_TRANSACTION_FAULT;
}

static adcmt7470_transaction_status simple_fault(adcmt7470_transaction_fsm *fsm,
                                                  adcmt7470_transaction_reason reason)
{
    return fault(fsm, reason, 0, ADCMT7470_EDGE_LINE_CMDT, 0, 0u, 0, 0u);
}

static adcmt7470_transaction_status receipt_fault(
    adcmt7470_transaction_fsm *fsm, adcmt7470_transaction_reason reason,
    const adcmt7470_transaction_ticket *actual, uint64_t start, uint64_t end)
{
    adcmt7470_transaction_status status = fault(fsm, reason, 0,
        ADCMT7470_EDGE_LINE_CMDT, 1, start, 0, 0u);
    if (fsm != NULL && fsm->fault.reason == reason) {
        fsm->fault.receipt_start_sample = start;
        fsm->fault.receipt_end_sample = end;
        fsm->fault.has_receipt = 1u;
        if (actual != NULL) {
            fsm->fault.offending_ticket = *actual;
            fsm->fault.has_offending_ticket = 1u;
        }
    }
    return status;
}

static int valid_kind(adcmt7470_transaction_kind kind)
{
    switch (kind) {
    case ADCMT7470_TRANSACTION_CONVERSION_ADDT:
    case ADCMT7470_TRANSACTION_QUEUED_RESULT_ADDT:
    case ADCMT7470_TRANSACTION_STATUS_STDT:
    case ADCMT7470_TRANSACTION_LOOPBACK_STDT:
        return 1;
    default:
        return 0;
    }
}

static adcmt7470_edge_line_kind expected_line(const adcmt7470_transaction_fsm *fsm)
{
    return (fsm->state == ADCMT7470_TRANSACTION_WAIT_ADDT) ?
        ADCMT7470_EDGE_LINE_ADDT : ADCMT7470_EDGE_LINE_STDT;
}

static int wait_state(adcmt7470_transaction_state state)
{
    return state == ADCMT7470_TRANSACTION_WAIT_ADDT ||
           state == ADCMT7470_TRANSACTION_WAIT_STDT_STATUS ||
           state == ADCMT7470_TRANSACTION_WAIT_STDT_ECHO;
}

static int advance_watermark(adcmt7470_transaction_fsm *fsm, uint64_t sample)
{
    if (sample < fsm->sample_watermark) return 0;
    fsm->sample_watermark = sample;
    return 1;
}

static int same_ticket(const adcmt7470_transaction_ticket *left,
                       const adcmt7470_transaction_ticket *right)
{
    return left->engine_id == right->engine_id && left->sequence == right->sequence &&
           left->operation_id == right->operation_id && left->kind == right->kind &&
           left->issued_sample == right->issued_sample &&
           left->required_end_sample == right->required_end_sample;
}

adcmt7470_transaction_status adcmt7470_transaction_init(
    adcmt7470_transaction_fsm *fsm, const adcmt7470_transaction_config *config,
    uint64_t initial_sample)
{
    if (fsm == NULL || config == NULL) return ADCMT7470_TRANSACTION_REJECTED;
    fsm->config = *config;
    fsm->state = ADCMT7470_TRANSACTION_READY;
    fsm->pending_kind = ADCMT7470_TRANSACTION_CONVERSION_ADDT;
    fsm->fault_reason = ADCMT7470_TRANSACTION_REASON_NONE;
    fsm->sample_watermark = initial_sample;
    fsm->next_sequence = 1u;
    fsm->pending_ticket.engine_id = 0u;
    fsm->pending_ticket.sequence = 0u;
    fsm->pending_ticket.operation_id = 0u;
    fsm->pending_ticket.kind = ADCMT7470_TRANSACTION_CONVERSION_ADDT;
    fsm->pending_ticket.issued_sample = 0u;
    fsm->pending_ticket.required_end_sample = 0u;
    fsm->pending_echo = 0u;
    fsm->receipt_seen = 0u;
    fsm->receive_armed = 0u;
    fsm->result_ready = 0u;
    fsm->result.kind = ADCMT7470_TRANSACTION_CONVERSION_ADDT;
    fsm->result.value = 0u;
    fsm->result.width = 0u;
    fsm->result.addt_freshness_proven = 0u;
    fsm->result.ticket = fsm->pending_ticket;
    fsm->result.first_sample = 0u;
    fsm->result.last_sample = 0u;
    fsm->result.emission_start_sample = 0u;
    fsm->result.emission_end_sample = 0u;
    fsm->emission_start_sample = 0u;
    fsm->emission_end_sample = 0u;
    fsm->fault.prior_state = ADCMT7470_TRANSACTION_READY;
    fsm->fault.reason = ADCMT7470_TRANSACTION_REASON_NONE;
    fsm->fault.pending_ticket = fsm->pending_ticket;
    fsm->fault.pending_kind = fsm->pending_kind;
    fsm->fault.offending_line = ADCMT7470_EDGE_LINE_CMDT;
    fsm->fault.offending_sample = 0u;
    fsm->fault.offending_value = 0u;
    fsm->fault.has_pending = 0u;
    fsm->fault.has_line = 0u;
    fsm->fault.has_sample = 0u;
    fsm->fault.has_value = 0u;
    fsm->fault.has_offending_ticket = 0u;
    fsm->fault.has_receipt = 0u;
    fsm->fault.receipt_start_sample = 0u;
    fsm->fault.receipt_end_sample = 0u;
    fsm->fault.offending_ticket = fsm->pending_ticket;
    if (config->engine_id == 0u || config->queued_result_enabled > 1u)
        return simple_fault(fsm, ADCMT7470_TRANSACTION_REASON_INVALID_ARGUMENT);
    if (adcmt7470_edge_receiver_init(&fsm->receiver, ADCMT7470_EDGE_LINE_ADDT,
                                     &config->receiver_config) != ADCMT7470_EDGE_RECEIVER_OK) {
        return simple_fault(fsm, ADCMT7470_TRANSACTION_REASON_INVALID_ARGUMENT);
    }
    return ADCMT7470_TRANSACTION_OK;
}

adcmt7470_transaction_status adcmt7470_transaction_begin(
    adcmt7470_transaction_fsm *fsm, adcmt7470_transaction_kind kind,
    uint64_t operation_id, uint16_t expected_echo, uint64_t issued_sample,
    uint64_t required_end_sample, adcmt7470_transaction_ticket *ticket_out)
{
    if (fsm == NULL || ticket_out == NULL) return ADCMT7470_TRANSACTION_REJECTED;
    if (fsm->state == ADCMT7470_TRANSACTION_FAULTED) return ADCMT7470_TRANSACTION_FAULT;
    if (fsm->state != ADCMT7470_TRANSACTION_READY) return simple_fault(fsm, ADCMT7470_TRANSACTION_REASON_BUSY);
    if (fsm->result_ready != 0u) return ADCMT7470_TRANSACTION_REJECTED;
    if (required_end_sample < issued_sample || !advance_watermark(fsm, issued_sample))
        return fault(fsm, ADCMT7470_TRANSACTION_REASON_STALE_SAMPLE, 0, ADCMT7470_EDGE_LINE_CMDT, 1, issued_sample, 0, 0u);
    if (!valid_kind(kind))
        return fault(fsm, ADCMT7470_TRANSACTION_REASON_INVALID_ARGUMENT, 0,
                     ADCMT7470_EDGE_LINE_CMDT, 1, issued_sample, 1, (uint32_t)kind);
    if (kind == ADCMT7470_TRANSACTION_QUEUED_RESULT_ADDT &&
        fsm->config.queued_result_enabled == 0u) return simple_fault(fsm, ADCMT7470_TRANSACTION_REASON_QUEUED_DISABLED);
    if (fsm->next_sequence == 0u) return simple_fault(fsm, ADCMT7470_TRANSACTION_REASON_RECEIPT_TICKET);
    fsm->pending_kind = kind;
    fsm->pending_echo = expected_echo;
    fsm->pending_ticket.engine_id = fsm->config.engine_id;
    fsm->pending_ticket.sequence = fsm->next_sequence++;
    fsm->pending_ticket.operation_id = operation_id;
    fsm->pending_ticket.kind = kind;
    fsm->pending_ticket.issued_sample = issued_sample;
    fsm->pending_ticket.required_end_sample = required_end_sample;
    fsm->receipt_seen = 0u;
    fsm->receive_armed = 0u;
    fsm->state = ADCMT7470_TRANSACTION_EMIT_PENDING;
    *ticket_out = fsm->pending_ticket;
    return ADCMT7470_TRANSACTION_OK;
}

adcmt7470_transaction_status adcmt7470_transaction_receipt(
    adcmt7470_transaction_fsm *fsm, const adcmt7470_transaction_ticket *ticket,
    uint64_t start_sample, uint64_t end_sample)
{
    adcmt7470_edge_line_kind line;
    if (fsm == NULL) return ADCMT7470_TRANSACTION_REJECTED;
    if (fsm->state == ADCMT7470_TRANSACTION_FAULTED) return ADCMT7470_TRANSACTION_FAULT;
    if (ticket == NULL) return receipt_fault(fsm, ADCMT7470_TRANSACTION_REASON_RECEIPT_TICKET, NULL, start_sample, end_sample);
    if (fsm->state != ADCMT7470_TRANSACTION_EMIT_PENDING) return receipt_fault(fsm, ADCMT7470_TRANSACTION_REASON_RECEIPT_STATE, ticket, start_sample, end_sample);
    if (!same_ticket(ticket, &fsm->pending_ticket) || ticket->sequence == 0u)
        return receipt_fault(fsm, ADCMT7470_TRANSACTION_REASON_RECEIPT_TICKET, ticket, start_sample, end_sample);
    if (start_sample != ticket->issued_sample || end_sample < start_sample ||
        start_sample < fsm->sample_watermark ||
        end_sample < ticket->required_end_sample || !advance_watermark(fsm, end_sample))
        return receipt_fault(fsm, ADCMT7470_TRANSACTION_REASON_STALE_SAMPLE, ticket, start_sample, end_sample);
    line = (fsm->pending_kind == ADCMT7470_TRANSACTION_CONVERSION_ADDT ||
            fsm->pending_kind == ADCMT7470_TRANSACTION_QUEUED_RESULT_ADDT) ?
        ADCMT7470_EDGE_LINE_ADDT : ADCMT7470_EDGE_LINE_STDT;
    if (adcmt7470_edge_receiver_init(&fsm->receiver, line, &fsm->config.receiver_config) != ADCMT7470_EDGE_RECEIVER_OK)
        return receipt_fault(fsm, ADCMT7470_TRANSACTION_REASON_RECEIVER, ticket, start_sample, end_sample);
    fsm->emission_start_sample = start_sample;
    fsm->emission_end_sample = end_sample;
    fsm->receipt_seen = 1u;
    fsm->state = (line == ADCMT7470_EDGE_LINE_ADDT) ? ADCMT7470_TRANSACTION_WAIT_ADDT :
        (fsm->pending_kind == ADCMT7470_TRANSACTION_STATUS_STDT ?
         ADCMT7470_TRANSACTION_WAIT_STDT_STATUS : ADCMT7470_TRANSACTION_WAIT_STDT_ECHO);
    return ADCMT7470_TRANSACTION_OK;
}

adcmt7470_transaction_status adcmt7470_transaction_arm_receive_idle(
    adcmt7470_transaction_fsm *fsm, adcmt7470_edge_line_kind line,
    uint64_t idle_since_sample)
{
    if (fsm == NULL) return ADCMT7470_TRANSACTION_REJECTED;
    if (fsm->state == ADCMT7470_TRANSACTION_FAULTED) return ADCMT7470_TRANSACTION_FAULT;
    if (!wait_state(fsm->state) || fsm->receipt_seen == 0u || fsm->receive_armed != 0u)
        return fault(fsm, ADCMT7470_TRANSACTION_REASON_UNSOLICITED, 1, line, 1, idle_since_sample, 0, 0u);
    if (line != expected_line(fsm))
        return fault(fsm, ADCMT7470_TRANSACTION_REASON_WRONG_LINE, 1, line, 1, idle_since_sample, 0, 0u);
    if (!advance_watermark(fsm, idle_since_sample))
        return fault(fsm, ADCMT7470_TRANSACTION_REASON_STALE_SAMPLE, 1, line, 1, idle_since_sample, 0, 0u);
    if (adcmt7470_edge_receiver_arm_idle(&fsm->receiver, idle_since_sample) != ADCMT7470_EDGE_RECEIVER_OK)
        return fault(fsm, ADCMT7470_TRANSACTION_REASON_RECEIVER, 1, line, 1, idle_since_sample, 0, 0u);
    fsm->receive_armed = 1u;
    return ADCMT7470_TRANSACTION_OK;
}

adcmt7470_transaction_status adcmt7470_transaction_push_edge(
    adcmt7470_transaction_fsm *fsm, adcmt7470_edge_line_kind line,
    uint64_t sample_index, uint8_t post_edge_level)
{
    if (fsm == NULL) return ADCMT7470_TRANSACTION_REJECTED;
    if (fsm->state == ADCMT7470_TRANSACTION_FAULTED) return ADCMT7470_TRANSACTION_FAULT;
    if (!wait_state(fsm->state) || fsm->receipt_seen == 0u || fsm->receive_armed == 0u)
        return fault(fsm, ADCMT7470_TRANSACTION_REASON_UNSOLICITED, 1, line, 1, sample_index, 1, post_edge_level);
    if (line != expected_line(fsm)) return fault(fsm, ADCMT7470_TRANSACTION_REASON_WRONG_LINE, 1, line, 1, sample_index, 1, post_edge_level);
    if (!advance_watermark(fsm, sample_index)) return fault(fsm, ADCMT7470_TRANSACTION_REASON_STALE_SAMPLE, 1, line, 1, sample_index, 1, post_edge_level);
    if (adcmt7470_edge_receiver_push_edge(&fsm->receiver, sample_index, post_edge_level) != ADCMT7470_EDGE_RECEIVER_OK)
        return fault(fsm, ADCMT7470_TRANSACTION_REASON_MALFORMED_EDGE, 1, line, 1, sample_index, 1, post_edge_level);
    return ADCMT7470_TRANSACTION_OK;
}

adcmt7470_transaction_status adcmt7470_transaction_finish_frame(
    adcmt7470_transaction_fsm *fsm, adcmt7470_edge_line_kind line, uint64_t now_sample)
{
    adcmt7470_edge_receiver_result decoded;
    if (fsm == NULL) return ADCMT7470_TRANSACTION_REJECTED;
    if (fsm->state == ADCMT7470_TRANSACTION_FAULTED) return ADCMT7470_TRANSACTION_FAULT;
    if (!wait_state(fsm->state) || fsm->receipt_seen == 0u || fsm->receive_armed == 0u)
        return fault(fsm, ADCMT7470_TRANSACTION_REASON_UNSOLICITED, 1, line, 1, now_sample, 0, 0u);
    if (line != expected_line(fsm)) return fault(fsm, ADCMT7470_TRANSACTION_REASON_WRONG_LINE, 1, line, 1, now_sample, 0, 0u);
    if (!advance_watermark(fsm, now_sample)) return fault(fsm, ADCMT7470_TRANSACTION_REASON_STALE_SAMPLE, 1, line, 1, now_sample, 0, 0u);
    if (adcmt7470_edge_receiver_finish(&fsm->receiver, now_sample, &decoded) != ADCMT7470_EDGE_RECEIVER_OK)
        return fault(fsm, ADCMT7470_TRANSACTION_REASON_MALFORMED_EDGE, 1, line, 1, now_sample, 0, 0u);
    if (fsm->state == ADCMT7470_TRANSACTION_WAIT_STDT_ECHO &&
        (decoded.width != 16u || decoded.value != fsm->pending_echo))
        return fault(fsm, ADCMT7470_TRANSACTION_REASON_ECHO_MISMATCH, 1, line, 1, now_sample, 1, decoded.value);
    fsm->result.kind = fsm->pending_kind;
    fsm->result.value = decoded.value;
    fsm->result.width = decoded.width;
    fsm->result.addt_freshness_proven = 0u;
    fsm->result.ticket = fsm->pending_ticket;
    fsm->result.first_sample = decoded.first_sample;
    fsm->result.last_sample = decoded.last_sample;
    fsm->result.emission_start_sample = fsm->emission_start_sample;
    fsm->result.emission_end_sample = fsm->emission_end_sample;
    fsm->result_ready = 1u;
    fsm->receipt_seen = 0u;
    fsm->receive_armed = 0u;
    fsm->state = ADCMT7470_TRANSACTION_READY;
    return ADCMT7470_TRANSACTION_COMPLETE;
}

adcmt7470_transaction_status adcmt7470_transaction_timeout(
    adcmt7470_transaction_fsm *fsm, uint64_t sample_index)
{
    if (fsm == NULL) return ADCMT7470_TRANSACTION_REJECTED;
    if (fsm->state == ADCMT7470_TRANSACTION_FAULTED) return ADCMT7470_TRANSACTION_FAULT;
    if (!advance_watermark(fsm, sample_index)) return fault(fsm, ADCMT7470_TRANSACTION_REASON_STALE_SAMPLE, 0, ADCMT7470_EDGE_LINE_CMDT, 1, sample_index, 0, 0u);
    if (!wait_state(fsm->state) && fsm->state != ADCMT7470_TRANSACTION_EMIT_PENDING)
        return fault(fsm, ADCMT7470_TRANSACTION_REASON_UNSOLICITED, 0, ADCMT7470_EDGE_LINE_CMDT, 1, sample_index, 0, 0u);
    return fault(fsm, ADCMT7470_TRANSACTION_REASON_TIMEOUT, 0, ADCMT7470_EDGE_LINE_CMDT, 1, sample_index, 0, 0u);
}

int adcmt7470_transaction_take_result(adcmt7470_transaction_fsm *fsm,
                                      adcmt7470_transaction_result *out)
{
    if (fsm == NULL || out == NULL || fsm->state == ADCMT7470_TRANSACTION_FAULTED ||
        fsm->result_ready == 0u) return 0;
    *out = fsm->result;
    fsm->result_ready = 0u;
    return 1;
}
