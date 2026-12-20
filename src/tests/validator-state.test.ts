import { describe, expect, test } from "@jest/globals";
import {
  decodeVaultState,
  encodeVaultState,
  memberName,
  referenceUnit,
  userUnit,
  type VaultState,
} from "../lib/validator/state";
import { feeForCycle, tierForCycles } from "../lib/validator/transactions";

const owner = "ab".repeat(28);
const state: VaultState = {
  nextId: 3,
  members: [
    { id: 1, owner, balance: BigInt(12_000_000), paidCycles: 1, nextChargeAt: 1_797_744_000_000 },
    { id: 2, owner, balance: BigInt(2_000_000), paidCycles: 6, nextChargeAt: 1_797_750_000_000 },
  ],
};

describe("validator datum", () => {
  test("encode rồi decode giữ nguyên trạng thái", () => {
    expect(decodeVaultState(encodeVaultState(state))).toEqual(state);
  });

  test("decode từ chối datum sai constructor", () => {
    const broken = { constructor: 1, fields: [{ int: 1 }, { list: [] }] };
    expect(() => decodeVaultState(broken)).toThrow();
  });

  test("decode từ chối member thiếu trường", () => {
    const broken = {
      constructor: 0,
      fields: [
        { int: 1 },
        { list: [{ constructor: 0, fields: [{ int: 1 }] }] },
      ],
    };
    expect(() => decodeVaultState(broken)).toThrow(/5 fields/);
  });

  test("member name và unit CIP-68 đúng chuẩn", () => {
    const policy = "cd".repeat(28);
    expect(memberName(7)).toBe("4d656d626572202337");
    expect(referenceUnit(policy, 7)).toBe(`${policy}000643b0${memberName(7)}`);
    expect(userUnit(policy, 7)).toBe(`${policy}000de140${memberName(7)}`);
  });
});

describe("phí theo hạng", () => {
  const base = BigInt(10_000_000);

  test("2 kỳ đầu dùng phí gốc", () => {
    expect(feeForCycle(base, 0)).toBe(base);
    expect(feeForCycle(base, 1)).toBe(base);
  });

  test("kỳ 3-5 giảm 10%", () => {
    expect(feeForCycle(base, 2)).toBe(BigInt(9_000_000));
    expect(feeForCycle(base, 4)).toBe(BigInt(9_000_000));
  });

  test("từ kỳ 6 giảm 20% và không tăng khi lên hạng", () => {
    expect(feeForCycle(base, 5)).toBe(BigInt(8_000_000));
    let previous = feeForCycle(base, 0);
    for (let cycles = 1; cycles <= 40; cycles += 1) {
      const fee = feeForCycle(base, cycles);
      expect(fee).toBeLessThanOrEqual(previous);
      expect(fee).toBeGreaterThanOrEqual((base * BigInt(80)) / BigInt(100));
      previous = fee;
    }
  });

  test("hạng khớp số kỳ đã trả", () => {
    expect(tierForCycles(0)).toBe("Bronze");
    expect(tierForCycles(2)).toBe("Bronze");
    expect(tierForCycles(3)).toBe("Silver");
    expect(tierForCycles(5)).toBe("Silver");
    expect(tierForCycles(6)).toBe("Gold");
  });
});
