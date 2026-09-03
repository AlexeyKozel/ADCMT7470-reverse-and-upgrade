#include <stddef.h>
#include <stdint.h>

#include "../adcmt7470_transaction_fsm.h"
#include "../adcmt7470_wire_codec.h"

#define CHECK(condition) do { if (!(condition)) return 0; } while (0)

static const adcmt7470_transaction_config config = {
    { 50000000u, 1500000u, 100000u, 4u }, 7u, 0u
};

static uint64_t samples(uint64_t ticks)
{
    return (ticks * UINT64_C(50000000) + UINT64_C(1500000)) / UINT64_C(3000000);
}

static int start(adcmt7470_transaction_fsm *fsm, adcmt7470_transaction_kind kind,
                 uint16_t op, uint16_t echo, uint64_t issued,
                 adcmt7470_transaction_ticket *ticket)
{
    return adcmt7470_transaction_begin(fsm, kind, op, echo, issued, issued,
                                       ticket) == ADCMT7470_TRANSACTION_OK &&
           adcmt7470_transaction_receipt(fsm, ticket, issued, issued) ==
               ADCMT7470_TRANSACTION_OK;
}

static int deliver(adcmt7470_transaction_fsm *fsm, adcmt7470_edge_line_kind line,
                   const adcmt7470_transition_vector *vector, uint64_t base)
{
    size_t i;
    uint64_t first = base + samples(4u);
    uint64_t first_tick = vector->ticks[0];
    CHECK(adcmt7470_transaction_arm_receive_idle(fsm, line, base) ==
          ADCMT7470_TRANSACTION_OK);
    for (i = 0u; i < vector->count; ++i) {
        CHECK(adcmt7470_transaction_push_edge(fsm, line,
              first + samples((uint64_t)vector->ticks[i] - first_tick),
              (uint8_t)(i & 1u)) == ADCMT7470_TRANSACTION_OK);
    }
    return adcmt7470_transaction_finish_frame(fsm, line,
        fsm->receiver.last_sample + samples(4u)) == ADCMT7470_TRANSACTION_COMPLETE;
}

static int valid_transactions(void)
{
    adcmt7470_transaction_fsm fsm;
    adcmt7470_transaction_ticket ticket;
    adcmt7470_transaction_result result;
    adcmt7470_transition_vector vector;
    adcmt7470_transaction_config queued = config;
    CHECK(adcmt7470_transaction_init(&fsm, &config, 100u) == ADCMT7470_TRANSACTION_OK);
    CHECK(adcmt7470_transaction_begin(&fsm, ADCMT7470_TRANSACTION_CONVERSION_ADDT,
          1u, 0u, 100u, 105u, &ticket) == ADCMT7470_TRANSACTION_OK);
    CHECK(adcmt7470_transaction_receipt(&fsm, &ticket, 100u, 105u) ==
          ADCMT7470_TRANSACTION_OK);
    CHECK(adcmt7470_addt32_encode(UINT32_C(0x10203040), &vector) == ADCMT7470_WIRE_OK);
    CHECK(deliver(&fsm, ADCMT7470_EDGE_LINE_ADDT, &vector, 105u));
    CHECK(adcmt7470_transaction_take_result(&fsm, &result));
    CHECK(result.value == UINT32_C(0x10203040) && result.width == 32u &&
          result.addt_freshness_proven == 0u && result.ticket.sequence == 1u &&
          result.emission_start_sample == 100u && result.emission_end_sample == 105u);
    CHECK(fsm.state == ADCMT7470_TRANSACTION_READY);

    CHECK(start(&fsm, ADCMT7470_TRANSACTION_STATUS_STDT, 2u, 0u,
                fsm.sample_watermark, &ticket));
    CHECK(adcmt7470_stdt16_encode(0x8103u, &vector) == ADCMT7470_WIRE_OK);
    CHECK(deliver(&fsm, ADCMT7470_EDGE_LINE_STDT, &vector, fsm.sample_watermark));
    CHECK(adcmt7470_transaction_take_result(&fsm, &result) && result.value == 0x8103u);

    CHECK(start(&fsm, ADCMT7470_TRANSACTION_LOOPBACK_STDT, 3u, 0x55AAu,
                fsm.sample_watermark, &ticket));
    CHECK(adcmt7470_stdt16_encode(0x55AAu, &vector) == ADCMT7470_WIRE_OK);
    CHECK(deliver(&fsm, ADCMT7470_EDGE_LINE_STDT, &vector, fsm.sample_watermark));

    queued.queued_result_enabled = 1u;
    CHECK(adcmt7470_transaction_init(&fsm, &queued, 0u) == ADCMT7470_TRANSACTION_OK);
    CHECK(start(&fsm, ADCMT7470_TRANSACTION_QUEUED_RESULT_ADDT, 4u, 0u, 0u, &ticket));
    CHECK(adcmt7470_addt32_encode(1u, &vector) == ADCMT7470_WIRE_OK);
    CHECK(deliver(&fsm, ADCMT7470_EDGE_LINE_ADDT, &vector, 0u));
    return 1;
}

