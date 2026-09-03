#!/usr/bin/env python3
"""Offline compiler for bounded U1 two-plane bitmap transactions.

Status: DESIGN PROPOSAL / OFFLINE.

This module only compiles and validates CMDT words which represent the fifteen
observed U1 JFET-control states.  A JFET state of ``1`` means key ON and ``0``
means key OFF.  It does not access hardware and it assigns no ADTRG, current-
source, relay, readback, or other analog semantics to a bitmap.

The family10 and family11 writes are sequential.  Consequently the emitted
plan deliberately claims neither atomicity nor a known physical result.
"""

from __future__ import annotations

import hashlib
import json
import re
from dataclasses import dataclass
from typing import Final


BITMAP_WIDTH: Final[int] = 15
BITMAP_MASK: Final[int] = (1 << BITMAP_WIDTH) - 1
BIT_TO_CONTROL_PIN: Final[tuple[str, ...]] = (
    "P26",
    "P25",
    "P24",
    "P23",
    "P22",
    "P21",
    "P20",
    "P19",
    "P18",
    "P17",
    "P16",
    "P15",
    "P13",
    "P14",
    "P29",
)
FAMILY10_BASE: Final[int] = 0x1000
FAMILY11_BASE: Final[int] = 0x1180
FAMILY11_SELECTOR_MASK: Final[int] = 0x000F
FAMILY11_BANK_MASK: Final[int] = 0x0070
MAX_GENERATION: Final[int] = (1 << 64) - 1

_STATE_DIGEST_DOMAIN: Final[bytes] = b"ADCMT7470/U1_BITMAP_STATE/V1\x00"
_PLAN_DIGEST_DOMAIN: Final[bytes] = b"ADCMT7470/U1_BITMAP_PLAN/V1\x00"
_CANONICAL_NAME = re.compile(r"[A-Z][A-Z0-9_]{0,63}\Z")


class U1BitmapValidationError(ValueError):
    """Fail-closed U1 recipe, shadow, capability, or plan failure."""


def _require_plain_int(value: object, field: str, minimum: int, maximum: int) -> int:
    if isinstance(value, bool) or not isinstance(value, int):
        raise U1BitmapValidationError(f"{field} must be a plain integer")
    if value < minimum or value > maximum:
        raise U1BitmapValidationError(
            f"{field} is out of range [{minimum}, {maximum}]"
        )
    return value


def _require_digest(value: object, field: str) -> bytes:
    if not isinstance(value, bytes) or len(value) != 32:
        raise U1BitmapValidationError(f"{field} must be exactly 32 immutable bytes")
    if value == bytes(32):
        raise U1BitmapValidationError(f"{field} must not be all zero")
    return value


def source_state_digest(bitmap: int, generation: int) -> bytes:
    """Return the canonical digest binding one exact source state identity."""

    checked_bitmap = _require_plain_int(bitmap, "bitmap", 0, BITMAP_MASK)
    checked_generation = _require_plain_int(
        generation, "generation", 1, MAX_GENERATION
    )
    image = (
        _STATE_DIGEST_DOMAIN
        + checked_generation.to_bytes(8, "little")
        + checked_bitmap.to_bytes(2, "little")
    )
    return hashlib.sha256(image).digest()


@dataclass(frozen=True, slots=True)
class U1StateIdentity:
    """Canonical identity of a proposed or externally known U1 bitmap state."""

    bitmap: int
    generation: int
    digest: bytes

    def __post_init__(self) -> None:
        _require_plain_int(self.bitmap, "state bitmap", 0, BITMAP_MASK)
        _require_plain_int(self.generation, "state generation", 1, MAX_GENERATION)
        checked_digest = _require_digest(self.digest, "state digest")
        expected = source_state_digest(self.bitmap, self.generation)
        if checked_digest != expected:
            raise U1BitmapValidationError(
                "state digest does not bind the exact bitmap/generation"
            )


