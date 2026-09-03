/* Allocation-free single-owner arbiter for CONFIG_ONLY and transaction paths. */
#ifndef ADCMT7470_CONTROLLER_ARBITER_H
#define ADCMT7470_CONTROLLER_ARBITER_H

#include <stdint.h>

#include "adcmt7470_config_emission_adapter.h"
#include "adcmt7470_transaction_fsm.h"

#ifdef __cplusplus
extern "C" {
#endif

#define ADCMT7470_CONTROLLER_ARBITER_SELF_MARKER UINT32_C(0x7470A066)

typedef enum adcmt7470_controller_arbiter_state {
    ADCMT7470_CONTROLLER_ARBITER_READY = 0,
    ADCMT7470_CONTROLLER_ARBITER_CONFIG_ACTIVE = 1,
    ADCMT7470_CONTROLLER_ARBITER_CONFIG_COMPLETION_PENDING = 2,
    ADCMT7470_CONTROLLER_ARBITER_TRANSACTION_ACTIVE = 3,
    ADCMT7470_CONTROLLER_ARBITER_TRANSACTION_RESULT_PENDING = 4,
    ADCMT7470_CONTROLLER_ARBITER_FAULTED = 5
} adcmt7470_controller_arbiter_state;

typedef enum adcmt7470_controller_arbiter_status {
    ADCMT7470_CONTROLLER_ARBITER_OK = 0,
    ADCMT7470_CONTROLLER_ARBITER_COMPLETE = 1,
    ADCMT7470_CONTROLLER_ARBITER_REJECTED = 2,
    ADCMT7470_CONTROLLER_ARBITER_FAULT = 3
} adcmt7470_controller_arbiter_status;

typedef enum adcmt7470_controller_arbiter_fault_domain {
    ADCMT7470_CONTROLLER_FAULT_DOMAIN_NONE = 0,
    ADCMT7470_CONTROLLER_FAULT_DOMAIN_ARBITER = 1,
    ADCMT7470_CONTROLLER_FAULT_DOMAIN_CONFIG = 2,
    ADCMT7470_CONTROLLER_FAULT_DOMAIN_TRANSACTION = 3
} adcmt7470_controller_arbiter_fault_domain;

typedef enum adcmt7470_controller_arbiter_reason {
    ADCMT7470_CONTROLLER_REASON_NONE = 0,
    ADCMT7470_CONTROLLER_REASON_CHILD_FAULT = 1,
    ADCMT7470_CONTROLLER_REASON_EXTERNAL_FAULT = 2,
    ADCMT7470_CONTROLLER_REASON_INITIALIZATION = 3
} adcmt7470_controller_arbiter_reason;

typedef struct adcmt7470_controller_arbiter_config {
    adcmt7470_config_session_config config_session;
    adcmt7470_transaction_config transaction;
    uint64_t initial_coordinate;
} adcmt7470_controller_arbiter_config;

/* First fault only. Child reasons are snapshots, not synthesized diagnoses. */
typedef struct adcmt7470_controller_arbiter_fault {
    adcmt7470_controller_arbiter_state prior_state;
    adcmt7470_controller_arbiter_fault_domain domain;
    adcmt7470_controller_arbiter_reason reason;
    uint64_t coordinate;
    uint8_t has_coordinate;
    adcmt7470_config_session_reason config_reason;
    adcmt7470_transaction_reason transaction_reason;
} adcmt7470_controller_arbiter_fault;

/*
 * C-zero-initialized, one-shot, caller-serialized storage.  The live object is
 * address-bound and must not be copied or reinitialized.  Direct mutation,
 * reinitialization, or API use of either embedded child is forbidden by the
 * caller contract.  Output/value objects passed to the API must not alias this
 * storage.  There is no recovery API.
 */
typedef struct adcmt7470_controller_arbiter {
    adcmt7470_config_emission_adapter config_adapter;
    adcmt7470_transaction_fsm transaction;
    adcmt7470_controller_arbiter_state state;
    adcmt7470_controller_arbiter_fault fault;
    /* Cross-child committed progress, not the v62 in-flight edge watermark. */
    uint64_t coordinate_watermark;
    const struct adcmt7470_controller_arbiter *self_binding;
    uint32_t self_marker;
} adcmt7470_controller_arbiter;

adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_init(
    adcmt7470_controller_arbiter *arbiter,
    const adcmt7470_controller_arbiter_config *config);

adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_config_begin(
    adcmt7470_controller_arbiter *arbiter, adcmt7470_recipe_selector selector,
    uint8_t range_index, uint64_t operation_id);
adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_config_next_batch(
    adcmt7470_controller_arbiter *arbiter, uint64_t start_coordinate,
    adcmt7470_config_emission_batch *out);
adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_config_accept_receipt(
    adcmt7470_controller_arbiter *arbiter,
    const adcmt7470_config_emission_receipt *receipt);
adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_config_cancel(
    adcmt7470_controller_arbiter *arbiter);
adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_config_timeout(
    adcmt7470_controller_arbiter *arbiter, uint64_t coordinate);
int adcmt7470_controller_arbiter_config_take_completion(
    adcmt7470_controller_arbiter *arbiter, adcmt7470_config_completion *out);

adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_transaction_begin(
    adcmt7470_controller_arbiter *arbiter, adcmt7470_transaction_kind kind,
    uint64_t operation_id, uint16_t expected_echo, uint64_t issued_coordinate,
    uint64_t required_end_coordinate, adcmt7470_transaction_ticket *ticket_out);
adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_transaction_receipt(
    adcmt7470_controller_arbiter *arbiter,
    const adcmt7470_transaction_ticket *ticket, uint64_t start_coordinate,
    uint64_t end_coordinate);
adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_transaction_arm_receive_idle(
    adcmt7470_controller_arbiter *arbiter, adcmt7470_edge_line_kind expected_line,
    uint64_t idle_since_coordinate);
adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_transaction_push_edge(
    adcmt7470_controller_arbiter *arbiter, adcmt7470_edge_line_kind line,
    uint64_t coordinate, uint8_t post_edge_level);
adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_transaction_finish_frame(
    adcmt7470_controller_arbiter *arbiter, adcmt7470_edge_line_kind line,
    uint64_t coordinate);
adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_transaction_timeout(
    adcmt7470_controller_arbiter *arbiter, uint64_t coordinate);
int adcmt7470_controller_arbiter_transaction_take_result(
    adcmt7470_controller_arbiter *arbiter, adcmt7470_transaction_result *out);

/* Arbiter-only terminal fault: neither child is mutated and no timeout is invented. */
adcmt7470_controller_arbiter_status adcmt7470_controller_arbiter_latch_external_fault(
    adcmt7470_controller_arbiter *arbiter, uint64_t coordinate);

/* Returns cross-child committed progress only.  Preflight additionally uses a
 * published v65 batch start and v62's private in-flight sample watermark. */
int adcmt7470_controller_arbiter_get_watermark(
    const adcmt7470_controller_arbiter *arbiter, uint64_t *out);
int adcmt7470_controller_arbiter_get_fault(
    const adcmt7470_controller_arbiter *arbiter,
    adcmt7470_controller_arbiter_fault *out);

#ifdef __cplusplus
}
#endif

#endif
