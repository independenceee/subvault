# Web3 Subscription Vault

A decentralized subscription management platform on **Cardano Preprod**, implemented with Aiken smart contracts (Plutus V3), MeshJS off-chain logic, and a Next.js frontend. The project features a novel **pooled state machine** architecture where all members share a single UTxO state, diverging from the conventional per-vault model.

<div align="center">
  <img src="public/logo.svg" alt="Web3 Subscription Vault" width="130" style="filter: drop-shadow(0 0 20px rgba(99, 102, 241, 0.4)); border-radius: 12px; margin: 2rem 0; background: rgba(255,255,255,0.02); padding: 8px;"/>
</div>

*Pooled state machine • Aiken v1.1.24 • MeshJS v2.0.1 • Next.js v16.5.1 • Cardano Preprod*

---

## 📦 Technologies

| Category | Technology | Version | Purpose |
|----------|-----------|---------|---------|
| **Smart Contract** | Aiken | 1.1.24 | Plutus V3 compiler with Haskell-like syntax |
| | Plutus | 3 | Cardano's smart contract platform |
| | CIP-68 | — | NFT policy for pool membership tokens |
| | CIP-30 | — | Cardano wallet connection standard |
| | CIP-33 | — | Reference script standard |
| **Off-Chain** | MeshJS | 2.0.1 | Cardano SDK for transaction building and signing |
| | Bun | 1.4.5 | JavaScript runtime and CLI |
| | TypeScript | — | Type-safe codebase |
| **Frontend** | Next.js | 16.5.1 | React application framework with App Router |
| | React | 19.3.1 | UI library |
| | Tailwind CSS | 4.3.3 | Utility-first styling system |
| | shadcn/ui | — | Modern UI components |
| **DevOps** | Jest | 30.5.2 | Unit and property-based testing |
| | ESLint | 10 | Code linting and formatting |
| | Vercel | — | Deployment and hosting platform |
| **CLI** | Aikup | 0.0.11 | Aiken contract deployment tool |
| | Bun CLI | — | Custom operations (init, subscribe, charge, etc.) |

---

## 🔍 Core Differentiators

| Aspect | Sharded per-vault | **Pooled (this repo)** |
|--------|-------------------|------------------------|
| **State Model** | Each member holds an individual vault UTxO | All members reside in a single pool UTxO datum |
| **Concurrency** | N vault inputs + withdraw-zero to prevent double spending | 1 input + 1 output + **1 script execution** |
| **Smart Contract** | Multiple validators per entrypoint | **1 script** serving as spend address, mint policy, and CIP-68 pair |
| **Parallelism** | High (parallel processing per vault) | Low (serialized through single UTxO) |
| **Batch Costs** | Increases linearly with N inputs | Increases with datum size, **not** with N input |

---

## 🏗️ Architecture

```text
.
├ pool/                    # Aiken smart contract project
│   ├ lib/common/          # types.ak (Member/VaultState/redeemer), rules.ak
│   ├ validators/
│   │   ├ pool.ak          # spend + mint validator
│   │   └ tests/           # 29 unit + 3 property tests, including attack scenarios
│   ├ cli.ts               # CLI operations on Preprod
│   └ plutus.json
├ public/contracts/plutus.json
├ src/
│   ├ app/                 # Next.js App Router + API transaction verification
│   ├ components/pool-app.tsx  # Web user interface
│   └ lib/pool/            # Deployment config, datum state, transaction helpers
└ scripts/sync-blueprint.ts
```

---

## 📜 On-Chain Design

The on-chain logic is defined in `pool/validators/pool.ka` (fully commented). Key design elements:

- **Pool NFT + one-shot seed**: The pool UTxO is identified by a unique NFT minted from seed UTxO parameters. Junk UTxO is sent to an unspendable address to prevent operation corruption.
- **Datum structure**: `VaultState { next_id, members: List<Member> }`, where `Member { id, owner, balance, paid_cycles, next_charge_at }` is sorted by identifier.
- **Subscribe**: Adds a new member, deposits ADA as initial balance, mints CIP-68 pair `#100`/`#222` (`Member #<id>`), sends token `#222` to the owner, requires owner signature, and the provider receives the original fee.
- **Charge**: Executes the script once for N members; enforces strict ID increment; each member must be at their due date; the pool deducts the exact total fee; the provider signs and receives the full fee.
- **TopUp**: Depositing ADA into the pool increases the total balance.
- **Cancel**: Owner signs, removes the member, refunds funds, and burns the correct token pair.
- **Validity window**: Maximum 2 minutes (lower inclusive, upper exclusive). Fee structure by tier: tiers 1–2 at original rate, tiers 3–5 with -10% discount, from tier 6 with -20% discount.

---

## 📊 Preprod Results

The following transactions were executed on Cardano Preprod and confirmed on `https://preprod.cexplorer.io`:

