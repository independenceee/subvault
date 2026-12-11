---
name: subvault-engineer
description: Use when implementing or reviewing changes in Subvault across Next.js, React, MeshJS, Cardano Preprod, Aiken contracts, and project tests.
---

# Subvault Engineer

Use this skill for tasks that affect the Subvault application, transaction
builders, Cardano integration, smart contracts, or Preprod validation.

## Working Procedure

1. Read [AGENTS.md](../../../AGENTS.md), the relevant source files, and existing
   tests before changing code.
2. Identify whether the task crosses the frontend, server actions, transaction
   builders, contract validators, or test infrastructure.
3. Preserve unrelated working-tree changes and follow existing patterns.
4. Keep UI, transaction construction, and on-chain validation behavior aligned.
5. Update directly related documentation or examples when behavior changes.
6. Run the smallest relevant validation first, then expand only when needed.

## Project Invariants

- The application targets Cardano Preprod (`networkId = 0`).
- Provider configuration comes from server-side environment variables.
- Do not expose private keys, seed phrases, or secret Blockfrost credentials.
- Aiken contracts use Plutus V3 and the generated blueprint must stay aligned
  with contract changes.
- Subscription operations must preserve the datum, redeemer, vault output,
  membership token, and provider authorization assumptions.
- Transaction construction must account for collateral, pure ADA inputs,
  minimum UTxO, and protocol parameters.
- UI changes must remain usable for wallet connection, subscription,
  top-up, cancellation, provider charging, and transaction status feedback.

## Change Guidance

### Next.js and React

- Use the App Router and existing component/action boundaries.
- Keep server-only configuration out of client components.
- Prefer existing helpers and types before introducing new abstractions.
- Preserve loading, error, and wallet-disconnected states.

### MeshJS and Cardano

- Trace a transaction from the UI through the server action and transaction
  builder to the contract validator.
- Verify transaction hashes through the existing server-side API before
  presenting a successful confirmation.
- Do not add a fallback that silently substitutes a different wallet,
  network, provider address, or script.
- Never submit a real testnet transaction unless the user explicitly requests
  it and the required environment is available.

### Aiken Contracts

- Inspect the validator and its tests together.
- Preserve one-shot registry behavior and membership ownership rules.
- Re-run contract checks after any validator or rule change.
- Rebuild and synchronize the blueprint when the contract interface changes.

## Validation

Use the relevant commands from `package.json`:

```powershell
bun run lint
bun run test
bun run build
bun run contracts:check
bun run contracts:build
bun run test:preprod
```

For a focused change, run the narrowest test or test name first. Run the full
lint, test, and build suite for cross-cutting changes. Run Preprod tests only
when the user requests live verification and the required environment is
configured.

## Completion Checklist

- The requested behavior is implemented without weakening on-chain checks.
- Existing behavior and unrelated worktree changes are preserved.
- Tests and validation commands are reported with their actual outcomes.
- Any generated blueprint or documentation change is included when required.
- No secrets or private transaction inputs are added to source files.
