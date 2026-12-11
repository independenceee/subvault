# Preprod transaction evidence

Tệp này được tạo tự động bởi integration test. Không điền hash giả hoặc hash
từ giao dịch không thuộc dự án.

| Giao dịch | TxHash | Fee (lovelace) | ExUnits (mem/cpu) | Ghi chú |
| --- | --- | ---: | ---: | --- |
| initializeRegistry | _chờ xác nhận_ | _chờ xác nhận_ | _chờ xác nhận_ | Seed one-shot |
| subscribe | 0cca8cf0eecec37202edce327f460edcbcc790aef662a3640ccf774a24c4f811 | 651549 | 1707160/609548372 | Đúng 10 ADA kỳ 1 |
| topUp | f7a8e864ea3915e25a5c0a7160769f6c032dee6edd446a994dc736f265499529 | 515500 | 363400/120192413 | Không đổi datum |
| cancel | 714dfe3639d11574b29b2eef65713ee7994dc75463bb81c77673318a9fd8ea47 | 522366 | 507736/153618201 | Burn cặp 100/222 |
| chargeOnTime | _chờ xác nhận_ | _chờ xác nhận_ | _chờ xác nhận_ | Có ít nhất một lần chạm tier giảm giá |
| chargeLate | _chờ xác nhận_ | _chờ xác nhận_ | _chờ xác nhận_ | Chỉ thu 1 kỳ |
| batchCollect | _chờ xác nhận_ | _chờ xác nhận_ | _chờ xác nhận_ | Chính xác 3 vault |

Cập nhật lần cuối: 2026-12-11T10:57:24.888Z
