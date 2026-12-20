# Web3 Subscription Vault

Ứng dụng quản lý đăng ký (subscription) theo chu kỳ trên **Cardano Preprod**: smart contract **Aiken (Plutus V3)**, off-chain **MeshJS**, giao diện **Next.js**. Thiết kế on-chain là **pooled state machine**: toàn bộ thành viên nằm trong **một UTxO trạng thái duy nhất**, khác với mô hình mỗi thành viên một vault UTxO.

---

## 1. Điểm khác biệt cốt lõi

| | Sharded per-vault | **Pooled (repo này)** |
| --- | --- | --- |
| Trạng thái | Mỗi thành viên một vault UTxO | Một UTxO pool chứa danh sách thành viên trong datum |
| Thu N gói cùng lúc | N vault input + withdraw-zero để chống double satisfaction | 1 input + 1 output + **1 lần chạy script** |
| Script | Nhiều validator theo entrypoint | **1 script** vừa là địa chỉ spend, mint policy pool NFT và cặp CIP-68 |
| Parallelism | Cao (song song theo vault) | Thấp (serialize qua một UTxO) |
| Chi phí batch | Tăng theo N input | Tăng theo kích thước datum, không theo N input |

## 2. Thành phần

```text
.
├ pool/                 # dự án Aiken
│   ├ lib/common/       # types.ak (Member/PoolState/redeemer), rules.ak
│   ├ validators/
│   │   ├ pool.ak       # spend + mint
│   │   └ tests/pool.ak # 26 unit test, gồm các case tấn công
│   ├ cli.ts            # CLI thao tác thật trên Preprod
│   └ plutus.json
├ public/contracts/plutus.json
├ src/
│   ├ app/              # Next.js App Router + API xác minh giao dịch
│   ├ components/pool-app.tsx  # giao diện web
│   └ lib/pool/         # config (deployment), state (datum), transactions
└ scripts/sync-blueprint.ts
```

## 3. Thiết kế on-chain

Xem chi tiết trong code `pool/validators/pool.ak` (comment đầy đủ). Tóm tắt:

- **Pool NFT + seed one-shot**: pool UTxO được nhận diện bằng NFT duy nhất mint từ seed UTxO tham số; UTxO rác gửi tới địa chỉ không thể làm hỏng thao tác.
- **Datum**: `PoolState { next_id, members: List<Member> }`, `Member { id, owner, balance, paid_cycles, next_charge_at }` sắp xếp theo id.
- **Subscribe**: thêm member, nạp ADA chính là số dư ban đầu, mint cặp CIP-68 `#100`/`#222` (`Member #<id>`), gửi thẻ `#222` cho owner, owner ký, provider nhận ≥ phí gốc.
- **Charge**: một lần chạy script thu N thành viên; id tăng nghiêm ngặt; mỗi thành viên phải đến hạn; pool giảm đúng tổng phí; provider ký và nhận đủ.
- **TopUp**: ADA vào pool chính là phần tăng số dư.
- **Cancel**: owner ký, xoá member, hoàn tiền, burn đúng cặp token.
- Validity window tối đa 2 phút (lower inclusive, upper exclusive); phí theo hạng: kỳ 1–2 gốc, kỳ 3–5 −10%, từ kỳ 6 −20%.

## 4. Kết quả đo trên Preprod

Script hash `d96d12d9b7a7520b2e6715df3a52939c844f464166884344673577c1`, pool address `addr_test1wrvk6ykek7n4yzewvu2a7wjjjwwggn6xg9ngss6yvu6h0sgkpj747`.

| Giao dịch | TxHash | Kết quả |
| --- | --- | --- |
| Khởi tạo pool | `bf6a4ac893ae81d29ed62862454b0ce3839b3a3927fc24d43574cf8ed85d41dc` | ✓ |
| Subscribe | `d8a350a613bac48e665eb9bc6b25ac6ccfe6ea0fa33c3818466563e311440af6` | ✓ |
| **Batch charge 15 thành viên** | `661f586754c6293d751787c6e790da890b66f5ce4fffa2be29a0a3e21819a75e` | **440.834 lovelace**, 1 redeemer, ExUnits 1.535.192/509.373.940, size 1.673B |
| Cancel | `e809de045ff70be8cce6364e41602b1042b0b353d3c89a7795341795bcf8a66b` | ✓ |