def make_state_identity(bitmap: int, generation: int) -> U1StateIdentity:
    """Build a canonical exact state identity without accepting an opaque hash."""

    return U1StateIdentity(
        bitmap=bitmap,
        generation=generation,
        digest=source_state_digest(bitmap, generation),
    )


@dataclass(frozen=True, slots=True)
class U1SourceShadow:
    """External transport shadow supplied to the offline compiler.

    ``exact_known`` describes transport bookkeeping only.  It is not hardware
    readback and conveys no physical-state confidence.
    """

    identity: U1StateIdentity
    exact_known: bool

    def __post_init__(self) -> None:
        if type(self.identity) is not U1StateIdentity:
            raise U1BitmapValidationError("shadow identity must be canonical")
        if type(self.exact_known) is not bool:
            raise U1BitmapValidationError("shadow exact_known must be a boolean")


@dataclass(frozen=True, slots=True)
class U1BitmapRecipe:
    """One immutable, named, source-bound production transition recipe."""

    name: str
    expected_source: U1StateIdentity
    target_bitmap: int

    def __post_init__(self) -> None:
        if not isinstance(self.name, str) or _CANONICAL_NAME.fullmatch(self.name) is None:
            raise U1BitmapValidationError(
                "recipe name must match [A-Z][A-Z0-9_]{0,63}"
            )
        if type(self.expected_source) is not U1StateIdentity:
            raise U1BitmapValidationError("recipe source identity must be canonical")
        _require_plain_int(self.target_bitmap, "recipe target bitmap", 0, BITMAP_MASK)


@dataclass(frozen=True, slots=True)
class U1RecipeAllowlist:
    """Canonical immutable production allowlist.

    Entries must already be sorted by name.  The constructor rejects rather
    than silently normalizes unordered or duplicate input.
    """

    recipes: tuple[U1BitmapRecipe, ...]

    def __post_init__(self) -> None:
        if type(self.recipes) is not tuple or not self.recipes:
            raise U1BitmapValidationError(
                "production allowlist must be a nonempty immutable tuple"
            )
        if any(type(recipe) is not U1BitmapRecipe for recipe in self.recipes):
            raise U1BitmapValidationError("allowlist contains a noncanonical recipe")
        names = tuple(recipe.name for recipe in self.recipes)
        if names != tuple(sorted(names)):
            raise U1BitmapValidationError("allowlist recipes are not canonically sorted")
        if len(names) != len(set(names)):
            raise U1BitmapValidationError("allowlist contains duplicate recipe names")
        identities = tuple(
            (recipe.name, recipe.expected_source, recipe.target_bitmap)
            for recipe in self.recipes
        )
        if len(identities) != len(set(identities)):
            raise U1BitmapValidationError("allowlist contains duplicate recipes")

    def lookup(self, name: str) -> U1BitmapRecipe:
        if not isinstance(name, str) or _CANONICAL_NAME.fullmatch(name) is None:
            raise U1BitmapValidationError("requested recipe name is noncanonical")
        matches = tuple(recipe for recipe in self.recipes if recipe.name == name)
        if len(matches) != 1:
            raise U1BitmapValidationError("requested recipe is not uniquely allowlisted")
        return matches[0]


@dataclass(frozen=True, slots=True)
class U1PlanAction:
    """One immutable action in an offline U1 DESIGN plan."""

    kind: str
    cmdt_word: int | None = None

    def __post_init__(self) -> None:
        if self.kind == "CMDT_WORD":
            _require_plain_int(self.cmdt_word, "CMDT word", 0, 0xFFFF)
        elif self.kind == "WAIT_POLICY_BOUNDARY":
            if self.cmdt_word is not None:
                raise U1BitmapValidationError("WAIT action cannot carry a CMDT word")
        else:
            raise U1BitmapValidationError("unknown U1 plan action kind")