static int faults_and_terminality(void)
{
    adcmt7470_transaction_fsm fsm;
    adcmt7470_transaction_ticket ticket;
    adcmt7470_transition_vector vector;
    adcmt7470_transaction_reason first;
    CHECK(adcmt7470_transaction_init(&fsm, &config, 0u) == ADCMT7470_TRANSACTION_OK);
    CHECK(adcmt7470_transaction_begin(&fsm, ADCMT7470_TRANSACTION_QUEUED_RESULT_ADDT,
          0u, 0u, 0u, 0u, &ticket) == ADCMT7470_TRANSACTION_FAULT);
    CHECK(fsm.fault_reason == ADCMT7470_TRANSACTION_REASON_QUEUED_DISABLED);

    CHECK(adcmt7470_transaction_init(&fsm, &config, 10u) == ADCMT7470_TRANSACTION_OK);
    CHECK(adcmt7470_transaction_begin(&fsm, ADCMT7470_TRANSACTION_CONVERSION_ADDT,
          9u, 0u, 10u, 12u, &ticket) == ADCMT7470_TRANSACTION_OK);
    CHECK(adcmt7470_transaction_push_edge(&fsm, ADCMT7470_EDGE_LINE_ADDT, 20u, 0u) ==
          ADCMT7470_TRANSACTION_FAULT);
    CHECK(fsm.fault_reason == ADCMT7470_TRANSACTION_REASON_UNSOLICITED);

    CHECK(adcmt7470_transaction_init(&fsm, &config, 0u) == ADCMT7470_TRANSACTION_OK);
    CHECK(adcmt7470_transaction_begin(&fsm, ADCMT7470_TRANSACTION_STATUS_STDT,
          1u, 0u, 0u, 0u, &ticket) == ADCMT7470_TRANSACTION_OK);
    ++ticket.sequence;
    CHECK(adcmt7470_transaction_receipt(&fsm, &ticket, 0u, 0u) == ADCMT7470_TRANSACTION_FAULT);
    CHECK(fsm.fault_reason == ADCMT7470_TRANSACTION_REASON_RECEIPT_TICKET);

    CHECK(adcmt7470_transaction_init(&fsm, &config, 0u) == ADCMT7470_TRANSACTION_OK);
    CHECK(start(&fsm, ADCMT7470_TRANSACTION_STATUS_STDT, 1u, 0u, 0u, &ticket));
    CHECK(adcmt7470_transaction_arm_receive_idle(&fsm, ADCMT7470_EDGE_LINE_STDT, 0u) ==
          ADCMT7470_TRANSACTION_OK);
    CHECK(adcmt7470_transaction_push_edge(&fsm, ADCMT7470_EDGE_LINE_ADDT, 100u, 0u) ==
          ADCMT7470_TRANSACTION_FAULT);
    first = fsm.fault_reason;
    CHECK(adcmt7470_transaction_timeout(&fsm, 200u) == ADCMT7470_TRANSACTION_FAULT &&
          fsm.fault_reason == first);

    CHECK(adcmt7470_transaction_init(&fsm, &config, 0u) == ADCMT7470_TRANSACTION_OK);
    CHECK(start(&fsm, ADCMT7470_TRANSACTION_LOOPBACK_STDT, 1u, 0x1111u, 0u, &ticket));
    CHECK(adcmt7470_stdt16_encode(0x2222u, &vector) == ADCMT7470_WIRE_OK);
    CHECK(deliver(&fsm, ADCMT7470_EDGE_LINE_STDT, &vector, 0u) == 0);
    CHECK(fsm.fault_reason == ADCMT7470_TRANSACTION_REASON_ECHO_MISMATCH);

    CHECK(adcmt7470_transaction_init(&fsm, &config, 0u) == ADCMT7470_TRANSACTION_OK);
    CHECK(start(&fsm, ADCMT7470_TRANSACTION_STATUS_STDT, 1u, 0u, 0u, &ticket));
    CHECK(adcmt7470_transaction_arm_receive_idle(&fsm, ADCMT7470_EDGE_LINE_STDT, 0u) ==
          ADCMT7470_TRANSACTION_OK);
    CHECK(adcmt7470_transaction_push_edge(&fsm, ADCMT7470_EDGE_LINE_STDT, 4u, 1u) ==
          ADCMT7470_TRANSACTION_FAULT);
    CHECK(fsm.fault_reason == ADCMT7470_TRANSACTION_REASON_MALFORMED_EDGE);

    CHECK(adcmt7470_transaction_init(&fsm, &config, 50u) == ADCMT7470_TRANSACTION_OK);
    CHECK(adcmt7470_transaction_timeout(&fsm, 50u) == ADCMT7470_TRANSACTION_FAULT);
    CHECK(fsm.fault_reason == ADCMT7470_TRANSACTION_REASON_UNSOLICITED);
    return 1;
}

