#!/usr/bin/env python3
"""Reference codec for the ADCMT 7470 AFE PL ABI V2 layout.

Status: DESIGN PROPOSAL / OFFLINE. This module does not access hardware and
does not claim that the layout is implemented by a live PL image.
"""

from __future__ import annotations

import hashlib
import json
import struct
from pathlib import Path
from typing import Any, Mapping, Sequence


EXPECTED_LAYOUT_SCHEMA_SHA256 = (
    "3A12FBDC43B95F8DEC663404CA0902D83D66E7EF0B539426BA7191E3D04C46A2"
)
LAYOUT_PATH = Path(__file__).resolve().parents[1] / "abi" / "afe_pl_abi_v2_layout.json"


class AbiValidationError(ValueError):
    """Fail-closed ABI layout or record validation failure."""


_INTEGER_TYPES: dict[str, tuple[str, int, int]] = {
    "u8": ("<B", 0, (1 << 8) - 1),
    "u16": ("<H", 0, (1 << 16) - 1),
    "u32": ("<I", 0, (1 << 32) - 1),
    "u64": ("<Q", 0, (1 << 64) - 1),
    "i64": ("<q", -(1 << 63), (1 << 63) - 1),
}


def _read_layout() -> dict[str, Any]:
    raw = LAYOUT_PATH.read_bytes()
    actual_hash = hashlib.sha256(raw).hexdigest().upper()
    if actual_hash != EXPECTED_LAYOUT_SCHEMA_SHA256:
        raise AbiValidationError(
            f"layout schema SHA-256 mismatch: {actual_hash} != "
            f"{EXPECTED_LAYOUT_SCHEMA_SHA256}"
        )
    layout = json.loads(raw.decode("utf-8"))
    _validate_layout_definition(layout)
    return layout


