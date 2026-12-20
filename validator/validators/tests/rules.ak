// Import fuzz để sinh dữ liệu ngẫu nhiên cho property test.
use aiken/fuzz
// Import thao tác bytearray để kiểm tra tiền tố/hậu tố tên token.
use aiken/primitive/bytearray
// Import quy tắc dùng chung.
use common/rules

// Phí mỗi kỳ luôn nằm trong [80%, 100%] phí gốc và không tăng khi lên hạng.
test prop_fee_is_bounded_and_non_increasing(cycles via fuzz.int_between(0, 40)) {
  let base = 10_000_000
  let fee = rules.fee_for_cycle(base, cycles)
  let next = rules.fee_for_cycle(base, cycles + 1)
  and {
    fee >= base * 80 / 100,
    fee <= base,
    next <= fee,
  }
}

// valid_window khớp đúng định nghĩa biên: lower inclusive, upper exclusive,
// độ rộng dương và không vượt cửa sổ tối đa.
test prop_valid_window_matches_bounds(
  params via fuzz.tuple4(
    fuzz.int_between(0, 300_000),
    fuzz.int_between(-60_000, 240_000),
    fuzz.bool(),
    fuzz.bool(),
  ),
) {
  let (offset, width, lower_inclusive, upper_inclusive) = params
  let lower = 600_000 + offset
  let upper = lower + width
  rules.valid_window(lower, lower_inclusive, upper, upper_inclusive) == (
    lower_inclusive && !upper_inclusive && upper > lower && upper - lower <= rules.maximum_validity_window
  )
}

// Tên CIP-68 của một member: reference có tiền tố #100, user có tiền tố #222,
// hậu tố giống nhau, và hai id khác nhau cho tên khác nhau.
test prop_cip68_names_share_suffix(
  ids via fuzz.tuple(
    fuzz.int_between(0, 1_000_000),
    fuzz.int_between(0, 1_000_000),
  ),
) {
  let (first, second) = ids
  let reference = rules.reference_name(first)
  let user = rules.user_name(first)
  and {
    bytearray.starts_with(reference, rules.prefix_100),
    bytearray.starts_with(user, rules.prefix_222),
    bytearray.drop(reference, 4) == bytearray.drop(user, 4),
    rules.reference_name(first) == rules.reference_name(second) == (
      first == second
    ),
  }
}
