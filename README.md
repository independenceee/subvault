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
│   ├ lib/common/       # types.ak (Member/VaultState/redeemer), rules.ak
│   ├ validators/
│   │   ├ pool.ak       # spend + mint
│   │   └ tests/        # 29 unit + 3 property test, gồm case tấn công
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
- **Datum**: `VaultState { next_id, members: List<Member> }`, `Member { id, owner, balance, paid_cycles, next_charge_at }` sắp xếp theo id.
- **Subscribe**: thêm member, nạp ADA chính là số dư ban đầu, mint cặp CIP-68 `#100`/`#222` (`Member #<id>`), gửi thẻ `#222` cho owner, owner ký, provider nhận ≥ phí gốc.
- **Charge**: một lần chạy script thu N thành viên; id tăng nghiêm ngặt; mỗi thành viên phải đến hạn; pool giảm đúng tổng phí; provider ký và nhận đủ.
- **TopUp**: ADA vào pool chính là phần tăng số dư.
- **Cancel**: owner ký, xoá member, hoàn tiền, burn đúng cặp token.
- Validity window tối đa 2 phút (lower inclusive, upper exclusive); phí theo hạng: kỳ 1–2 gốc, kỳ 3–5 −10%, từ kỳ 6 −20%.

## 4. Kết quả đo trên Preprod

| Giao dịch | TxHash | Fee (lovelace) | ExUnits (mem/cpu) | Size | Ghi chú |
| --- | --- | ---: | ---: | ---: | --- |
| Subscribe | `f57924d3df207182f6e4619749a68beb877fd899b0cc5bc281aca797ec7b8085` | 562,586 | 1,210,654/380,438,601 | 3051B | Đăng ký mới, nạp 24 ADA, phí kỳ 1 trả provider |
| TopUp | `4b4b537c4affcbb1d8969b7be9d0307cff5047af615712bb1ca5c74b81d77dd2` | 353,416 | 701,358/225,010,329 | 1216B | Nạp thêm 5 ADA, giữ nguyên thẻ 100 + trạng thái |
| Charge đúng hạn | `9208e3713b889dc3d069ade8578cba1aa6189af9cdacddd875e338a4c66297e5` | 372,214 | 866,952/283,634,332 | 1330B | Thu đúng hạn, kỳ 1 → 2 |
| Charge chạm mốc thăng hạng | `4d83cd0030c61c95b94e2bd5b04110235d9c618dcb6973eef331ac561a60240a` | 372,370 | 868,857/284,281,512 | 1330B | Kỳ 2 → 3, chuyển Silver, phí 9 ADA |
| Charge trễ | `55cba3a58afe7d5bf522217627a8c47b51f92eee5d41101c7b734f3ec4777fa6` | 373,298 | 880,328/287,962,287 | 1330B | Quá hạn 11 phút, chỉ thu đúng 1 kỳ |
| Batch Collect | `70743fe2e528b2526c9fa5464095c65306a9e85f278f0d65a0337c10fb084bfe` | 376,036 | 912,154/299,259,908 | 1332B | Thu gộp chính xác 3 gói trong 1 giao dịch |
| Cancel | `e64103f8509e19375ea106329bc1107daa026d9d38b216342096b678601f08c3` | 454,702 | 1,192,333/369,706,403 | 2637B | Hủy bằng thẻ 222, burn cặp, hoàn số dư |

Batch 3 gói: **376,036 lovelace** (≈ 0.125 ADA/gói) chỉ với một redeemer duy nhất xử lý cả 3 vault. Mọi giao dịch đều đã xác nhận trên Preprod, kiểm tra tại `https://preprod.cexplorer.io/tx/<TxHash>`.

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
| `VALIDATOR_SEED_UTXO` / `NEXT_PUBLIC_VALIDATOR_SEED_UTXO` | UTxO pure-ADA one-shot tham số hóa script. |
| `VALIDATOR_REFERENCE_UTXO` / `NEXT_PUBLIC_VALIDATOR_REFERENCE_UTXO` | CIP-33 reference script (tạo bằng `deploy-ref`). |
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
bun run contracts:check   # aiken check: 32/32 test (29 unit + 3 property)
bun run test              # jest: 8/8 test (datum encode/decode, phí theo hạng)
bun run lint
bun run build
```

Các case tấn công trong contract test: charge sớm, trả thiếu (cả mức Silver), datum output bị sửa, id trùng, thiếu chữ ký provider, mint trong lúc batch, top-up không tăng ADA nhưng tăng số dư, cancel thiếu chữ ký chủ thẻ, thiếu burn, hoàn tiền thiếu, **cancel bằng thẻ 222 giả của thành viên khác**, cặp CIP-68 lệch tên, khởi tạo chưa tiêu seed. Ngoài ra có 3 property test (fuzz): phí luôn trong [80%, 100%] phí gốc và không tăng khi lên hạng; `valid_window` khớp định nghĩa biên; tên CIP-68 cùng hậu tố và khác id thì khác tên.

## 7. Bảo mật và giới hạn

- Charge chỉ hợp lệ khi provider ký và nhận đủ tổng phí tính từ toàn bộ thành viên bị thu trong cùng lần chạy script.
- Datum output được so sánh trực tiếp với `VaultState` kỳ vọng, không thể sửa một trường mà vẫn qua.
- Validator NFT duy nhất + seed one-shot chặn UTxO giả và khởi tạo lại.
- Cancel ràng buộc ví đang giữ thẻ User NFT (222): chính chủ thẻ ký và nhận hoàn tiền.
- Trạng thái động của thành viên nằm trong datum của validator (mô hình pooled), còn thẻ Reference NFT (100) được giữ trong validator UTxO cùng toàn bộ quỹ; metadata CIP-68 được suy ra từ datum này.
- Giới hạn: mọi thao tác serialize qua một UTxO; datum lớn dần theo số thành viên (tx size chặn vài trăm thành viên). Chỉ hỗ trợ Preprod; không có backend database.