static int stale_and_timeout(void)
{
    adcmt7470_transaction_fsm fsm;
    adcmt7470_transaction_ticket ticket;
    CHECK(adcmt7470_transaction_init(&fsm, &config, 10u) == ADCMT7470_TRANSACTION_OK);
    CHECK(adcmt7470_transaction_begin(&fsm, ADCMT7470_TRANSACTION_STATUS_STDT,
          1u, 0u, 9u, 9u, &ticket) == ADCMT7470_TRANSACTION_FAULT);
    CHECK(fsm.fault_reason == ADCMT7470_TRANSACTION_REASON_STALE_SAMPLE);
    CHECK(adcmt7470_transaction_init(&fsm, &config, 0u) == ADCMT7470_TRANSACTION_OK);
    CHECK(start(&fsm, ADCMT7470_TRANSACTION_STATUS_STDT, 1u, 0u, 0u, &ticket));
    CHECK(adcmt7470_transaction_timeout(&fsm, 5u) == ADCMT7470_TRANSACTION_FAULT);
    CHECK(fsm.fault_reason == ADCMT7470_TRANSACTION_REASON_TIMEOUT);
    return 1;
}

static int contract_guards(void)
{
    adcmt7470_transaction_fsm fsm;
    adcmt7470_transaction_ticket ticket;
    adcmt7470_transaction_result result;
    adcmt7470_transition_vector vector;
    adcmt7470_transaction_config bad = config;
    adcmt7470_transaction_fault first;
    CHECK(adcmt7470_transaction_init(&fsm, &config, 0u) == ADCMT7470_TRANSACTION_OK);
    CHECK(start(&fsm, ADCMT7470_TRANSACTION_STATUS_STDT, 1u, 0u, 0u, &ticket));
    /* Receipt does not invent idle-high observation. */
    CHECK(adcmt7470_transaction_push_edge(&fsm, ADCMT7470_EDGE_LINE_STDT, 4u, 0u) ==
          ADCMT7470_TRANSACTION_FAULT);
    CHECK(fsm.fault_reason == ADCMT7470_TRANSACTION_REASON_UNSOLICITED &&
          fsm.fault.prior_state == ADCMT7470_TRANSACTION_WAIT_STDT_STATUS &&
          fsm.fault.has_pending != 0u && fsm.fault.has_line != 0u &&
          fsm.fault.has_sample != 0u && fsm.fault.has_value != 0u &&
          fsm.fault.offending_line == ADCMT7470_EDGE_LINE_STDT &&
          fsm.fault.offending_sample == 4u && fsm.fault.offending_value == 0u);
    first = fsm.fault;
    CHECK(adcmt7470_transaction_timeout(&fsm, 9u) == ADCMT7470_TRANSACTION_FAULT &&
          fsm.fault.reason == first.reason && fsm.fault.offending_sample == first.offending_sample);

    bad.engine_id = 0u;
    CHECK(adcmt7470_transaction_init(&fsm, &bad, 0u) == ADCMT7470_TRANSACTION_FAULT &&
          fsm.fault_reason == ADCMT7470_TRANSACTION_REASON_INVALID_ARGUMENT);
    bad = config;
    bad.queued_result_enabled = 2u;
    CHECK(adcmt7470_transaction_init(&fsm, &bad, 0u) == ADCMT7470_TRANSACTION_FAULT &&
          fsm.fault_reason == ADCMT7470_TRANSACTION_REASON_INVALID_ARGUMENT);

    CHECK(adcmt7470_transaction_init(&fsm, &config, 0u) == ADCMT7470_TRANSACTION_OK);
    CHECK(adcmt7470_transaction_begin(&fsm, ADCMT7470_TRANSACTION_STATUS_STDT,
          UINT64_C(0x100000000), 0u, 5u, 10u, &ticket) == ADCMT7470_TRANSACTION_OK);
    CHECK(adcmt7470_transaction_receipt(&fsm, &ticket, 11u, 10u) == ADCMT7470_TRANSACTION_FAULT);
    CHECK(fsm.fault_reason == ADCMT7470_TRANSACTION_REASON_STALE_SAMPLE &&
          fsm.fault.has_sample != 0u && fsm.fault.offending_sample == 11u);
    CHECK(adcmt7470_transaction_init(&fsm, &config, 0u) == ADCMT7470_TRANSACTION_OK);
    CHECK(adcmt7470_transaction_begin(&fsm, ADCMT7470_TRANSACTION_STATUS_STDT,
          1u, 0u, 5u, 10u, &ticket) == ADCMT7470_TRANSACTION_OK);
    CHECK(adcmt7470_transaction_receipt(&fsm, &ticket, 5u, 9u) == ADCMT7470_TRANSACTION_FAULT);
    CHECK(fsm.fault_reason == ADCMT7470_TRANSACTION_REASON_STALE_SAMPLE);

    CHECK(adcmt7470_transaction_init(&fsm, &config, 0u) == ADCMT7470_TRANSACTION_OK);
    CHECK(start(&fsm, ADCMT7470_TRANSACTION_STATUS_STDT, 1u, 0u, 0u, &ticket));
    CHECK(adcmt7470_transaction_receipt(&fsm, &ticket, 0u, 0u) == ADCMT7470_TRANSACTION_FAULT &&
          fsm.fault_reason == ADCMT7470_TRANSACTION_REASON_RECEIPT_STATE);

    CHECK(adcmt7470_transaction_init(&fsm, &config, 0u) == ADCMT7470_TRANSACTION_OK);
    CHECK(start(&fsm, ADCMT7470_TRANSACTION_STATUS_STDT, 1u, 0u, 0u, &ticket));
    CHECK(adcmt7470_transaction_arm_receive_idle(&fsm, ADCMT7470_EDGE_LINE_STDT, 1u) ==
          ADCMT7470_TRANSACTION_OK);
    CHECK(adcmt7470_transaction_push_edge(&fsm, ADCMT7470_EDGE_LINE_STDT, 0u, 0u) ==
          ADCMT7470_TRANSACTION_FAULT && fsm.fault_reason == ADCMT7470_TRANSACTION_REASON_STALE_SAMPLE);

    CHECK(adcmt7470_transaction_init(&fsm, &config, 0u) == ADCMT7470_TRANSACTION_OK);
    CHECK(start(&fsm, ADCMT7470_TRANSACTION_STATUS_STDT, 1u, 0u, 0u, &ticket));
    CHECK(adcmt7470_transaction_timeout(&fsm, 1u) == ADCMT7470_TRANSACTION_FAULT &&
          fsm.fault.prior_state == ADCMT7470_TRANSACTION_WAIT_STDT_STATUS);
    CHECK(adcmt7470_transaction_init(&fsm, &config, 0u) == ADCMT7470_TRANSACTION_OK);
    CHECK(start(&fsm, ADCMT7470_TRANSACTION_CONVERSION_ADDT, 1u, 0u, 0u, &ticket));
    CHECK(adcmt7470_transaction_timeout(&fsm, 1u) == ADCMT7470_TRANSACTION_FAULT &&
          fsm.fault.prior_state == ADCMT7470_TRANSACTION_WAIT_ADDT);
    CHECK(adcmt7470_transaction_init(&fsm, &config, 0u) == ADCMT7470_TRANSACTION_OK);
    CHECK(start(&fsm, ADCMT7470_TRANSACTION_LOOPBACK_STDT, 1u, 0u, 0u, &ticket));
    CHECK(adcmt7470_transaction_timeout(&fsm, 1u) == ADCMT7470_TRANSACTION_FAULT &&
          fsm.fault.prior_state == ADCMT7470_TRANSACTION_WAIT_STDT_ECHO);

    CHECK(adcmt7470_transaction_init(&fsm, &config, 0u) == ADCMT7470_TRANSACTION_OK);
    CHECK(start(&fsm, ADCMT7470_TRANSACTION_STATUS_STDT, 1u, 0u, 0u, &ticket));
    CHECK(adcmt7470_stdt16_encode(0x1234u, &vector) == ADCMT7470_WIRE_OK);
    CHECK(deliver(&fsm, ADCMT7470_EDGE_LINE_STDT, &vector, 0u));
    CHECK(adcmt7470_transaction_begin(&fsm, ADCMT7470_TRANSACTION_STATUS_STDT,
          2u, 0u, fsm.sample_watermark, fsm.sample_watermark, &ticket) ==
          ADCMT7470_TRANSACTION_REJECTED);
    CHECK(fsm.state == ADCMT7470_TRANSACTION_READY &&
          adcmt7470_transaction_take_result(&fsm, &result) && result.value == 0x1234u &&
          !adcmt7470_transaction_take_result(&fsm, &result));
    return 1;
}

