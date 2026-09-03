/* Allocation-free CONFIG_ONLY recipe-emission session. */
#ifndef ADCMT7470_CONFIG_SESSION_H
#define ADCMT7470_CONFIG_SESSION_H

#include <stdint.h>

#include "adcmt7470_recipe_compiler.h"

#ifdef __cplusplus
extern "C" {
#endif

#define ADCMT7470_CONFIG_CORPUS_SHA256_SIZE 32u
#define ADCMT7470_CONFIG_SESSION_SELF_MARKER UINT32_C(0x7470C064)

typedef enum adcmt7470_config_session_state {
    ADCMT7470_CONFIG_SESSION_READY = 0,
    ADCMT7470_CONFIG_SESSION_ISSUE_READY = 1,
    ADCMT7470_CONFIG_SESSION_RECEIPT_PENDING = 2,
    ADCMT7470_CONFIG_SESSION_COMMIT_RESULT_PENDING = 3,
    ADCMT7470_CONFIG_SESSION_FAULTED = 4
} adcmt7470_config_session_state;

typedef enum adcmt7470_config_session_status {
    ADCMT7470_CONFIG_SESSION_OK = 0,
    ADCMT7470_CONFIG_SESSION_COMPLETE = 1,
    ADCMT7470_CONFIG_SESSION_REJECTED = 2,
    ADCMT7470_CONFIG_SESSION_FAULT = 3
} adcmt7470_config_session_status;

typedef enum adcmt7470_config_session_reason {
    ADCMT7470_CONFIG_REASON_NONE = 0,
    ADCMT7470_CONFIG_REASON_TICKET_MISMATCH = 1,
    ADCMT7470_CONFIG_REASON_RECEIPT_COORDINATE = 2,
    ADCMT7470_CONFIG_REASON_DUPLICATE_OR_STALE_RECEIPT = 3,
    ADCMT7470_CONFIG_REASON_TIMEOUT = 4,
    ADCMT7470_CONFIG_REASON_CANCELLED_AFTER_ISSUE = 5,
    ADCMT7470_CONFIG_REASON_INCOMPLETE_FINISH = 6,
    ADCMT7470_CONFIG_REASON_EXTERNAL_FAULT = 7
} adcmt7470_config_session_reason;

typedef enum adcmt7470_config_confidence {
    ADCMT7470_CONFIG_CONFIDENCE_NONE = 0,
    ADCMT7470_CONFIG_REPORTED_FULL_EMISSION_NO_ACK = 1
} adcmt7470_config_confidence;

typedef struct adcmt7470_config_session_config {
    uint32_t engine_id;
    uint64_t instance_epoch_id;
    uint64_t initial_session_sequence;
    adcmt7470_recipe_shadow initial_shadow;
} adcmt7470_config_session_config;

/* Value object. corpus_tag is correlation only; corpus_sha256 is the identity. */
typedef struct adcmt7470_config_ticket {
    uint32_t engine_id;
    uint64_t instance_epoch_id;
    uint64_t session_sequence;
    uint64_t operation_id;
    uint8_t corpus_sha256[ADCMT7470_CONFIG_CORPUS_SHA256_SIZE];
    uint32_t corpus_tag;
    uint64_t source_epoch_id;
    uint64_t source_generation;
    uint64_t target_generation;
    adcmt7470_recipe_selector selector;
    uint8_t range_index;
    uint8_t word_index;
    uint8_t word_count;
    uint16_t word;
    uint64_t issued_coordinate;
    uint64_t required_end_coordinate;
} adcmt7470_config_ticket;

typedef struct adcmt7470_config_receipt {
    adcmt7470_config_ticket ticket;
    uint64_t observed_start_coordinate;
    uint64_t observed_end_coordinate;
} adcmt7470_config_receipt;

typedef struct adcmt7470_config_completion {
    adcmt7470_config_ticket final_ticket;
    adcmt7470_recipe_shadow committed_shadow;
    adcmt7470_config_confidence confidence;
} adcmt7470_config_completion;

typedef struct adcmt7470_config_fault {
    adcmt7470_config_session_state prior_state;
    adcmt7470_config_session_reason reason;
    adcmt7470_config_ticket pending_ticket;
    adcmt7470_config_ticket offending_ticket;
    uint64_t observed_start_coordinate;
    uint64_t observed_end_coordinate;
    uint8_t has_pending_ticket;
    uint8_t has_offending_ticket;
    uint8_t has_receipt_coordinates;
} adcmt7470_config_fault;

/*
 * This object is single-owner, caller-serialized and must not be copied while
 * live. init may only be called on C-zero-initialized storage; arbitrary or
 * uninitialized storage is a caller contract violation. init self-binds the original address and
 * starts a distinct caller-owned identity epoch. Reinit is not a physical
 * recovery operation and instance_epoch_id reuse is forbidden. Manual memory
 * clearing/overwriting remains a caller contract, not physical recovery.
 * Output objects supplied to this API must not alias live session storage.
 */
typedef struct adcmt7470_config_session {
    adcmt7470_config_session_config config;
    adcmt7470_config_session_state state;
    adcmt7470_config_session_reason fault_reason;
    adcmt7470_config_fault fault;
    adcmt7470_recipe_shadow shadow;
    adcmt7470_recipe private_recipe;
    adcmt7470_config_ticket pending_ticket;
    adcmt7470_config_completion completion;
    uint64_t next_session_sequence;
    uint64_t active_session_sequence;
    const struct adcmt7470_config_session *self_binding;
    uint32_t self_marker;
    uint64_t accepted_coordinate_watermark;
    uint64_t operation_id;
    uint8_t next_word_index;
    uint8_t published_ticket;
    uint8_t completion_ready;
} adcmt7470_config_session;

adcmt7470_config_session_status adcmt7470_config_session_init(
    adcmt7470_config_session *session,
    const adcmt7470_config_session_config *config);

/* Preflight failures leave the session unchanged. */
adcmt7470_config_session_status adcmt7470_config_session_begin(
    adcmt7470_config_session *session, adcmt7470_recipe_selector selector,
    uint8_t range_index, uint64_t operation_id);

/*
 * Issues exactly one word ticket. Coordinates have no units or timing semantics.
 * ticket_out must not alias session storage.
 */
adcmt7470_config_session_status adcmt7470_config_session_next_issue(
    adcmt7470_config_session *session, uint64_t issued_coordinate,
    uint64_t required_end_coordinate, adcmt7470_config_ticket *ticket_out);

adcmt7470_config_session_status adcmt7470_config_session_accept_receipt(
    adcmt7470_config_session *session,
    const adcmt7470_config_receipt *receipt);

/* Before publication cancel is safe; after publication it makes shadow UNKNOWN. */
adcmt7470_config_session_status adcmt7470_config_session_cancel(
    adcmt7470_config_session *session);
adcmt7470_config_session_status adcmt7470_config_session_timeout(
    adcmt7470_config_session *session);
adcmt7470_config_session_status adcmt7470_config_session_latch_external_fault(
    adcmt7470_config_session *session);
adcmt7470_config_session_status adcmt7470_config_session_finish(
    adcmt7470_config_session *session);

/* Exactly one completion is available after a reported final word receipt. */
int adcmt7470_config_session_take_completion(
    adcmt7470_config_session *session, adcmt7470_config_completion *out);
int adcmt7470_config_session_get_shadow(const adcmt7470_config_session *session,
                                        adcmt7470_recipe_shadow *out);

#ifdef __cplusplus
}
#endif

#endif