@dataclass(frozen=True, slots=True)
class U1PlanStage:
    """Explicit stage boundary and its ordered immutable actions."""

    name: str
    actions: tuple[U1PlanAction, ...]

    def __post_init__(self) -> None:
        if not isinstance(self.name, str) or _CANONICAL_NAME.fullmatch(self.name) is None:
            raise U1BitmapValidationError("stage name is noncanonical")
        if type(self.actions) is not tuple or not self.actions:
            raise U1BitmapValidationError("stage actions must be a nonempty tuple")
        if any(type(action) is not U1PlanAction for action in self.actions):
            raise U1BitmapValidationError("stage contains a noncanonical action")


@dataclass(frozen=True, slots=True)
class U1ConfidenceBoundary:
    """Separate evidence boundaries for the offline result."""

    submission: str = "DESIGN_ONLY_NOT_SUBMITTED"
    transport: str = "NOT_OBSERVED_NO_READBACK_CLAIM"
    physical: str = "NOT_OBSERVED_NOT_INFERRED"
    atomicity: str = "NOT_CLAIMED_SEQUENTIAL_FAMILY_WRITES"


@dataclass(frozen=True, slots=True)
class U1CompiledTransaction:
    """Immutable, source-bound offline transaction plan."""

    mode: str
    recipe_name: str
    source_identity: U1StateIdentity
    proposed_target_identity: U1StateIdentity
    stages: tuple[U1PlanStage, ...]
    confidence: U1ConfidenceBoundary
    plan_digest: bytes

    @property
    def actions(self) -> tuple[U1PlanAction, ...]:
        return tuple(action for stage in self.stages for action in stage.actions)


def encode_family10(bitmap: int) -> int:
    """Map bitmap bits 0..7 to family10 bits 0..7 (P26..P19)."""

    checked = _require_plain_int(bitmap, "bitmap", 0, BITMAP_MASK)
    return FAMILY10_BASE | (checked & 0x00FF)


def encode_family11(bitmap: int) -> int:
    """Map bits 8..14 to family11 bits 0..6.

    Bitmap bits 8..11 map to P18..P15.  Bits 12, 13, and 14 map to
    bank controls P13, P14, and P29 respectively.
    """

    checked = _require_plain_int(bitmap, "bitmap", 0, BITMAP_MASK)
    return FAMILY11_BASE | ((checked >> 8) & 0x007F)


def _family11_selectors_banks_off(bitmap: int) -> int:
    return FAMILY11_BASE | ((bitmap >> 8) & FAMILY11_SELECTOR_MASK)


def _expected_stages(bitmap: int) -> tuple[U1PlanStage, ...]:
    return (
        U1PlanStage(
            "BANKS_OFF",
            (
                U1PlanAction("CMDT_WORD", FAMILY11_BASE),
                U1PlanAction("WAIT_POLICY_BOUNDARY"),
            ),
        ),
        U1PlanStage(
            "LOAD_SELECTORS_BANKS_OFF",
            (
                U1PlanAction("CMDT_WORD", encode_family10(bitmap)),
                U1PlanAction("CMDT_WORD", _family11_selectors_banks_off(bitmap)),
                U1PlanAction("WAIT_POLICY_BOUNDARY"),
            ),
        ),
        U1PlanStage(
            "ENABLE_TARGET_BANKS",
            (U1PlanAction("CMDT_WORD", encode_family11(bitmap)),),
        ),
    )


def _canonical_plan_image(
    mode: str,
    recipe_name: str,
    source_identity: U1StateIdentity,
    proposed_target_identity: U1StateIdentity,
    stages: tuple[U1PlanStage, ...],
    confidence: U1ConfidenceBoundary,
) -> bytes:
    document = {
        "confidence": {
            "atomicity": confidence.atomicity,
            "physical": confidence.physical,
            "submission": confidence.submission,
            "transport": confidence.transport,
        },
        "mode": mode,
        "proposed_target": {
            "bitmap": proposed_target_identity.bitmap,
            "digest": proposed_target_identity.digest.hex().upper(),
            "generation": proposed_target_identity.generation,
        },
        "recipe_name": recipe_name,
        "source": {
            "bitmap": source_identity.bitmap,
            "digest": source_identity.digest.hex().upper(),
            "generation": source_identity.generation,
        },
        "stages": [
            {
                "actions": [
                    {"cmdt_word": action.cmdt_word, "kind": action.kind}
                    for action in stage.actions
                ],
                "name": stage.name,
            }
            for stage in stages
        ],
        "status": "DESIGN_PROPOSAL_OFFLINE",
    }
    return _PLAN_DIGEST_DOMAIN + json.dumps(
        document, ensure_ascii=True, sort_keys=True, separators=(",", ":")
    ).encode("ascii")