static int ticket_and_epoch_guards(void)
{
    adcmt7470_transaction_fsm fsm;
    adcmt7470_transaction_ticket ticket;
    adcmt7470_transaction_ticket changed;
    adcmt7470_transaction_config other = config;
    size_t i;
    /* Same-engine reinit and copying FSM storage are explicitly out of epoch guarantee. */
    for (i = 0u; i < 6u; ++i) {
        CHECK(adcmt7470_transaction_init(&fsm, &config, 0u) == ADCMT7470_TRANSACTION_OK);
        CHECK(adcmt7470_transaction_begin(&fsm, ADCMT7470_TRANSACTION_STATUS_STDT,
              UINT64_C(0x100000000), 0u, 10u, 11u, &ticket) == ADCMT7470_TRANSACTION_OK);
        changed = ticket;
        if (i == 0u) ++changed.engine_id;
        else if (i == 1u) ++changed.sequence;
        else if (i == 2u) ++changed.operation_id;
        else if (i == 3u) changed.kind = ADCMT7470_TRANSACTION_LOOPBACK_STDT;
        else if (i == 4u) ++changed.issued_sample;
        else ++changed.required_end_sample;
        CHECK(adcmt7470_transaction_receipt(&fsm, &changed, 10u, 11u) ==
              ADCMT7470_TRANSACTION_FAULT &&
              fsm.fault_reason == ADCMT7470_TRANSACTION_REASON_RECEIPT_TICKET &&
              fsm.fault.has_offending_ticket != 0u && fsm.fault.has_receipt != 0u &&
              fsm.fault.offending_ticket.sequence == changed.sequence &&
              fsm.fault.receipt_start_sample == 10u && fsm.fault.receipt_end_sample == 11u);
    }
    CHECK(adcmt7470_transaction_init(&fsm, &config, 0u) == ADCMT7470_TRANSACTION_OK);
    CHECK(adcmt7470_transaction_begin(&fsm, (adcmt7470_transaction_kind)-1,
          0u, 0u, 0u, 0u, &ticket) == ADCMT7470_TRANSACTION_FAULT &&
          fsm.fault.has_value != 0u && fsm.fault.offending_value == UINT32_MAX);
    CHECK(adcmt7470_transaction_init(&fsm, &config, 0u) == ADCMT7470_TRANSACTION_OK);
    CHECK(adcmt7470_transaction_begin(&fsm, ADCMT7470_TRANSACTION_STATUS_STDT,
          1u, 0u, 1u, 1u, &ticket) == ADCMT7470_TRANSACTION_OK);
    CHECK(adcmt7470_transaction_receipt(&fsm, &ticket, 2u, 2u) == ADCMT7470_TRANSACTION_FAULT &&
          fsm.fault_reason == ADCMT7470_TRANSACTION_REASON_STALE_SAMPLE &&
          fsm.fault.has_receipt != 0u);
    CHECK(adcmt7470_transaction_init(&fsm, &config, 0u) == ADCMT7470_TRANSACTION_OK);
    CHECK(adcmt7470_transaction_begin(&fsm, ADCMT7470_TRANSACTION_STATUS_STDT,
          1u, 0u, 0u, 0u, &ticket) == ADCMT7470_TRANSACTION_OK);
    other.engine_id = 8u;
    CHECK(adcmt7470_transaction_init(&fsm, &other, 0u) == ADCMT7470_TRANSACTION_OK);
    CHECK(adcmt7470_transaction_begin(&fsm, ADCMT7470_TRANSACTION_STATUS_STDT,
          1u, 0u, 0u, 0u, &changed) == ADCMT7470_TRANSACTION_OK);
    CHECK(adcmt7470_transaction_receipt(&fsm, &ticket, 0u, 0u) == ADCMT7470_TRANSACTION_FAULT &&
          fsm.fault_reason == ADCMT7470_TRANSACTION_REASON_RECEIPT_TICKET);
    CHECK(adcmt7470_transaction_init(&fsm, &config, 0u) == ADCMT7470_TRANSACTION_OK);
    fsm.next_sequence = 0u;
    CHECK(adcmt7470_transaction_begin(&fsm, ADCMT7470_TRANSACTION_STATUS_STDT,
          1u, 0u, 0u, 0u, &ticket) == ADCMT7470_TRANSACTION_FAULT);
    return 1;
}

int main(void)
{
    return (valid_transactions() && faults_and_terminality() && stale_and_timeout() &&
            contract_guards() && ticket_and_epoch_guards()) ? 0 : 1;
}
