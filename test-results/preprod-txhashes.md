# Preprod transaction evidence

Tệp này được tạo tự động bởi integration test. Không điền hash giả hoặc hash
từ giao dịch không thuộc dự án.

| Giao dịch | TxHash | Fee (lovelace) | ExUnits (mem/cpu) | Ghi chú |
| --- | --- | ---: | ---: | --- |
| initializeRegistry | _chờ xác nhận_ | _chờ xác nhận_ | _chờ xác nhận_ | Seed one-shot |
| subscribe | 6e1726f7051fc47672eab5f1d8ed13ad4fd9b85930cb09515caa4e8b7e45a8ed | 660816 | 1770226/644886851 | Đúng 10 ADA kỳ 1 |
| topUp | d1b0ec623b9b8c8a8e3c62aabaa1ec535480039cd8abecee50944db5f475f95f | 515500 | 363400/120192413 | Không đổi datum |
| cancel | 0f7176080618955ac1f0e94f40d9543db689bb209ab6d2f618e538eaab9ac7dd | 522366 | 507736/153618201 | Burn cặp 100/222 |
| chargeOnTime | bc9f7c4b2bbde75510231015acf44309fc7ddde9977da5100b66f08f19adfaba | 585708 | 1110694/418406344 | Có ít nhất một lần chạm tier giảm giá |
| collectSingle | 044b46a2b327c354e2dc9420ba96046fa21d2a6ac389ba4c5727a7b8ee14e6b0 | 581819 | 1071224/395452521 | Subscribe rồi collect đúng 1 vault |
| chargeLate | _chờ xác nhận_ | _chờ xác nhận_ | _chờ xác nhận_ | Chỉ thu 1 kỳ |
| batchCollect | 48465791089d25d03d974413ea8ec3a963f8b6aa0cb74bdcc704376164515e01 | 777072 | 3066534/1144844528 | Chính xác 3 vault |

Cập nhật lần cuối: 2026-12-11T14:47:12.198Z