def _compile(
    *,
    mode: str,
    recipe_name: str,
    target_bitmap: int,
    source_shadow: U1SourceShadow,
) -> U1CompiledTransaction:
    if type(source_shadow) is not U1SourceShadow:
        raise U1BitmapValidationError("source shadow is absent or noncanonical")
    if not source_shadow.exact_known:
        raise U1BitmapValidationError("source shadow is not exact-known")
    checked_target = _require_plain_int(
        target_bitmap, "transaction target bitmap", 0, BITMAP_MASK
    )
    if source_shadow.identity.generation == MAX_GENERATION:
        raise U1BitmapValidationError("source generation cannot wrap")
    proposed_target = make_state_identity(
        checked_target, source_shadow.identity.generation + 1
    )
    stages = _expected_stages(checked_target)
    confidence = U1ConfidenceBoundary()
    plan_digest = hashlib.sha256(
        _canonical_plan_image(
            mode,
            recipe_name,
            source_shadow.identity,
            proposed_target,
            stages,
            confidence,
        )
    ).digest()
    transaction = U1CompiledTransaction(
        mode=mode,
        recipe_name=recipe_name,
        source_identity=source_shadow.identity,
        proposed_target_identity=proposed_target,
        stages=stages,
        confidence=confidence,
        plan_digest=plan_digest,
    )
    validate_compiled_transaction(transaction)
    return transaction


def compile_production_recipe(
    recipe_name: str,
    *,
    allowlist: U1RecipeAllowlist,
    source_shadow: U1SourceShadow,
) -> U1CompiledTransaction:
    """Compile one exact, named, allowlisted production transition."""

    if type(allowlist) is not U1RecipeAllowlist:
        raise U1BitmapValidationError("production allowlist is absent or noncanonical")
    recipe = allowlist.lookup(recipe_name)
    if type(source_shadow) is not U1SourceShadow:
        raise U1BitmapValidationError("source shadow is absent or noncanonical")
    if not source_shadow.exact_known:
        raise U1BitmapValidationError("source shadow is not exact-known")
    if source_shadow.identity != recipe.expected_source:
        raise U1BitmapValidationError("source shadow does not match the named recipe")
    return _compile(
        mode="PRODUCTION_ALLOWLIST",
        recipe_name=recipe.name,
        target_bitmap=recipe.target_bitmap,
        source_shadow=source_shadow,
    )


_RESEARCH_CAPABILITY_TOKEN: Final[object] = object()


class ResearchOverrideCapability:
    """Process-local marker separating research override from production.

    This marker is an API guardrail, not an authentication or authorization
    mechanism.  It is deliberately created only by an explicitly named call.
    """

    __slots__ = ("_token",)

    def __init__(self, token: object) -> None:
        if token is not _RESEARCH_CAPABILITY_TOKEN:
            raise U1BitmapValidationError("invalid research override capability")
        self._token = token


def create_research_override_capability(
    *, explicitly_authorized: bool = False
) -> ResearchOverrideCapability:
    """Create a separate research capability; omission/default always denies."""

    if explicitly_authorized is not True:
        raise U1BitmapValidationError("research override is not explicitly authorized")
    return ResearchOverrideCapability(_RESEARCH_CAPABILITY_TOKEN)


