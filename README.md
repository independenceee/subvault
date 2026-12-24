# Web3 Subscription Vault

<div align="center">
<img src="public/logo.svg" alt="Web3 Subscription Vault Logo" width="120" style="max-height: 120px; filter: drop-shadow(0 4px 6px rgba(0,0,0,0.1));"/>
</div>

A decentralized subscription management application on **Cardano Preprod** using Aiken smart contracts (Plutus V3), MeshJS off-chain, and a Next.js frontend. Featuring a **pooled state machine** design where all members share a single UTxO state, different from the per-vault model.

---

## 🛠️ Technologies

| Category | Technology | Purpose |
| --- | --- | --- |
| **Smart Contract** | **Aiken** (v1.1.24) | Plutus V3 compiler, writes validator scripts in Haskell-like syntax |
| | **Plutus** (v3) | Cardano's smart contract platform, on-chain logic |
| | **CIP-68** | NFT policy for pool membership tokens |
| | **CIP-30** | Wallet connection standard for Cardano |
| | **CIP-33** | Reference script standard |
| **Off-Chain** | **MeshJS** (v2.0.1) | Cardano SDK for transaction building and signing |
| | **Bun** (v1.4.5) | JavaScript runtime, used for dev server and CLI |
| | **TypeScript** | Type-safe codebase |
| **Frontend** | **Next.js** (v16.5.1) | React framework with App Router |
| | **React** (v19.3.1) | UI library |
| | **Tailwind CSS** (v4.3.3) | Utility-first styling |
| | **shadcn/ui** components | Modern UI components |
| **DevOps** | **Jest** (v30.5.2) | Unit & property-based testing |
| | **ESLint** (v10) | Code linting |
| | **Vercel** | Deployment platform |
| **CLI** | **Aikup** (v0.0.11) | Aiken contract deployment tool |
| | **Bun CLI** | Custom CLI operations (init, subscribe, charge, etc.) |

---

## 🌟 Core Differentiators

## 🌟 Core Differentiators

| | Sharded per-vault | **Pooled (this repo)** |
| --- | --- | --- |
| **State** | Each member has their own vault UTxO | One pool UTxO containing all members in datum |
| **Concurrent Processing** | N vault inputs + withdraw-zero to prevent double satisfaction | 1 input + 1 output + **1 script execution** |
| **Smart Contract** | Multiple validators per entrypoint | **1 script** that is both spend address, mint policy pool NFT, and CIP-68 pair |
| **Parallelism** | High (parallel per vault) | Low (serialize through single UTxO) |
| **Batch Costs** | Increases with N inputs | Increases with datum size, **not** with N input |

## 🏗️ Architecture

```text
.
├ pool/                    # Aiken project
│   ├ lib/common/          # types.ak (Member/VaultState/redeemer), rules.ak
│   ├ validators/
│   │   ├ pool.ak          # spend + mint validator
│   │   └ tests/           # 29 unit + 3 property tests, including attack cases
│   ├ cli.ts               # CLI operations on Preprod
│   └ plutus.json
├ public/contracts/plutus.json
├ src/
│   ├ app/                 # Next.js App Router + API transaction verification
│   ├ components/pool-app.tsx  # Web UI
│   └ lib/pool/            # config (deployment), state (datum), transactions
└ scripts/sync-blueprint.ts
```

## 📜 On-Chain Design

Details in `pool/validators/pool.ak` (fully commented). Summary:

- **Pool NFT + one-shot seed**: Pool UTxO identified by a unique NFT minted from seed UTxO parameters; junk UTxO sent to unspendable address to prevent operation corruption.
- **Datum**: `VaultState { next_id, members: List<Member> }`, `Member { id, owner, balance, paid_cycles, next_charge_at }` sorted by id.
- **Subscribe**: Add member, deposit ADA as initial balance, mint CIP-68 pair `#100`/`#222` (`Member #<id>`), send token `#222` to owner, owner signs, provider receives ≥ original fee.
- **Charge**: Run script once for N members; strict id increment; each member must be at their due date; pool deducts exact total fee; provider signs and receives full fee.
- **TopUp**: Depositing ADA into pool increases total balance.
- **Cancel**: Owner signs, removes member, refunds, burns correct pair.
- **Maximum validity window**: 2 minutes (lower inclusive, upper exclusive); fees by tier: tiers 1-2 original, tiers 3-5 -10%, from tier 6 -20%.

## 📊 Preprod Results