def _validate_layout_definition(layout: Mapping[str, Any]) -> None:
    if layout.get("status") != "DESIGN PROPOSAL / OFFLINE":
        raise AbiValidationError("layout status must remain DESIGN PROPOSAL / OFFLINE")
    if layout.get("byte_order") != "little" or layout.get("bitfields_allowed") is not False:
        raise AbiValidationError("ABI requires little endian and forbids bitfields")
    if layout.get("record_alignment") != 64:
        raise AbiValidationError("ABI record alignment must be 64 bytes")
    digest = layout.get("digest", {})
    if digest.get("algorithm") != "SHA-256" or digest.get("size") != 32:
        raise AbiValidationError("ABI identity digest must be SHA-256 with 32 bytes")
    crc = layout.get("descriptor_crc", {})
    required_crc = {
        "algorithm": "CRC32C Castagnoli",
        "polynomial_reflected": "0x82F63B78",
        "initial_value": "0xFFFFFFFF",
        "xor_output": "0xFFFFFFFF",
    }
    for key, value in required_crc.items():
        if crc.get(key) != value:
            raise AbiValidationError(f"invalid descriptor CRC contract: {key}")

    enums = layout.get("enums")
    if not isinstance(enums, dict) or not enums:
        raise AbiValidationError("enums table is missing")
    for enum_name, members in enums.items():
        if not isinstance(members, dict) or not members:
            raise AbiValidationError(f"enum {enum_name} is empty")
        values = list(members.values())
        if any(isinstance(value, bool) or not isinstance(value, int) for value in values):
            raise AbiValidationError(f"enum {enum_name} has a non-integer value")
        if len(set(values)) != len(values):
            raise AbiValidationError(f"enum {enum_name} has duplicate values")

    structures = layout.get("structures")
    if not isinstance(structures, dict) or not structures:
        raise AbiValidationError("structures table is missing")
    expected_sizes = {
        "capability_block": 256,
        "submission_control": 64,
        "acquisition_descriptor": 384,
        "profile_state": 64,
        "raw_event": 256,
        "reduction_record": 256,
    }
    for structure_name, expected_size in expected_sizes.items():
        definition = structures.get(structure_name)
        if not isinstance(definition, dict):
            raise AbiValidationError(f"missing structure {structure_name}")
        if definition.get("size") != expected_size or definition.get("alignment") != 64:
            raise AbiValidationError(f"invalid size/alignment for {structure_name}")
        fields = definition.get("fields")
        if not isinstance(fields, list) or not fields:
            raise AbiValidationError(f"missing fields for {structure_name}")
        cursor = 0
        names: set[str] = set()
        for field in fields:
            if field.get("name") in names:
                raise AbiValidationError(f"duplicate field in {structure_name}")
            names.add(field["name"])
            offset = field.get("offset")
            size = field.get("size")
            field_type = field.get("type")
            if offset != cursor or not isinstance(size, int) or size <= 0:
                raise AbiValidationError(
                    f"gap/overlap/invalid size before {structure_name}.{field.get('name')}"
                )
            if field_type in _INTEGER_TYPES:
                if struct.calcsize(_INTEGER_TYPES[field_type][0]) != size:
                    raise AbiValidationError(
                        f"integer size mismatch for {structure_name}.{field['name']}"
                    )
            elif field_type != "bytes":
                raise AbiValidationError(
                    f"unsupported type for {structure_name}.{field['name']}"
                )
            enum_name = field.get("enum")
            if enum_name is not None:
                if field_type not in _INTEGER_TYPES or enum_name not in enums:
                    raise AbiValidationError(
                        f"invalid enum binding for {structure_name}.{field['name']}"
                    )
                _fmt, minimum, maximum = _INTEGER_TYPES[field_type]
                if any(value < minimum or value > maximum for value in enums[enum_name].values()):
                    raise AbiValidationError(
                        f"enum {enum_name} does not fit {structure_name}.{field['name']}"
                    )
            if field.get("reserved_zero") and field_type != "bytes":
                raise AbiValidationError("reserved fields must use byte arrays")
            if "digest" in field["name"] and size != 32:
                raise AbiValidationError("all identity digest fields must be 32 bytes")
            cursor += size
        if cursor != expected_size:
            raise AbiValidationError(f"fields do not cover {structure_name}")

    descriptor_names = {
        field["name"] for field in structures["acquisition_descriptor"]["fields"]
    }
    if any("coefficient" in name for name in descriptor_names):
        raise AbiValidationError("coefficient identity is forbidden in acquisition descriptor")
    if structures["acquisition_descriptor"].get("crc_field") != "descriptor_crc32c":
        raise AbiValidationError("descriptor CRC field is not normative")

    semantic = layout.get("semantic_contract")
    if not isinstance(semantic, dict):
        raise AbiValidationError("semantic contract is missing")
    if semantic.get("status") != "NECESSARY PRE-RUN CHECKS / NOT SUFFICIENT FOR LIVE ARM":
        raise AbiValidationError("semantic contract must retain its non-live boundary")
    for mask_name in ("known_mandatory_feature_mask", "required_platform_safety_mask"):
        mask = semantic.get(mask_name)
        if isinstance(mask, bool) or not isinstance(mask, int) or mask < 0:
            raise AbiValidationError(f"invalid semantic mask {mask_name}")
    for qualified_name, mask in semantic.get("known_flag_masks", {}).items():
        if isinstance(mask, bool) or not isinstance(mask, int) or mask < 0:
            raise AbiValidationError(f"invalid known flag mask {qualified_name}")
        structure_name, separator, field_name = qualified_name.partition(".")
        if not separator or structure_name not in structures:
            raise AbiValidationError(f"invalid flag field {qualified_name}")
        if field_name not in {field["name"] for field in structures[structure_name]["fields"]}:
            raise AbiValidationError(f"missing flag field {qualified_name}")
    for table_name in ("required_nonzero_fields", "required_nonzero_digests"):
        table = semantic.get(table_name)
        if not isinstance(table, dict):
            raise AbiValidationError(f"missing semantic table {table_name}")
        for structure_name, field_names in table.items():
            if structure_name not in structures or not isinstance(field_names, list):
                raise AbiValidationError(f"invalid {table_name} entry {structure_name}")
            existing = {field["name"] for field in structures[structure_name]["fields"]}
            if any(field_name not in existing for field_name in field_names):
                raise AbiValidationError(f"unknown field in {table_name}.{structure_name}")
    descriptor_fields = {field["name"] for field in structures["acquisition_descriptor"]["fields"]}
    for pair in semantic.get("address_size_pairs", []):
        if not isinstance(pair, list) or len(pair) != 2 or any(name not in descriptor_fields for name in pair):
            raise AbiValidationError("invalid address/size pair")
    profile_fields = {field["name"] for field in structures["profile_state"]["fields"]}
    transitions = semantic.get("profile_transition_fields")
    if not isinstance(transitions, list) or len(transitions) != 4:
        raise AbiValidationError("exactly four profile transition fields are required")
    if any(name not in profile_fields for name in transitions):
        raise AbiValidationError("unknown profile transition field")


