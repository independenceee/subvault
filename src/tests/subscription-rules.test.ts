import { describe, expect, test } from "@jest/globals";
import {
  feeForNextCycle,
  formatAda,
  formatCountdown,
  tierForCycles,
} from "../lib/cardano/subscriptions";

describe("subscription fee rules", () => {
  test.each([
    [1, "Bronze", BigInt(10_000_000)],
    [2, "Bronze", BigInt(9_000_000)],
    [3, "Silver", BigInt(9_000_000)],
    [5, "Silver", BigInt(8_000_000)],
    [6, "Gold", BigInt(8_000_000)],
  ] as const)(
    "uses the correct tier and next fee after %i paid cycles",
    (cycles, tier, fee) => {
      expect(tierForCycles(cycles)).toBe(tier);
      expect(feeForNextCycle(cycles)).toBe(fee);
    },
  );

  test("formats lovelace as ADA", () => {
    expect(formatAda(BigInt(10_000_000))).toBe("10.000000");
    expect(formatAda(BigInt(9_250_000))).toBe("9.250000");
  });

  test("formats countdown without negative values", () => {
    const now = 1_000_000;
    expect(formatCountdown(now + 65_000, now)).toBe("01:05");
    expect(formatCountdown(now - 1_000, now)).toBe("00:00");
  });
});
