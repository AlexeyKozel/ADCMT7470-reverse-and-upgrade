/* Portable, allocation-free transaction sequencer above the edge receiver. */
#ifndef ADCMT7470_TRANSACTION_FSM_H
#define ADCMT7470_TRANSACTION_FSM_H

#include <stdint.h>

#include "adcmt7470_edge_receiver.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef enum adcmt7470_transaction_state {
    ADCMT7470_TRANSACTION_READY = 0,
    ADCMT7470_TRANSACTION_EMIT_PENDING = 1,
    ADCMT7470_TRANSACTION_WAIT_ADDT = 2,
    ADCMT7470_TRANSACTION_WAIT_STDT_STATUS = 3,
    ADCMT7470_TRANSACTION_WAIT_STDT_ECHO = 4,
    ADCMT7470_TRANSACTION_FAULTED = 5
} adcmt7470_transaction_state;

typedef enum adcmt7470_transaction_kind {
    ADCMT7470_TRANSACTION_CONVERSION_ADDT = 0,
    ADCMT7470_TRANSACTION_QUEUED_RESULT_ADDT = 1,
    ADCMT7470_TRANSACTION_STATUS_STDT = 2,
    ADCMT7470_TRANSACTION_LOOPBACK_STDT = 3
} adcmt7470_transaction_kind;

typedef enum adcmt7470_transaction_reason {
    ADCMT7470_TRANSACTION_REASON_NONE = 0,
    ADCMT7470_TRANSACTION_REASON_INVALID_ARGUMENT = 1,
    ADCMT7470_TRANSACTION_REASON_BUSY = 2,
    ADCMT7470_TRANSACTION_REASON_QUEUED_DISABLED = 3,
    ADCMT7470_TRANSACTION_REASON_RECEIPT_TICKET = 4,
    ADCMT7470_TRANSACTION_REASON_RECEIPT_STATE = 5,
    ADCMT7470_TRANSACTION_REASON_STALE_SAMPLE = 6,
    ADCMT7470_TRANSACTION_REASON_WRONG_LINE = 7,
    ADCMT7470_TRANSACTION_REASON_UNSOLICITED = 8,
    ADCMT7470_TRANSACTION_REASON_MALFORMED_EDGE = 9,
    ADCMT7470_TRANSACTION_REASON_ECHO_MISMATCH = 10,
    ADCMT7470_TRANSACTION_REASON_TIMEOUT = 11,
    ADCMT7470_TRANSACTION_REASON_RECEIVER = 12,
    ADCMT7470_TRANSACTION_REASON_RESULT_PENDING = 13
} adcmt7470_transaction_reason;

typedef enum adcmt7470_transaction_status {
    ADCMT7470_TRANSACTION_OK = 0,
    ADCMT7470_TRANSACTION_COMPLETE = 1,
    ADCMT7470_TRANSACTION_REJECTED = 2,
    ADCMT7470_TRANSACTION_FAULT = 3
} adcmt7470_transaction_status;

typedef struct adcmt7470_transaction_config {
    adcmt7470_edge_receiver_config receiver_config;
    uint32_t engine_id;
    uint8_t queued_result_enabled;
} adcmt7470_transaction_config;

/* Value object copied into the backend receipt; every member is significant. */
typedef struct adcmt7470_transaction_ticket {
    uint32_t engine_id;
    uint64_t sequence;
    uint64_t operation_id;
    adcmt7470_transaction_kind kind;
    uint64_t issued_sample;
    uint64_t required_end_sample;
} adcmt7470_transaction_ticket;

typedef struct adcmt7470_transaction_fault {
    adcmt7470_transaction_state prior_state;
    adcmt7470_transaction_reason reason;
    adcmt7470_transaction_ticket pending_ticket;
    adcmt7470_transaction_ticket offending_ticket;
    adcmt7470_transaction_kind pending_kind;
    adcmt7470_edge_line_kind offending_line;
    uint64_t offending_sample;
    uint32_t offending_value;
    uint64_t receipt_start_sample;
    uint64_t receipt_end_sample;
    uint8_t has_pending;
    uint8_t has_line;
    uint8_t has_sample;
    uint8_t has_value;
    uint8_t has_offending_ticket;
    uint8_t has_receipt;
} adcmt7470_transaction_fault;

