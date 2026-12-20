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
| Subscribe | `d88d1d19e78b9591290501e7b8ee68378ef73eaa1d21818e8e060b359e9d667c` | 336,443 | 600,464/196,900,269 | 966B | Đăng ký mới, nạp 12 ADA, phí kỳ 1 trả provider |
| TopUp | `892cb08fa14bd8452c9237048a9519294ed3ce18bad9d1bb9d00b7563ec60c2b` | 322,979 | 473,142/155,987,715 | 891B | Nạp thêm 5 ADA, giữ nguyên thẻ 100 + trạng thái |
| Charge đúng hạn | `1eea7f8f5eeb74a1d44e19644433fb61d9ccb68e9199c3ea348d40440fa6837b` | 334,277 | 579,539/198,251,486 | 942B | Thu đúng hạn, kỳ 1 → 2 |
| Charge chạm mốc thăng hạng | `0070a6bccc7013a3b31cb430b51cd490f06368780fe3cec7c314723fe2d646c2` | 334,433 | 581,444/198,898,666 | 942B | Kỳ 2 → 3, chuyển Silver, phí 9 ADA |
| Charge trễ | `4cb15abdd058fdf6200b3877d86da52a3cf4975a3e9d68e2988b3b9696447f57` | 341,306 | 629,377/215,579,159 | 1008B | Quá hạn 11 phút, chỉ thu đúng 1 kỳ |
| Batch Collect | `14b5b4b0646de22094eea44bbabae5237cd0d782fdb120cebde71813a3893183` | 332,209 | 588,373/200,947,627 | 879B | Thu gộp chính xác 3 gói trong 1 giao dịch |
| Cancel | `e5b0b9acc7a7c733061e70edeb79fc4f387dcf048c573bef3a58d251395a1deb` | 354,427 | 785,204/251,502,002 | 1043B | Hủy bằng thẻ 222, burn cặp, hoàn số dư |

Batch 3 gói: **332.209 lovelace** (≈ 0,111 ADA/gói) chỉ với một redeemer duy nhất xử lý cả 3 vault. Mọi giao dịch đều đã xác nhận trên Preprod, kiểm tra tại `https://preprod.cexplorer.io/tx/<TxHash>`.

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
