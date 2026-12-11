import { describe, expect, test } from "@jest/globals";
import { serializeAddressObj } from "@meshsdk/core";
import { findDistinctChangeAddress } from "../lib/cardano/subscriptions";

const PAYMENT_KEY_HASH = "00".repeat(28);
const STAKE_KEY_HASH = "11".repeat(28);

function serializeAddress(
  paymentKeyHash: string,
  stakeCredentialHash?: string,
): string {
  return serializeAddressObj(
    {
      constructor: 0,
      fields: [
        { constructor: 0, fields: [{ bytes: paymentKeyHash }] },
        stakeCredentialHash
          ? {
              constructor: 0,
              fields: [
                {
                  constructor: 0,
                  fields: [{ bytes: stakeCredentialHash }],
                },
              ],
            }
          : { constructor: 1, fields: [] },
      ],
    },
    0,
  );
}

describe("provider collection change address", () => {
  test("uses a wallet address other than the provider address", async () => {
    const providerAddress = serializeAddress(PAYMENT_KEY_HASH);
    const alternateAddress = serializeAddress(
      PAYMENT_KEY_HASH,
      STAKE_KEY_HASH,
    );

    await expect(
      findDistinctChangeAddress(
        {
          getChangeAddress: async () => providerAddress,
          getUsedAddresses: async () => [providerAddress],
          getUnusedAddresses: async () => [alternateAddress],
        },
        providerAddress,
      ),
    ).resolves.toBe(alternateAddress);
  });

  test("rejects an enterprise provider wallet without a second address", async () => {
    const providerAddress = serializeAddress(PAYMENT_KEY_HASH);

    await expect(
      findDistinctChangeAddress(
        {
          getChangeAddress: async () => providerAddress,
          getUsedAddresses: async () => [providerAddress],
          getUnusedAddresses: async () => [providerAddress],
        },
        providerAddress,
      ),
    ).rejects.toThrow("provider wallet must expose a second address");
  });
});