def compile_research_override(
    target_bitmap: int,
    *,
    expected_source: U1StateIdentity,
    source_shadow: U1SourceShadow,
    capability: ResearchOverrideCapability | None = None,
) -> U1CompiledTransaction:
    """Compile a raw bitmap only under the separate research capability.

    The raw bitmap still has only U1 JFET-control meaning.  No analog function,
    safety, transport completion, physical application, or readback is implied.
    """

    if type(capability) is not ResearchOverrideCapability:
        raise U1BitmapValidationError("research override capability is required")
    if capability._token is not _RESEARCH_CAPABILITY_TOKEN:
        raise U1BitmapValidationError("research override capability is invalid")
    if type(expected_source) is not U1StateIdentity:
        raise U1BitmapValidationError("expected research source is noncanonical")
    if type(source_shadow) is not U1SourceShadow:
        raise U1BitmapValidationError("source shadow is absent or noncanonical")
    if not source_shadow.exact_known:
        raise U1BitmapValidationError("source shadow is not exact-known")
    if source_shadow.identity != expected_source:
        raise U1BitmapValidationError("research source shadow mismatch")
    return _compile(
        mode="RESEARCH_OVERRIDE",
        recipe_name="RESEARCH_OVERRIDE",
        target_bitmap=target_bitmap,
        source_shadow=source_shadow,
    )


def validate_compiled_transaction(transaction: U1CompiledTransaction) -> None:
    """Revalidate an immutable transaction and its canonical plan digest."""

    if type(transaction) is not U1CompiledTransaction:
        raise U1BitmapValidationError("compiled transaction is noncanonical")
    if transaction.mode not in {"PRODUCTION_ALLOWLIST", "RESEARCH_OVERRIDE"}:
        raise U1BitmapValidationError("compiled transaction mode is invalid")
    if not isinstance(transaction.recipe_name, str) or _CANONICAL_NAME.fullmatch(
        transaction.recipe_name
    ) is None:
        raise U1BitmapValidationError("compiled recipe name is noncanonical")
    if type(transaction.source_identity) is not U1StateIdentity:
        raise U1BitmapValidationError("compiled source identity is noncanonical")
    if type(transaction.proposed_target_identity) is not U1StateIdentity:
        raise U1BitmapValidationError("compiled target identity is noncanonical")
    if transaction.proposed_target_identity.generation != (
        transaction.source_identity.generation + 1
    ):
        raise U1BitmapValidationError("compiled target generation is not monotonic")
    if type(transaction.stages) is not tuple or any(
        type(stage) is not U1PlanStage for stage in transaction.stages
    ):
        raise U1BitmapValidationError("compiled stages are noncanonical")
    expected_stages = _expected_stages(transaction.proposed_target_identity.bitmap)
    if transaction.stages != expected_stages:
        raise U1BitmapValidationError("compiled stage sequence is not canonical")
    if type(transaction.confidence) is not U1ConfidenceBoundary:
        raise U1BitmapValidationError("compiled confidence boundary is noncanonical")
    if transaction.confidence != U1ConfidenceBoundary():
        raise U1BitmapValidationError("compiled transaction overclaims confidence")
    checked_plan_digest = _require_digest(transaction.plan_digest, "plan digest")
    expected_plan_digest = hashlib.sha256(
        _canonical_plan_image(
            transaction.mode,
            transaction.recipe_name,
            transaction.source_identity,
            transaction.proposed_target_identity,
            transaction.stages,
            transaction.confidence,
        )
    ).digest()
    if checked_plan_digest != expected_plan_digest:
        raise U1BitmapValidationError("compiled plan digest mismatch")


__all__ = [
    "BITMAP_MASK",
    "BITMAP_WIDTH",
    "BIT_TO_CONTROL_PIN",
    "FAMILY10_BASE",
    "FAMILY11_BASE",
    "ResearchOverrideCapability",
    "U1BitmapRecipe",
    "U1BitmapValidationError",
    "U1CompiledTransaction",
    "U1ConfidenceBoundary",
    "U1PlanAction",
    "U1PlanStage",
    "U1RecipeAllowlist",
    "U1SourceShadow",
    "U1StateIdentity",
    "compile_production_recipe",
    "compile_research_override",
    "create_research_override_capability",
    "encode_family10",
    "encode_family11",
    "make_state_identity",
    "source_state_digest",
    "validate_compiled_transaction",
]