LAYOUT = _read_layout()


def structure_definition(structure_name: str) -> Mapping[str, Any]:
    """Return the checked normative structure definition."""
    try:
        return LAYOUT["structures"][structure_name]
    except KeyError as exc:
        raise AbiValidationError(f"unknown structure {structure_name!r}") from exc


def crc32c(data: bytes | bytearray | memoryview) -> int:
    """Return reflected CRC32C Castagnoli for *data*."""
    crc = 0xFFFFFFFF
    for byte in memoryview(data).cast("B"):
        crc ^= byte
        for _ in range(8):
            crc = (crc >> 1) ^ (0x82F63B78 if crc & 1 else 0)
    return crc ^ 0xFFFFFFFF


def _field_by_name(definition: Mapping[str, Any], name: str) -> Mapping[str, Any]:
    for field in definition["fields"]:
        if field["name"] == name:
            return field
    raise AbiValidationError(f"unknown field {name!r}")


def _encode_value(field: Mapping[str, Any], value: Any) -> bytes:
    field_type = field["type"]
    size = field["size"]
    if field_type == "bytes":
        if not isinstance(value, (bytes, bytearray, memoryview)):
            raise AbiValidationError(f"{field['name']} must be bytes-like")
        encoded = bytes(value)
        if len(encoded) != size:
            raise AbiValidationError(f"{field['name']} must contain exactly {size} bytes")
        return encoded
    if isinstance(value, bool) or not isinstance(value, int):
        raise AbiValidationError(f"{field['name']} must be an integer, not bool")
    fmt, minimum, maximum = _INTEGER_TYPES[field_type]
    if value < minimum or value > maximum:
        raise AbiValidationError(f"{field['name']} is outside {field_type} range")
    return struct.pack(fmt, value)


def _validate_enum_value(field: Mapping[str, Any], value: int) -> None:
    enum_name = field.get("enum")
    if enum_name is None:
        return
    if field.get("allow_zero") and value == 0:
        return
    allowed = LAYOUT["enums"][enum_name]
    if value not in allowed.values():
        raise AbiValidationError(
            f"{field['name']} value {value} is not a member of {enum_name}"
        )


def pack_record(
    structure_name: str,
    values: Mapping[str, Any] | None = None,
    *,
    compute_descriptor_crc: bool = True,
) -> bytes:
    """Pack a structurally valid record; defaults are never runnable semantics."""
    definition = structure_definition(structure_name)
    supplied = dict(values or {})
    known = {field["name"] for field in definition["fields"]}
    unknown = set(supplied) - known
    if unknown:
        raise AbiValidationError(f"unknown fields for {structure_name}: {sorted(unknown)}")
    result = bytearray(definition["size"])
    for field in definition["fields"]:
        name = field["name"]
        required_value = field.get("required_value")
        if field.get("reserved_zero"):
            if name in supplied and any(_encode_value(field, supplied[name])):
                raise AbiValidationError(f"reserved field {name} must be zero")
            continue
        if required_value is not None:
            value = supplied.get(name, required_value)
            if value != required_value:
                raise AbiValidationError(f"{name} must equal {required_value}")
        elif name in supplied:
            value = supplied[name]
        elif field["type"] == "bytes":
            value = bytes(field["size"])
        else:
            value = 0
        start = field["offset"]
        if field["type"] != "bytes":
            _validate_enum_value(field, value)
        result[start : start + field["size"]] = _encode_value(field, value)

    crc_field_name = definition.get("crc_field")
    if crc_field_name and compute_descriptor_crc:
        if supplied.get(crc_field_name, 0) != 0:
            raise AbiValidationError("caller-supplied descriptor CRC must be zero")
        crc_field = _field_by_name(definition, crc_field_name)
        start = crc_field["offset"]
        result[start : start + crc_field["size"]] = b"\x00" * crc_field["size"]
        result[start : start + 4] = struct.pack("<I", crc32c(result))
    return bytes(result)


