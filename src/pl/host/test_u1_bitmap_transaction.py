#!/usr/bin/env python3
"""Deterministic negative tests for the offline U1 bitmap compiler."""

from __future__ import annotations

import dataclasses
import unittest

from u1_bitmap_transaction import (
    BITMAP_MASK,
    BIT_TO_CONTROL_PIN,
    FAMILY11_BASE,
    ResearchOverrideCapability,
    U1BitmapRecipe,
    U1BitmapValidationError,
    U1CompiledTransaction,
    U1ConfidenceBoundary,
    U1PlanAction,
    U1PlanStage,
    U1RecipeAllowlist,
    U1SourceShadow,
    U1StateIdentity,
    compile_production_recipe,
    compile_research_override,
    create_research_override_capability,
    encode_family10,
    encode_family11,
    make_state_identity,
    source_state_digest,
    validate_compiled_transaction,
)


class U1BitmapTransactionTests(unittest.TestCase):
    def setUp(self) -> None:
        self.source = make_state_identity(0x0000, 7)
        self.shadow = U1SourceShadow(self.source, exact_known=True)
        self.recipe = U1BitmapRecipe(
            "U1_TEST_VECTOR_A", expected_source=self.source, target_bitmap=0x7BFF
        )
        self.allowlist = U1RecipeAllowlist((self.recipe,))

    def test_exact_mapping_for_full_fifteen_bit_bitmap(self) -> None:
        self.assertEqual(
            BIT_TO_CONTROL_PIN,
            (
                "P26", "P25", "P24", "P23", "P22", "P21", "P20", "P19",
                "P18", "P17", "P16", "P15", "P13", "P14", "P29",
            ),
        )
        self.assertEqual(encode_family10(0x7FFF), 0x10FF)
        self.assertEqual(encode_family11(0x7FFF), 0x11FF)
        self.assertEqual(encode_family10(0x7DDF), 0x10DF)
        self.assertEqual(encode_family11(0x7DDF), 0x11FD)
        self.assertEqual(encode_family10(1 << 0), 0x1001)   # P26
        self.assertEqual(encode_family10(1 << 7), 0x1080)   # P19
        self.assertEqual(encode_family11(1 << 8), 0x1181)   # P18
        self.assertEqual(encode_family11(1 << 11), 0x1188)  # P15
        self.assertEqual(encode_family11(1 << 12), 0x1190)  # P13
        self.assertEqual(encode_family11(1 << 13), 0x11A0)  # P14
        self.assertEqual(encode_family11(1 << 14), 0x11C0)  # P29

    def test_production_sequence_is_staged_nonatomic_design_only(self) -> None:
        transaction = compile_production_recipe(
            "U1_TEST_VECTOR_A", allowlist=self.allowlist, source_shadow=self.shadow
        )
        self.assertEqual(transaction.mode, "PRODUCTION_ALLOWLIST")
        self.assertEqual(
            tuple(stage.name for stage in transaction.stages),
            ("BANKS_OFF", "LOAD_SELECTORS_BANKS_OFF", "ENABLE_TARGET_BANKS"),
        )
        actions = transaction.actions
        self.assertEqual(
            tuple((action.kind, action.cmdt_word) for action in actions),
            (
                ("CMDT_WORD", 0x1180),
                ("WAIT_POLICY_BOUNDARY", None),
                ("CMDT_WORD", 0x10FF),
                ("CMDT_WORD", 0x118B),
                ("WAIT_POLICY_BOUNDARY", None),
                ("CMDT_WORD", 0x11FB),
            ),
        )
        self.assertEqual(transaction.proposed_target_identity.bitmap, 0x7BFF)
        self.assertEqual(transaction.proposed_target_identity.generation, 8)
        self.assertEqual(transaction.confidence.submission, "DESIGN_ONLY_NOT_SUBMITTED")
        self.assertIn("NO_READBACK", transaction.confidence.transport)
        self.assertIn("NOT_OBSERVED", transaction.confidence.physical)
        self.assertIn("NOT_CLAIMED", transaction.confidence.atomicity)
        validate_compiled_transaction(transaction)

    def test_same_input_produces_same_canonical_plan_digest(self) -> None:
        first = compile_production_recipe(
            self.recipe.name, allowlist=self.allowlist, source_shadow=self.shadow
        )
        second = compile_production_recipe(
            self.recipe.name, allowlist=self.allowlist, source_shadow=self.shadow
        )
        self.assertEqual(first, second)
        self.assertEqual(first.plan_digest, second.plan_digest)
        self.assertEqual(len(first.plan_digest), 32)
        self.assertNotEqual(first.plan_digest, bytes(32))

    def test_unknown_recipe_and_noncanonical_name_are_denied(self) -> None:
        for name in ("UNKNOWN", "u1_test_vector_a", "U1-TEST", ""):
            with self.subTest(name=name):
                with self.assertRaises(U1BitmapValidationError):
                    compile_production_recipe(
                        name, allowlist=self.allowlist, source_shadow=self.shadow
                    )

    def test_mutable_unsorted_and_duplicate_allowlists_are_denied(self) -> None:
        second = U1BitmapRecipe(
            "U1_TEST_VECTOR_0", expected_source=self.source, target_bitmap=1
        )
        with self.assertRaisesRegex(U1BitmapValidationError, "immutable tuple"):
            U1RecipeAllowlist([self.recipe])  # type: ignore[arg-type]
        with self.assertRaisesRegex(U1BitmapValidationError, "sorted"):
            U1RecipeAllowlist((self.recipe, second))
        duplicate_name = U1BitmapRecipe(
            self.recipe.name, expected_source=self.source, target_bitmap=2
        )
        with self.assertRaisesRegex(U1BitmapValidationError, "duplicate recipe names"):
            U1RecipeAllowlist((self.recipe, duplicate_name))

    def test_noncanonical_recipe_and_out_of_range_bitmap_are_denied(self) -> None:
        for name in ("lower", "HAS SPACE", "_LEADING", "A" * 65):
            with self.subTest(name=name):
                with self.assertRaises(U1BitmapValidationError):
                    U1BitmapRecipe(name, self.source, 1)
        for bitmap in (-1, BITMAP_MASK + 1, True, 1.0):
            with self.subTest(bitmap=bitmap):
                with self.assertRaises(U1BitmapValidationError):
                    encode_family10(bitmap)  # type: ignore[arg-type]

    def test_zero_short_and_mismatched_source_digest_are_denied(self) -> None:
        valid_digest = source_state_digest(1, 2)
        self.assertEqual(len(valid_digest), 32)
        for digest in (bytes(32), bytes(31), valid_digest[:-1] + b"\x00"):
            with self.subTest(digest=digest):
                with self.assertRaises(U1BitmapValidationError):
                    U1StateIdentity(1, 2, digest)
        with self.assertRaises(U1BitmapValidationError):
            U1StateIdentity(1, 2, bytearray(valid_digest))  # type: ignore[arg-type]

    def test_unknown_and_mismatched_shadow_are_denied(self) -> None:
        unknown = U1SourceShadow(self.source, exact_known=False)
        with self.assertRaisesRegex(U1BitmapValidationError, "not exact-known"):
            compile_production_recipe(
                self.recipe.name, allowlist=self.allowlist, source_shadow=unknown
            )
        other = make_state_identity(1, self.source.generation)
        mismatch = U1SourceShadow(other, exact_known=True)
        with self.assertRaisesRegex(U1BitmapValidationError, "does not match"):
            compile_production_recipe(
                self.recipe.name, allowlist=self.allowlist, source_shadow=mismatch
            )
        with self.assertRaises(U1BitmapValidationError):
            compile_production_recipe(
                self.recipe.name,
                allowlist=self.allowlist,
                source_shadow=None,  # type: ignore[arg-type]
            )

    def test_generation_zero_invalid_and_wrap_are_denied(self) -> None:
        for generation in (0, -1, True, 1.0):
            with self.subTest(generation=generation):
                with self.assertRaises(U1BitmapValidationError):
                    make_state_identity(0, generation)  # type: ignore[arg-type]
        final = make_state_identity(0, (1 << 64) - 1)
        final_recipe = U1BitmapRecipe("FINAL", final, 1)
        with self.assertRaisesRegex(U1BitmapValidationError, "cannot wrap"):
            compile_production_recipe(
                "FINAL",
                allowlist=U1RecipeAllowlist((final_recipe,)),
                source_shadow=U1SourceShadow(final, exact_known=True),
            )

    def test_research_override_is_default_deny_and_source_bound(self) -> None:
        with self.assertRaisesRegex(U1BitmapValidationError, "not explicitly"):
            create_research_override_capability()
        with self.assertRaisesRegex(U1BitmapValidationError, "capability is required"):
            compile_research_override(
                3, expected_source=self.source, source_shadow=self.shadow
            )
        with self.assertRaises(U1BitmapValidationError):
            ResearchOverrideCapability(object())
        capability = create_research_override_capability(explicitly_authorized=True)
        mismatch = make_state_identity(1, 7)
        with self.assertRaisesRegex(U1BitmapValidationError, "mismatch"):
            compile_research_override(
                3,
                expected_source=mismatch,
                source_shadow=self.shadow,
                capability=capability,
            )
        transaction = compile_research_override(
            3,
            expected_source=self.source,
            source_shadow=self.shadow,
            capability=capability,
        )
        self.assertEqual(transaction.mode, "RESEARCH_OVERRIDE")
        self.assertEqual(transaction.proposed_target_identity.bitmap, 3)
        self.assertEqual(transaction.actions[-1].cmdt_word, 0x1180)

    def test_validator_rejects_stage_confidence_and_plan_digest_tampering(self) -> None:
        transaction = compile_production_recipe(
            self.recipe.name, allowlist=self.allowlist, source_shadow=self.shadow
        )
        changed_action = U1PlanAction("CMDT_WORD", FAMILY11_BASE | 0x10)
        changed_stage = U1PlanStage(
            transaction.stages[-1].name, (changed_action,)
        )
        changed_stages = transaction.stages[:-1] + (changed_stage,)
        with self.assertRaisesRegex(U1BitmapValidationError, "not canonical"):
            validate_compiled_transaction(
                dataclasses.replace(transaction, stages=changed_stages)
            )
        overclaim = U1ConfidenceBoundary(physical="PHYSICALLY_CONFIRMED")
        with self.assertRaisesRegex(U1BitmapValidationError, "overclaims"):
            validate_compiled_transaction(
                dataclasses.replace(transaction, confidence=overclaim)
            )
        with self.assertRaisesRegex(U1BitmapValidationError, "digest mismatch"):
            validate_compiled_transaction(
                dataclasses.replace(transaction, plan_digest=bytes([0x55]) * 32)
            )

    def test_invalid_action_stage_and_transaction_forms_are_denied(self) -> None:
        with self.assertRaises(U1BitmapValidationError):
            U1PlanAction("UNKNOWN")
        with self.assertRaises(U1BitmapValidationError):
            U1PlanAction("WAIT_POLICY_BOUNDARY", 1)
        with self.assertRaises(U1BitmapValidationError):
            U1PlanAction("CMDT_WORD", None)
        with self.assertRaises(U1BitmapValidationError):
            U1PlanStage("BAD-STAGE", (U1PlanAction("WAIT_POLICY_BOUNDARY"),))
        with self.assertRaises(U1BitmapValidationError):
            U1PlanStage("EMPTY", ())
        with self.assertRaises(U1BitmapValidationError):
            validate_compiled_transaction(None)  # type: ignore[arg-type]

    def test_dataclasses_are_frozen(self) -> None:
        transaction = compile_production_recipe(
            self.recipe.name, allowlist=self.allowlist, source_shadow=self.shadow
        )
        for value, field, replacement in (
            (self.source, "bitmap", 1),
            (self.recipe, "name", "OTHER"),
            (self.allowlist, "recipes", ()),
            (transaction, "mode", "OTHER"),
        ):
            with self.subTest(type=type(value).__name__):
                with self.assertRaises(dataclasses.FrozenInstanceError):
                    setattr(value, field, replacement)


if __name__ == "__main__":
    unittest.main()