typedef struct adcmt7470_transaction_result {
    adcmt7470_transaction_kind kind;
    uint32_t value;
    uint8_t width;
    uint8_t addt_freshness_proven;
    adcmt7470_transaction_ticket ticket;
    uint64_t first_sample;
    uint64_t last_sample;
    uint64_t emission_start_sample;
    uint64_t emission_end_sample;
} adcmt7470_transaction_result;

typedef struct adcmt7470_transaction_fsm {
    adcmt7470_transaction_config config;
    adcmt7470_edge_receiver receiver;
    adcmt7470_transaction_state state;
    adcmt7470_transaction_kind pending_kind;
    adcmt7470_transaction_reason fault_reason;
    adcmt7470_transaction_fault fault;
    uint64_t sample_watermark;
    uint64_t next_sequence;
    adcmt7470_transaction_ticket pending_ticket;
    uint16_t pending_echo;
    uint64_t emission_start_sample;
    uint64_t emission_end_sample;
    uint8_t receipt_seen;
    uint8_t receive_armed;
    uint8_t result_ready;
    adcmt7470_transaction_result result;
} adcmt7470_transaction_fsm;

adcmt7470_transaction_status adcmt7470_transaction_init(
    adcmt7470_transaction_fsm *fsm, const adcmt7470_transaction_config *config,
    uint64_t initial_sample);

/*
 * Epoch contract: replay/stale detection covers one initialized, caller-serialized,
 * noncopied FSM instance. init creates a new epoch; engine_id uniqueness/nonreuse is
 * caller-owned. Ticket equality is correlation, not authentication. FAULTED is
 * terminal until explicit init; no recovery API exists.
 */
adcmt7470_transaction_status adcmt7470_transaction_begin(
    adcmt7470_transaction_fsm *fsm, adcmt7470_transaction_kind kind,
    uint64_t operation_id, uint16_t expected_echo, uint64_t issued_sample,
    uint64_t required_end_sample, adcmt7470_transaction_ticket *ticket_out);

/* The emission backend must acknowledge the exact ticket at its scheduled start. */
adcmt7470_transaction_status adcmt7470_transaction_receipt(
    adcmt7470_transaction_fsm *fsm, const adcmt7470_transaction_ticket *ticket,
    uint64_t start_sample, uint64_t end_sample);

/* Records caller-observed idle-high; receipt completion alone is insufficient. */
adcmt7470_transaction_status adcmt7470_transaction_arm_receive_idle(
    adcmt7470_transaction_fsm *fsm, adcmt7470_edge_line_kind expected_line,
    uint64_t idle_since_sample);

adcmt7470_transaction_status adcmt7470_transaction_push_edge(
    adcmt7470_transaction_fsm *fsm, adcmt7470_edge_line_kind line,
    uint64_t sample_index, uint8_t post_edge_level);

/* Caller supplies complete captures; this only closes the receiver frame. */
adcmt7470_transaction_status adcmt7470_transaction_finish_frame(
    adcmt7470_transaction_fsm *fsm, adcmt7470_edge_line_kind line,
    uint64_t now_sample);

/* There is intentionally no implicit deadline: timeout is an explicit input. */
adcmt7470_transaction_status adcmt7470_transaction_timeout(
    adcmt7470_transaction_fsm *fsm, uint64_t sample_index);

/* Exactly once on a no-fault path. A buffered result makes begin REJECTED unchanged. */
int adcmt7470_transaction_take_result(adcmt7470_transaction_fsm *fsm,
                                      adcmt7470_transaction_result *out);

#ifdef __cplusplus
}
#endif

#endif