**So sánh chi phí batch 15 gói:**

| Thiết kế | Fee batch 15 | ADA/gói |
| --- | ---: | ---: |
| **Pooled (repo này)** | **0,441 ADA** | **0,029** |
| Sharded per-vault (cùng tác giả) | 0,677 ADA | 0,045 |
| Đội dẫn đầu trong cuộc thi (công bố) | 0,78 ADA | 0,052 |

Trade-off quan sát được: phí subscribe tăng theo tổng số thành viên (≈340k ở 2 → ≈396k ở 9 thành viên) vì datum phình ra; batch charge N thành viên tăng rất chậm theo N.

## 5. Cài đặt và chạy

Yêu cầu: Bun, Aiken `v1.1.24` (máy test dùng v1.1.22 vẫn pass), ví CIP-30 trên Preprod.

```bash
bun install
cp .env.example .env.local   # điền biến (xem bảng dưới)
bun run contracts:build     # aiken build trong pool/ + sync blueprint
bun run dev                 # http://localhost:3000
```

Biến môi trường chính (`.env.example` liệt kê đủ):

| Biến | Mô tả |
| --- | --- |
| `APP_WALLET_ADDRESS` / `NEXT_PUBLIC_APP_WALLET_ADDRESS` | Địa chỉ provider (ví nhận phí, ký charge). |
| `POOL_SEED_UTXO` / `NEXT_PUBLIC_POOL_SEED_UTXO` | UTxO pure-ADA one-shot tham số hóa script. |
| `POOL_REFERENCE_UTXO` / `NEXT_PUBLIC_POOL_REFERENCE_UTXO` | CIP-33 reference script (tạo bằng `deploy-ref`). |
| `DEMETER_API_KEY` / `NEXT_PUBLIC_DEMETER_API_KEY` | Blockfrost port trên Demeter (hoặc `*_BLOCKFROST_*`). |
| `APP_MNEMONIC` | Chỉ cho CLI/test trên testnet. |

Giao diện web: kết nối ví CIP-30 → xem pool và thành viên → subscribe/top-up/charge nhiều thành viên một lô/cancel → khởi tạo pool và deploy reference script ở mục vận hành.

CLI (cùng các thao tác, dùng mnemonic):

```bash
bun run cli status
bun run cli deploy-ref
bun run cli init
bun run cli subscribe 12
bun run cli charge 1 2 3
bun run cli topup 1 5
bun run cli cancel 1
```

## 6. Kiểm thử

```bash
bun run contracts:check   # aiken check: 26/26 test
bun run test              # jest: 8/8 test (datum encode/decode, phí theo hạng)
bun run lint
bun run build
```

Các case tấn công trong contract test: charge sớm, trả thiếu, datum output bị sửa, id trùng, thiếu chữ ký provider, mint trong lúc batch, top-up không tăng ADA nhưng tăng số dư, cancel thiếu chữ ký owner, thiếu burn, hoàn tiền thiếu, cặp CIP-68 lệch tên, khởi tạo chưa tiêu seed.

## 7. Bảo mật và giới hạn

- Charge chỉ hợp lệ khi provider ký và nhận đủ tổng phí tính từ toàn bộ thành viên bị thu trong cùng lần chạy script.
- Datum output được so sánh trực tiếp với `PoolState` kỳ vọng, không thể sửa một trường mà vẫn qua.
- Pool NFT duy nhất + seed one-shot chặn UTxO giả và khởi tạo lại.
- Giới hạn: mọi thao tác serialize qua một UTxO; datum lớn dần theo số thành viên (tx size chặn vài trăm thành viên). Chỉ hỗ trợ Preprod; không có backend database.