def unpack_record(
    structure_name: str,
    data: bytes | bytearray | memoryview,
    *,
    validate: bool = True,
) -> dict[str, Any]:
    """Unpack with structural validation only; no run permission is implied."""
    raw = bytes(data)
    if validate:
        validate_record(structure_name, raw)
    definition = structure_definition(structure_name)
    if len(raw) != definition["size"]:
        raise AbiValidationError(
            f"{structure_name} length {len(raw)} != {definition['size']}"
        )
    values: dict[str, Any] = {}
    for field in definition["fields"]:
        start = field["offset"]
        encoded = raw[start : start + field["size"]]
        if field["type"] == "bytes":
            values[field["name"]] = encoded
        else:
            values[field["name"]] = struct.unpack(_INTEGER_TYPES[field["type"]][0], encoded)[0]
    return values


def descriptor_crc32c(data: bytes | bytearray | memoryview) -> int:
    """Compute descriptor CRC with its CRC field treated as zero."""
    definition = structure_definition("acquisition_descriptor")
    raw = bytearray(data)
    if len(raw) != definition["size"]:
        raise AbiValidationError("descriptor length mismatch")
    field = _field_by_name(definition, definition["crc_field"])
    start = field["offset"]
    raw[start : start + field["size"]] = b"\x00" * field["size"]
    return crc32c(raw)


def validate_record(
    structure_name: str,
    data: bytes | bytearray | memoryview,
    *,
    verify_descriptor_crc: bool = True,
) -> None:
    """Validate structure only; this function never authorizes a submission."""
    definition = structure_definition(structure_name)
    raw = bytes(data)
    if len(raw) != definition["size"]:
        raise AbiValidationError(
            f"{structure_name} length {len(raw)} != {definition['size']}"
        )
    for field in definition["fields"]:
        start = field["offset"]
        encoded = raw[start : start + field["size"]]
        if field.get("reserved_zero") and any(encoded):
            raise AbiValidationError(f"reserved field {field['name']} is nonzero")
        if "required_value" in field:
            actual = struct.unpack(_INTEGER_TYPES[field["type"]][0], encoded)[0]
            if actual != field["required_value"]:
                raise AbiValidationError(
                    f"{field['name']} value {actual} != {field['required_value']}"
                )
        if field.get("enum") is not None:
            actual = struct.unpack(_INTEGER_TYPES[field["type"]][0], encoded)[0]
            _validate_enum_value(field, actual)
    if definition.get("crc_field") and verify_descriptor_crc:
        field = _field_by_name(definition, definition["crc_field"])
        start = field["offset"]
        stored = struct.unpack("<I", raw[start : start + 4])[0]
        computed = descriptor_crc32c(raw)
        if stored != computed:
            raise AbiValidationError(
                f"descriptor CRC32C mismatch: 0x{stored:08X} != 0x{computed:08X}"
            )


def _require_semantic_nonzero(structure_name: str, values: Mapping[str, Any]) -> None:
    contract = LAYOUT["semantic_contract"]
    for field_name in contract["required_nonzero_fields"].get(structure_name, []):
        if values[field_name] == 0:
            raise AbiValidationError(
                f"semantic {structure_name}.{field_name} must be nonzero"
            )
    for group in contract["required_any_nonzero_groups"].get(structure_name, []):
        if not any(values[field_name] != 0 for field_name in group):
            raise AbiValidationError(
                f"semantic {structure_name} identity group {group} is all zero"
            )
    for field_name in contract["required_nonzero_digests"].get(structure_name, []):
        if not any(values[field_name]):
            raise AbiValidationError(
                f"semantic {structure_name}.{field_name} digest is all zero"
            )


def _validate_known_flags(structure_name: str, values: Mapping[str, Any]) -> None:
    for qualified_name, known_mask in LAYOUT["semantic_contract"]["known_flag_masks"].items():
        owner, field_name = qualified_name.split(".", 1)
        if owner == structure_name and values[field_name] & ~known_mask:
            raise AbiValidationError(
                f"semantic {qualified_name} contains unknown mandatory bits"
            )


