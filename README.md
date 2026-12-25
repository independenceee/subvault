<p align="center">
  <img src="./public/logo.svg" alt="Web3 Subscription Vault logo" width="144" height="144">
</p>

<h1 align="center">Web3 Subscription Vault</h1>

<p align="center">
  <strong>A decentralized recurring-subscription vault on Cardano Preprod: one Aiken Plutus V3 script, one pooled state UTxO, and batch charges for N members in a single transaction.</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Aiken-1.1.24-0052CC?style=flat-square&logo=aiken&logoColor=white" alt="Aiken 1.1.24">
  <img src="https://img.shields.io/badge/Cardano-Preprod-0033AD?style=flat-square&logo=cardano&logoColor=white" alt="Cardano Preprod">
  <img src="https://img.shields.io/badge/Plutus-V3-0033AD?style=flat-square" alt="Plutus V3">
  <img src="https://img.shields.io/badge/MeshJS-2.0-149ECA?style=flat-square" alt="MeshJS 2.0">
  <img src="https://img.shields.io/badge/Next.js-16.5-black?style=flat-square&logo=nextdotjs&logoColor=white" alt="Next.js 16.5">
  <img src="https://img.shields.io/badge/React-19-61DAFB?style=flat-square&logo=react&logoColor=0b0e15" alt="React 19">
  <img src="https://img.shields.io/badge/TypeScript-strict-3178C6?style=flat-square&logo=typescript&logoColor=white" alt="TypeScript strict">
  <img src="https://img.shields.io/badge/Bun-1.4%2B-f9f1e1?style=flat-square&logo=bun&logoColor=0b0e15" alt="Bun 1.4+">
  <img src="https://img.shields.io/badge/license-private-6b7280?style=flat-square" alt="Private license">
</p>

> **Network scope:** This project targets **Cardano Preprod** only. It uses a one-shot seed UTxO and CIP-68 membership tokens; never commit `APP_MNEMONIC` or real mainnet keys.

---

## Table of contents

