#ifndef ADCMT7470_CONFIG_EMISSION_ADAPTER_H
#define ADCMT7470_CONFIG_EMISSION_ADAPTER_H

#include <stdint.h>

#include "adcmt7470_config_session.h"
#include "adcmt7470_wire_codec.h"

#ifdef __cplusplus
extern "C" {
#endif

#define ADCMT7470_CONFIG_EMISSION_ADAPTER_SELF_MARKER UINT32_C(0x7470E065)
#define ADCMT7470_CONFIG_EMISSION_BATCH_HALF_TICKS UINT64_C(32)
#define ADCMT7470_CONFIG_EMISSION_WIRE_SHA256_SIZE 32u

typedef enum adcmt7470_config_emission_status {
    ADCMT7470_CONFIG_EMISSION_OK = 0,
    ADCMT7470_CONFIG_EMISSION_COMPLETE = 1,
    ADCMT7470_CONFIG_EMISSION_REJECTED = 2,
    ADCMT7470_CONFIG_EMISSION_FAULT = 3
} adcmt7470_config_emission_status;

/* All ticks are relative to start_coordinate.  Both native levels are idle-high. */
typedef struct adcmt7470_config_emission_batch {
    adcmt7470_config_ticket ticket;
    uint8_t wire_contract_sha256[ADCMT7470_CONFIG_EMISSION_WIRE_SHA256_SIZE];
    adcmt7470_transition_vector transitions;
    uint64_t start_coordinate;
    uint64_t required_end_coordinate;
    uint8_t initial_level;
    uint8_t final_level;
} adcmt7470_config_emission_batch;

/* Receipt is an exact backend echo; it is correlation only, not physical acknowledgement. */
typedef struct adcmt7470_config_emission_receipt {
    adcmt7470_config_ticket ticket;
    uint8_t wire_contract_sha256[ADCMT7470_CONFIG_EMISSION_WIRE_SHA256_SIZE];
    adcmt7470_transition_vector transitions;
    uint64_t start_coordinate;
    uint64_t required_end_coordinate;
    uint8_t initial_level;
    uint8_t final_level;
    uint64_t observed_start_coordinate;
    uint64_t observed_end_coordinate;
} adcmt7470_config_emission_receipt;

/* Zero-initialized, single-owner object. Do not copy or reinitialize while live. */
/* Batch/receipt objects must not alias live adapter storage (caller contract). */
typedef struct adcmt7470_config_emission_adapter {
    adcmt7470_config_session session;
    adcmt7470_config_emission_batch pending_batch;
    const struct adcmt7470_config_emission_adapter *self_binding;
    uint32_t self_marker;
    uint8_t has_pending_batch;
} adcmt7470_config_emission_adapter;

adcmt7470_config_emission_status adcmt7470_config_emission_adapter_init(
    adcmt7470_config_emission_adapter *adapter,
    const adcmt7470_config_session_config *config);

adcmt7470_config_emission_status adcmt7470_config_emission_adapter_begin(
    adcmt7470_config_emission_adapter *adapter, adcmt7470_recipe_selector selector,
    uint8_t range_index, uint64_t operation_id);

/* Rejects start > UINT64_MAX-32 before v64 publication. */
adcmt7470_config_emission_status adcmt7470_config_emission_adapter_next_batch(
    adcmt7470_config_emission_adapter *adapter, uint64_t start_coordinate,
    adcmt7470_config_emission_batch *out);

adcmt7470_config_emission_status adcmt7470_config_emission_adapter_accept_receipt(
    adcmt7470_config_emission_adapter *adapter,
    const adcmt7470_config_emission_receipt *receipt);
adcmt7470_config_emission_status adcmt7470_config_emission_adapter_cancel(
    adcmt7470_config_emission_adapter *adapter);
adcmt7470_config_emission_status adcmt7470_config_emission_adapter_timeout(
    adcmt7470_config_emission_adapter *adapter);
adcmt7470_config_emission_status adcmt7470_config_emission_adapter_finish(
    adcmt7470_config_emission_adapter *adapter);
adcmt7470_config_emission_status adcmt7470_config_emission_adapter_latch_external_fault(
    adcmt7470_config_emission_adapter *adapter);
int adcmt7470_config_emission_adapter_take_completion(
    adcmt7470_config_emission_adapter *adapter, adcmt7470_config_completion *out);
int adcmt7470_config_emission_adapter_get_shadow(
    const adcmt7470_config_emission_adapter *adapter, adcmt7470_recipe_shadow *out);

#ifdef __cplusplus
}
#endif

#endif