| Transaction | TxHash | Fee (lovelace) | ExUnits (mem/cpu) | Size | Notes |
|-------------|--------|----------------|-------------------|------|-------|
| Subscribe | `d88d1d19e78b9591290501e7b8ee68378ef73eaa1d21818e8e060b359e9d667c` | 336,443 | 600,464/196,900,269 | 966B | New registration, deposit 12 ADA, tier 1 fee to provider |
| TopUp | `892cb08fa14bd8452c9237048a9519294ed3ce18bad9d1bb9d00b7563ec60c2b` | 322,979 | 473,142/155,987,715 | 891B | Deposit additional 5 ADA, maintain token 100 + state |
| Charge on time | `1eea7f8f5eeb74a1d44e19644433fb61d9ccb68e9199c3ea348d40440fa6837b` | 334,277 | 579,539/198,251,486 | 942B | Charge on time, tier 1 → 2 |
| Charge at rank increase | `0070a6bccc7013a3b31cb430b51cd490f06368780fe3cec7c314723fe2d646c2` | 334,433 | 581,444/198,898,666 | 942B | Tier 2 → 3, switch to Silver, 9 ADA fee |
| Charge delayed | `4cb15abdd058fdf6200b3877d86da52a3cf4975a3e9d68e2988b3b9696447f57` | 341,306 | 629,377/215,579,159 | 1008B | Delayed by 11 minutes, only correct tier charged |
| Batch Collect | `14b5b4b0646de22094eea44bbabae5237cd0d782fdb120cebde71813a3893183` | 332,209 | 588,373/200,947,627 | 879B | Collect exactly 3 batches in a single transaction |
| Cancel | `e5b0b9acc7a7c733061e70edeb79fc4f387dcf048c573bef3a58d251395a1deb` | 354,427 | 785,204/251,502,002 | 1043B | Cancel with token #222, burn pair, refund balance |

**Batch performance**: 3 packages at 332,209 lovelace (≈ 0.111 ADA/package) with a single redeemer processing all vaults. All transactions confirmed on Preprod.

---

## 🛠️ Installation & Running

**Requirements**: Bun, Aiken `v1.1.24` (test machine uses v1.1.22, still passes), CIP-30 wallet on Preprod.

```bash
bun install
cp .env.example .env.local     # Fill in variables (see table below)
bun run contracts:build        # Aiken build in pool/ + sync blueprint
bun run dev                    # http://localhost:3000
```

### Environment Variables (from `.env.example`)

| Variable | Description |
|----------|-------------|
| `APP_WALLET_ADDRESS` / `NEXT_PUBLIC_APP_WALLET_ADDRESS` | Provider address (fee-receiving wallet, signs charge) |
| `VALIDATOR_SEED_UTXO` / `NEXT_PUBLIC_VALIDATOR_SEED_UTXO` | Pure-ADA one-shot parameterized script UTxO |
| `VALIDATOR_REFERENCE_UTXO` / `NEXT_PUBLIC_VALIDATOR_REFERENCE_UTXO` | CIP-33 reference script (create with `deploy-ref`) |
| `DEMETER_API_KEY` / `NEXT_PUBLIC_DEMETER_API_KEY` | Blockfrost port on Demeter (or `*_BLOCKFROST_*`) |
| `APP_MNEMONIC` | For CLI/test on testnet |

**Web UI**: Connect a CIP-30 wallet → view pool and members → subscribe/top-up/charge multiple members in batch → initialize pool and deploy reference script in the Operations section.

**CLI** (operations via mnemonic):

```bash
bun run cli status
bun run cli deploy-ref
bun run cli init
bun run cli subscribe 12
bun run cli charge 1 2 3
bun run cli topup 1 5
bun run cli cancel 1
```

---

## 🧪 Testing

```bash
bun run contracts:check    # Aiken check: 32/32 tests (29 unit + 3 property)
bun run test               # Jest: 8/8 tests (datum encode/decode, tiered fees)
bun run lint
bun run build
```

### Attack Test Cases Verified in Contract:

- Charge too early, underpaid (even Silver tier)
- Datum output modified but still passes
- Duplicate IDs
- Missing provider signature
- Mint during batch execution
- Top-up without ADA increase but balance increase
- Cancel missing card owner signature
- Missing burn operation
- Incomplete refund
- **Cancel with another member's fake token #222**
- Mismatched CIP-68 pair names
- Initialization without consuming seed
- **Plus 3 property-based fuzz tests**: fees always in [80%, 100%] of original and don't increase on tier upgrade; `valid_window` matches defined bounds; CIP-68 names share suffix but differ by identifier

---

## 🔒 Security & Limitations

### Security Principles:

- **Charge validity**: Only valid when the provider signs and receives the total fee from all members charged in the same script run
- **Datum integrity**: Output compared directly expected `VaultState`; no field can be modified and still pass validation
- **UTxO protection**: Single validator NFT + one-shot seed prevents fake UTxO and re-initialization attacks
- **Cancel enforcement**: Only the card owner holding token #222 can sign and receive refund

### Technical Limitations:

- All operations serialize through a single UTxO, creating a bottleneck
- Datum grows with the number of members (transaction size capped at a few hundred members)
- **Only supports Cardano Preprod**; no backend database
- Performance degrades as member count increases due to datum size

---

Made with ❤️ for the Cardano ecosystem.

---

*Web3 Subscription Vault — Decentralized subscription management on Cardano Preprod*