- [Overview](#overview)
- [Pooled vs sharded design](#pooled-vs-sharded-design)
- [Feature overview](#feature-overview)
- [Architecture](#architecture)
- [On-chain design](#on-chain-design)
- [Tech stack](#tech-stack)
- [Requirements](#requirements)
- [Getting started](#getting-started)
- [Available scripts](#available-scripts)
- [Project structure](#project-structure)
- [Preprod results](#preprod-results)
- [Security and privacy](#security-and-privacy)
- [Testing and quality](#testing-and-quality)
- [Known limitations](#known-limitations)
- [License](#license)

## Overview

Web3 Subscription Vault is a functional on-chain subscription manager built with **Aiken (Plutus V3)**, **MeshJS**, and a **Next.js App Router** web interface. Unlike the usual per-vault approach where every subscriber owns a dedicated UTxO, this project uses a **pooled state machine**: all members live inside a single validator UTxO datum, and a single script run can charge any number of due members at once.

Key architectural properties:

- **One script, three roles** — the same validator serves as the spend script, the pool NFT minting policy, and the CIP-68 `#100`/`#222` membership token policy.
- **Pool NFT + one-shot seed** — the pool UTxO is identified by a unique NFT minted from a parameterized pure-ADA seed UTxO; junk UTxOs cannot corrupt operations and the pool cannot be re-initialized.
- **Deterministic state** — `VaultState { next_id, members }` is compared directly against the expected output datum, so no single field can be tampered with.
- **Batch-efficient** — collecting N subscriptions costs one input, one output, and one script execution rather than N vault inputs plus withdraw-zero guarding.
- **Two interfaces** — a CIP-30 wallet web UI and a mnemonic-based Bun CLI, both backed by the same transaction builders.

## Pooled vs sharded design

| Aspect | Sharded per-vault | **Pooled (this repo)** |
| --- | --- | --- |
| **State** | One vault UTxO per member | One pool UTxO holding all members in datum |
| **Charging N members** | N vault inputs + withdraw-zero anti-double-satisfaction | 1 input + 1 output + **1 script run** |
| **Scripts** | Multiple validators per entrypoint | **1 script** for spend, pool NFT, and CIP-68 pair |
| **Parallelism** | High (parallel per vault) | Low (serialized through one UTxO) |
| **Batch cost** | Grows with N inputs | Grows with datum size, **not** with N inputs |

## Feature overview

| Area | Capabilities |
| --- | --- |
| **Subscribe** | Register a member, deposit ADA as initial balance, mint CIP-68 `#100`/`#222` pair (`Member #<id>`), deliver `#222` to owner, charge the first period to the provider. |
| **Charge / Batch collect** | Charge N due members in one script execution; strict `next_id` increment; exact total fee enforced; provider signature required; validity window ≤ 2 minutes. |
| **TopUp** | Deposit ADA into the pool; the increase in ADA equals the balance increase for the member. |
| **Cancel** | Owner signs with user token `#222`; member removed, remaining balance refunded, CIP-68 pair burned. |
| **Fee tiers** | Cycle 1–2: base fee (10 ADA default); cycle 3–5: −10%; cycle 6+: −20%. |
| **Web UI** | Connect CIP-30 wallet, inspect pool and members, subscribe/top-up/charge batch/cancel, initialize pool and deploy CIP-33 reference script. |
| **CLI** | `status`, `deploy-ref`, `init`, `subscribe`, `charge`, `topup`, `cancel` on Preprod using a testnet mnemonic. |
| **Verification** | On-chain transaction results and API-side transaction verification against Demeter/Blockfrost. |

## Architecture

```text
Aiken validator (validator/validators/vault_validator.ak)
  ├─ Spend: Subscribe | Charge | TopUp | Cancel
  ├─ Mint : Pool NFT (one-shot seed) + CIP-68 #100 / #222
  └─ Datum: VaultState { next_id, members: List<Member> }

Off-chain (src/lib/validator/)
  ├─ config.ts        Deployment parameters & CIP-33 reference UTxO
  ├─ state.ts         Datum encode/decode, fee & cycle rules
  └─ transactions.ts  MeshJS transaction builders (web + CLI)

Interfaces
  ├─ Next.js App Router (src/app/) + validator-app.tsx (CIP-30 wallet)
  ├─ Transaction verification API (src/app/)
  └─ Bun CLI (validator/cli.ts) → same transaction builders
```

The compiled blueprint (`validator/plutus.json`) is synced to `public/contracts/plutus.json` with `bun run contracts:build`.

## On-chain design

Full implementation and comments live in [`validator/validators/vault_validator.ak`](validator/validators/vault_validator.ak) and [`validator/lib/common/rules.ak`](validator/lib/common/rules.ak). Summary:

- **Pool NFT + seed one-shot**: the pool UTxO carries a unique NFT minted from a pure-ADA seed UTxO; a junk UTxO is locked at an unspendable address, and initialization requires consuming the seed.
- **Datum**: `VaultState { next_id, members: List<Member> }`, `Member { id, owner, balance, paid_cycles, next_charge_at }`, sorted strictly by `id`.
- **Subscribe**: adds a member, deposits ADA as initial balance, mints the CIP-68 `#100`/`#222` pair, sends `#222` to the owner, requires the owner signature, and pays the provider at least the base fee.
- **Charge**: one script execution for N members; IDs strictly increasing; every charged member must be due; pool decreases by exactly the total fee computed from all charged members; provider signs and receives the full amount.
- **TopUp**: ADA added to the pool equals the balance increase.
- **Cancel**: owner of user token `#222` signs, member is removed, balance is refunded, and the exact CIP-68 pair is burned.
- **Validity window**: lower inclusive, upper exclusive, positive width, at most 120,000 ms (2 minutes).

## Tech stack

| Layer | Technology |
| --- | --- |
| **Smart contracts** | Aiken 1.1.24, Plutus V3, CIP-68 membership tokens, CIP-33 reference scripts, CIP-30 wallets |
| **Off-chain** | MeshJS 2.0.1 (`@meshsdk/core`, `@meshsdk/transaction`), Bun 1.4.5, TypeScript |
| **Frontend** | Next.js 16.5.1 (App Router), React 19.3.1, Tailwind CSS 4.3.3 |
| **Provider API** | Demeter Blockfrost port (or Blockfrost.io Preprod project ID) |
| **Tooling** | Aikup 0.0.11, Jest 30.5.2, ESLint 10, Vercel |
| **CLI** | Bun (`validator/cli.ts`) with testnet mnemonic |

## Requirements

| Tool | Needed for | Notes |
| --- | --- | --- |
| **Bun** 1.4+ | install, dev server, tests, CLI | `bun install`, `bun run dev`, `bun run cli ...` |
| **Aiken** 1.1.24 | contract check & build | v1.1.22 also passes all checks |
| **CIP-30 wallet** | web UI | configure the wallet for Cardano Preprod |
| **Demeter / Blockfrost key** | chain queries & tx submission | see `.env.example` |
| **Pure-ADA seed UTxO** | pool initialization | `<64-hex-tx-hash>#<output-index>` controlled by the provider wallet |

## Getting started

```bash
bun install
cp .env.example .env.local    # fill in provider address, API key, seed UTxO
bun run contracts:build       # aiken build in validator/ + sync blueprint
bun run dev                   # http://localhost:3000
```

### Environment variables

See [`.env.example`](.env.example) for the full list.

| Variable | Purpose |
| --- | --- |
| `APP_WALLET_ADDRESS` / `NEXT_PUBLIC_APP_WALLET_ADDRESS` | Provider address (receives fees, signs charges) |
| `VALIDATOR_SEED_UTXO` / `NEXT_PUBLIC_VALIDATOR_SEED_UTXO` | Pure-ADA one-shot UTxO that parameterizes the script |
| `VALIDATOR_REFERENCE_UTXO` / `NEXT_PUBLIC_VALIDATOR_REFERENCE_UTXO` | CIP-33 reference script created by `deploy-ref` |
| `DEMETER_API_KEY` / `NEXT_PUBLIC_DEMETER_API_KEY` | Demeter Blockfrost port key (or `*_BLOCKFROST_*`) |
| `VALIDATOR_BASE_FEE`, `VALIDATOR_CYCLE_MS`, `VALIDATOR_RESERVE` | Contract parameters (defaults match `rules.ak`) |
| `APP_MNEMONIC` | CLI/test only — never commit a real mnemonic |

## Available scripts

| Script | What it does |
| --- | --- |
| `bun run dev` | Next.js development server |
| `bun run build` | Production Next.js build |
| `bun run start` | Runs the production server |
| `bun run lint` | ESLint over `src`, `scripts`, `validator/cli.ts` |
| `bun run test` | Jest suite (datum encode/decode, tiered fees) |
| `bun run contracts:check` | `aiken check` — 32/32 tests (29 unit + 3 property) |
| `bun run contracts:build` | `aiken build` + sync `plutus.json` to `public/contracts/` |
| `bun run cli <command>` | Run the Preprod CLI (`status`, `deploy-ref`, `init`, `subscribe`, `charge`, `topup`, `cancel`) |

```bash
bun run cli status
bun run cli deploy-ref
bun run cli init
bun run cli subscribe 12
bun run cli charge 1 2 3
bun run cli topup 1 5
bun run cli cancel 1
```

## Project structure

```text
validator/                    Aiken smart contract project
  lib/common/types.ak         Member, VaultState, redeemer types
  lib/common/rules.ak         Fees, CIP-68 names, validity window
  validators/vault_validator.ak  Spend + mint validator
  validators/tests/           29 unit + 3 property tests (attack cases)
  cli.ts                      Preprod CLI
  plutus.json                 Compiled Aiken blueprint
  evidence-output.json        Recorded transaction evidence
public/contracts/plutus.json  Synced blueprint for the web app
src/
  app/                        Next.js App Router + tx verification API
  components/validator-app.tsx  Web UI
  lib/validator/              config.ts, state.ts, transactions.ts
  tests/validator-state.test.ts
scripts/sync-blueprint.ts     Blueprint sync script
```

## Preprod results

All transactions below were confirmed on Cardano Preprod (`https://preprod.cexplorer.io/tx/<TxHash>`).

| Transaction | TxHash | Fee (lovelace) | ExUnits (mem/cpu) | Size |
| --- | --- | ---: | ---: | ---: |
| Subscribe | `d88d1d19e78b9591290501e7b8ee68378ef73eaa1d21818e8e060b359e9d667c` | 336,443 | 600,464/196,900,269 | 966B |
| TopUp | `892cb08fa14bd8452c9237048a9519294ed3ce18bad9d1bb9d00b7563ec60c2b` | 322,979 | 473,142/155,987,715 | 891B |
| Charge (on time) | `1eea7f8f5eeb74a1d44e19644433fb61d9ccb68e9199c3ea348d40440fa6837b` | 334,277 | 579,539/198,251,486 | 942B |
| Charge (tier upgrade) | `0070a6bccc7013a3b31cb430b51cd490f06368780fe3cec7c314723fe2d646c2` | 334,433 | 581,444/198,898,666 | 942B |
| Charge (delayed) | `4cb15abdd058fdf6200b3877d86da52a3cf4975a3e9d68e2988b3b9696447f57` | 341,306 | 629,377/215,579,159 | 1008B |
| Batch Collect (3) | `14b5b4b0646de22094eea44bbabae5237cd0d782fdb120cebde71813a3893183` | 332,209 | 588,373/200,947,627 | 879B |
| Cancel | `e5b0b9acc7a7c733061e70edeb79fc4f387dcf048c573bef3a58d251395a1deb` | 354,427 | 785,204/251,502,002 | 1043B |

**Batch highlight:** collecting 3 subscriptions in one transaction cost **332,209 lovelace** (≈ 0.111 ADA per package) with a single redeemer.

## Security and privacy

- **Charge accountability**: a charge is valid only when the provider signs and receives the exact total fee computed from every member charged in that script run.
- **Datum integrity**: the output datum is compared directly against the expected `VaultState`; no individual field can be modified and still validate.
- **Anti-forgery**: the single validator NFT plus the one-shot seed prevent counterfeit pool UTxOs and re-initialization.
- **Cancel authorization**: cancellation is bound to the wallet holding user token `#222`; only its owner signs and receives the refund.
- **CIP-68 consistency**: reference and user token names are derived from `rules.ak` and checked on-chain.
- **Secrets**: `APP_MNEMONIC` is CLI/test only; keep provider API keys and mnemonics in `.env.local` and out of version control.

## Testing and quality

```bash
bun run contracts:check    # aiken check: 32/32 tests (29 unit + 3 property)
bun run test               # jest: 8/8 tests (datum encode/decode, tiered fees)
bun run lint
bun run build
```

The Aiken suite covers attack scenarios including early charge, underpayment (including Silver tier), altered output datum, duplicate IDs, missing provider signature, minting during batch, top-up without ADA increase, cancel without owner signature, missing burn, incomplete refund, **cancel with another member's forged `#222` token**, mismatched CIP-68 names, and initialization without consuming the seed. Three property-based fuzz tests verify fee bounds `[80%, 100%]` and non-increasing fees on tier upgrades, `valid_window` bounds, and CIP-68 naming consistency.

## Known limitations

- All operations serialize through a single pool UTxO, limiting parallelism.
- The datum grows with member count; transaction size caps the pool at a few hundred members.
- **Preprod only**; no backend database or mainnet deployment.
- The provider must keep the seed UTxO unspent until pool initialization and must sign/ fund charge transactions.

## License

Private project (`"private": true`). No license has been declared yet — add one before distributing or publishing.