def validate_capability_semantics(
    data: bytes | bytearray | memoryview,
    *,
    supported_mandatory_feature_mask: int | None = None,
) -> dict[str, Any]:
    """Validate necessary session capabilities without authorizing live arm."""
    validate_record("capability_block", data)
    values = unpack_record("capability_block", data, validate=False)
    _require_semantic_nonzero("capability_block", values)
    contract = LAYOUT["semantic_contract"]
    known_mask = contract["known_mandatory_feature_mask"]
    if supported_mandatory_feature_mask is None:
        supported_mandatory_feature_mask = known_mask
    if (
        isinstance(supported_mandatory_feature_mask, bool)
        or not isinstance(supported_mandatory_feature_mask, int)
        or supported_mandatory_feature_mask < 0
        or supported_mandatory_feature_mask > (1 << 64) - 1
    ):
        raise AbiValidationError("supported mandatory feature mask is invalid")
    mandatory = values["mandatory_feature_flags"]
    required = contract["required_platform_safety_mask"]
    if mandatory & ~known_mask:
        raise AbiValidationError("capability advertises unknown mandatory feature bits")
    if mandatory & ~supported_mandatory_feature_mask:
        raise AbiValidationError("host does not support every mandatory feature bit")
    if mandatory & required != required:
        raise AbiValidationError("mandatory platform safety features are missing")
    if values["feature_flags"] & mandatory != mandatory:
        raise AbiValidationError("mandatory features are absent from feature_flags")
    if values["safety_capability_flags"] & required != required:
        raise AbiValidationError("platform safety capability mask is incomplete")
    return values


