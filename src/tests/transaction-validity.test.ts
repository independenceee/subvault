import { describe, expect, test } from "@jest/globals";
import { transactionSubmissionSlot } from "../lib/cardano/subscriptions";

describe("transaction submission slot", () => {
  test("reads currentSlot from the ledger validity error", () => {
    const error = {
      code: 3118,
      data: {
        currentSlot: 141_315_850,
        validityInterval: {
          invalidBefore: 141_316_006,
          invalidAfter: 141_316_126,
        },
      },
    };

    expect(transactionSubmissionSlot(error)).toBe(141_315_850);
  });

  test("reads currentSlot from a serialized error", () => {
    expect(
      transactionSubmissionSlot(
        '{"data":{"currentSlot":141315850,"validityInterval":{}}}',
      ),
    ).toBe(141_315_850);
  });

  test("falls back to SlotNo from provider errors", () => {
    expect(transactionSubmissionSlot("Unexpected error: SlotNo 141315850")).toBe(
      141_315_850,
    );
  });
});