| Transaction | TxHash | Fee (lovelace) | ExUnits (mem/cpu) | Size | Notes |
| --- | --- | --- | --- | --- | --- |
| Subscribe | `d88d1d19e78b9591290501e7b8ee68378ef73eaa1d21818e8e060b359e9d667c` | 336,443 | 600,464/196,900,269 | 966B | New registration, deposit 12 ADA, tier 1 fee to provider |
| TopUp | `892cb08fa14bd8452c9237048a9519294ed3ce18bad9d1bb9d00b7563ec60c2b` | 322,979 | 473,142/155,987,715 | 891B | Deposit additional 5 ADA, keep card 100 + state |
| Charge on time | `1eea7f8f5eeb74a1d44e19644433fb61d9ccb68e9199c3ea348d40440fa6837b` | 334,277 | 579,539/198,251,486 | 942B | Charge on time, tier 1 → 2 |
| Charge at rank increase | `0070a6bccc7013a3b31cb430b51cd490f06368780fe3cec7c314723fe2d646c2` | 334,433 | 581,444/198,898,666 | 942B | Tier 2 → 3, switch to Silver, 9 ADA fee |
| Charge delayed | `4cb15abdd058fdf6200b3877d86da52a3cf4975a3e9d68e2988b3b9696447f57` | 341,306 | 629,377/215,579,159 | 1008B | Delayed by 11 minutes, only charge correct tier |
| Batch Collect | `14b5b4b0646de22094eea44bbabae5237cd0d782fdb120cebde71813a3893183` | 332,209 | 588,373/200,947,627 | 879B | Collect exactly 3 batches in 1 transaction |
| Cancel | `e5b0b9acc7a7c733061e70edeb79fc4f387dcf048c573bef3a58d251395a1deb` | 354,427 | 785,204/251,502,002 | 1043B | Cancel with token #222, burn pair, refund balance |

**Batch 3 packages: 332,209 lovelace** (≈ 0.111 ADA/package) with a single redeemer processing all 3 vaults. All transactions confirmed on Preprod, view at `https://preprod.cexplorer.io/tx/<TxHash>`.

## 🛠️ Installation & Running

**Requirements**: Bun, Aiken `v1.1.24` (test machine uses v1.1.22 still passes), CIP-30 wallet on Preprod.

```bash
bun install
cp .env.example .env.local     # fill in variables (see table below)
bun run contracts:build        # aiken build in pool/ + sync blueprint
bun run dev                    # http://localhost:3000
```

### Environment Variables (`.env.example` lists all):

| Variable | Description |
| --- | --- |
| `APP_WALLET_ADDRESS` / `NEXT_PUBLIC_APP_WALLET_ADDRESS` | Provider address (fee-receiving wallet, signs charge) |
| `VALIDATOR_SEED_UTXO` / `NEXT_PUBLIC_VALIDATOR_SEED_UTXO` | Pure-ADA one-shot parameterized script UTxO |
| `VALIDATOR_REFERENCE_UTXO` / `NEXT_PUBLIC_VALIDATOR_REFERENCE_UTXO` | CIP-33 reference script (create with `deploy-ref`) |
| `DEMETER_API_KEY` / `NEXT_PUBLIC_DEMETER_API_KEY` | Blockfrost port on Demeter (or `*_BLOCKFROST_*`) |
| `APP_MNEMONIC` | For CLI/test on testnet |

**Web UI**: Connect CIP-30 wallet → view pool and members → subscribe/top-up/charge multiple members in batch → initialize pool and deploy reference script in Operations section.

**CLI** (same operations, uses mnemonic):

```bash
bun run cli status
bun run cli deploy-ref
bun run cli init
bun run cli subscribe 12
bun run cli charge 1 2 3
bun run cli topup 1 5
bun run cli cancel 1
```

## 🧪 Testing

```bash
bun run contracts:check    # aiken check: 32/32 tests (29 unit + 3 property)
bun run test               # jest: 8/8 tests (datum encode/decode, tiered fees)
bun run lint
bun run build
```

### Attack Test Cases in Contract:

- Charge too early, underpaid (even Silver tier)
- Datum output modified but still passes
- Duplicate IDs
- Missing provider signature
- Mint during batch
- Top-up without ADA increase but balance increase
- Cancel missing card owner signature
- Missing burn
- Incomplete refund
- **Cancel with another member's fake token #222**
- Mismatched CIP-68 pair names
- Initialization without consuming seed
- **Plus 3 property-based fuzz tests**: fees always in [80%, 100%] of original and don't increase on tier upgrade; `valid_window` matches defined bounds; CIP-68 names share suffix but differ by id

## 🔒 Security & Limitations

- Charge only valid when provider signs and receives total fee from all members charged in the same script run
- Datum output compared directly expected `VaultState`, no field can be modified and still pass
- Single validator NFT + one-shot seed prevents fake UTxO and re-initialization
- Cancel enforced to card owner holding token #222: only owner signs and receives refund
- Member dynamic state resides in validator datum (pooled model); Reference NFT token #100 held in validator UTxO with full quorum; CIP-68 metadata derived from this datum

### Limitations:

- All operations serialize through a single UTxO
- Datum grows with number of members (tx size capped at a few hundred members)
- Only supports Preprod; no backend database

---

Made with ❤️ for the Cardano ecosystem.