def validate_submission_semantics(
    descriptor: bytes | bytearray | memoryview,
    profile_states: Sequence[bytes | bytearray | memoryview],
    profile_manifest: bytes | bytearray | memoryview,
    *,
    capability: bytes | bytearray | memoryview,
    submission_control: bytes | bytearray | memoryview,
    supported_mandatory_feature_mask: int | None = None,
) -> None:
    """Validate a COMMITTED offline submission; this is necessary, not live arm.

    Physical-output permission still requires RTL snapshot/identity checks,
    platform guard, watchdog/clock/reset gates and the promotion gates in the
    normative specification.
    """
    capability_values = validate_capability_semantics(
        capability,
        supported_mandatory_feature_mask=supported_mandatory_feature_mask,
    )
    validate_record("submission_control", submission_control)
    control_values = unpack_record("submission_control", submission_control, validate=False)
    validate_record("acquisition_descriptor", descriptor)
    descriptor_values = unpack_record("acquisition_descriptor", descriptor, validate=False)
    _require_semantic_nonzero("acquisition_descriptor", descriptor_values)
    _validate_known_flags("submission_control", control_values)
    _validate_known_flags("acquisition_descriptor", descriptor_values)

    committed = LAYOUT["enums"]["slot_state"]["COMMITTED"]
    if control_values["slot_state"] != committed:
        raise AbiValidationError("submission semantic validation requires COMMITTED slot")
    if (
        control_values["incarnation"] == 0
        or control_values["queue_reset_generation"] == 0
        or control_values["ps_commit_sequence"] == 0
    ):
        raise AbiValidationError("submission control identity must be nonzero")
    if control_values["incarnation"] != descriptor_values["slot_incarnation"]:
        raise AbiValidationError("slot/descriptor incarnation mismatch")
    if control_values["descriptor_crc32c_copy"] != descriptor_values["descriptor_crc32c"]:
        raise AbiValidationError("submission descriptor CRC copy mismatch")
    if control_values["pl_accept_sequence"] != 0 or control_values["pl_done_sequence"] != 0:
        raise AbiValidationError("COMMITTED slot already contains PL accept/done sequence")
    if control_values["first_error_code"] != 0 or control_values["first_error_detail"] != 0:
        raise AbiValidationError("COMMITTED slot contains a prior error")

    if (
        descriptor_values["session_nonce_low"] != capability_values["session_nonce_low"]
        or descriptor_values["session_nonce_high"] != capability_values["session_nonce_high"]
    ):
        raise AbiValidationError("descriptor/capability session nonce mismatch")
    if descriptor_values["profile_isa_revision"] != capability_values["profile_isa_revision"]:
        raise AbiValidationError("descriptor/capability profile ISA revision mismatch")
    if descriptor_values["decoder_digest"] != capability_values["decoder_digest"]:
        raise AbiValidationError("descriptor/capability decoder digest mismatch")
    if descriptor_values["safety_policy_digest"] != capability_values["safety_policy_digest"]:
        raise AbiValidationError("descriptor/capability safety-policy digest mismatch")

    if isinstance(profile_states, (bytes, bytearray, memoryview)):
        raise AbiValidationError("profile_states must be a sequence of 64-byte records")
    states = list(profile_states)
    state_count = descriptor_values["profile_state_count"]
    if len(states) != state_count:
        raise AbiValidationError("profile state count does not match descriptor")
    if state_count > capability_values["max_profile_states"]:
        raise AbiValidationError("profile state count exceeds capability")
    expected_program_size = state_count * structure_definition("profile_state")["size"]
    if descriptor_values["program_size"] != expected_program_size:
        raise AbiValidationError("program size does not equal exact profile-state image")
    if descriptor_values["program_size"] > capability_values["max_profile_bytes"]:
        raise AbiValidationError("program size exceeds capability")
    if descriptor_values["maximum_raw_event_count"] > capability_values["max_raw_event_slots"]:
        raise AbiValidationError("raw-event bound exceeds capability")
    if descriptor_values["maximum_reduction_count"] > capability_values["max_reduction_slots"]:
        raise AbiValidationError("reduction bound exceeds capability")
    if descriptor_values["expected_raw_event_count"] > descriptor_values["maximum_raw_event_count"]:
        raise AbiValidationError("expected raw-event count exceeds maximum")
    if descriptor_values["maximum_total_transitions"] < state_count:
        raise AbiValidationError("total-transition bound is smaller than profile state count")
    if descriptor_values["deadline_cycle"] <= descriptor_values["earliest_start_cycle"]:
        raise AbiValidationError("descriptor deadline must follow earliest start")
    available_cycles = descriptor_values["deadline_cycle"] - descriptor_values["earliest_start_cycle"]
    if descriptor_values["maximum_total_cycles"] > available_cycles:
        raise AbiValidationError("runtime bound exceeds descriptor deadline window")

    maximum_u64 = (1 << 64) - 1
    for address_name, size_name in LAYOUT["semantic_contract"]["address_size_pairs"]:
        address = descriptor_values[address_name]
        size = descriptor_values[size_name]
        if address > maximum_u64 - size:
            raise AbiValidationError(f"{address_name}+{size_name} overflows u64")

    for raw_state in states:
        validate_record("profile_state", raw_state)
    program_image = b"".join(bytes(state) for state in states)
    manifest_image = bytes(profile_manifest)
    if hashlib.sha256(program_image).digest() != descriptor_values["program_digest"]:
        raise AbiValidationError("program digest does not bind the exact profile-state image")
    if len(manifest_image) != descriptor_values["manifest_size"]:
        raise AbiValidationError("manifest size does not match immutable manifest image")
    if hashlib.sha256(manifest_image).digest() != descriptor_values["profile_manifest_digest"]:
        raise AbiValidationError("manifest digest does not bind the exact manifest image")

    transition_names = LAYOUT["semantic_contract"]["profile_transition_fields"]
    opcodes = LAYOUT["enums"]["profile_opcode"]
    event_kinds = LAYOUT["enums"]["event_kind"]
    for index, raw_state in enumerate(states):
        state = unpack_record("profile_state", raw_state, validate=False)
        _require_semantic_nonzero("profile_state", state)
        _validate_known_flags("profile_state", state)
        if state["state_id"] != index:
            raise AbiValidationError("profile state_id must equal immutable table index")
        if state["deadline_cycle"] <= state["not_before_cycle"]:
            raise AbiValidationError("profile state deadline must follow not-before cycle")
        if state["raw_value"] & ~state["raw_mask"]:
            raise AbiValidationError("profile raw_value sets bits outside raw_mask")
        for transition_name in transition_names:
            if state[transition_name] >= state_count:
                raise AbiValidationError(f"{transition_name} is outside profile state bounds")
        if state["opcode"] == opcodes["EXPECT_ADDT"]:
            if state["expected_event_kind"] != event_kinds["ADDT"]:
                raise AbiValidationError("EXPECT_ADDT requires ADDT event kind")
        elif state["opcode"] == opcodes["EXPECT_STDT"]:
            if state["expected_event_kind"] != event_kinds["STDT"]:
                raise AbiValidationError("EXPECT_STDT requires STDT event kind")
        elif state["expected_event_kind"] != 0:
            raise AbiValidationError("non-EXPECT opcode must not claim an expected event kind")


__all__ = [
    "AbiValidationError",
    "EXPECTED_LAYOUT_SCHEMA_SHA256",
    "LAYOUT",
    "LAYOUT_PATH",
    "crc32c",
    "descriptor_crc32c",
    "pack_record",
    "structure_definition",
    "unpack_record",
    "validate_record",
    "validate_capability_semantics",
    "validate_submission_semantics",
]
