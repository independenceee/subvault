// Import thao tác bytearray để ghép tên asset.
use aiken/primitive/bytearray
// Import chuyển số nguyên sang chuỗi.
use aiken/primitive/int
use aiken/primitive/string

// Độ rộng tối đa của cửa sổ validity cho giao dịch thu phí.
pub const maximum_validity_window = 120_000

// Chu kỳ thanh toán mặc định (ms).
pub const default_cycle_milliseconds = 600_000

// Phí gốc mặc định cho chu kỳ Bronze.
pub const default_base_fee_lovelace = 10_000_000

// Tiền tố CIP-68 cho reference token (#100) và user token (#222).
pub const prefix_100 = #"000643b0"

pub const prefix_222 = #"000de140"

// Phí của chu kỳ kế tiếp theo số chu kỳ đã trả:
// - kỳ 1-2: phí gốc; kỳ 3-5: giảm 10%; từ kỳ 6: giảm 20%.
pub fn fee_for_cycle(base_fee: Int, paid_cycles: Int) -> Int {
  let next_cycle = paid_cycles + 1
  if next_cycle <= 2 {
    base_fee
  } else if next_cycle <= 5 {
    base_fee * 90 / 100
  } else {
    base_fee * 80 / 100
  }
}

// Tên asset thành viên: "Member #<id>".
pub fn member_name(member_id: Int) -> ByteArray {
  bytearray.concat(
    #"4d656d6265722023",
    string.to_bytearray(int.to_string(member_id)),
  )
}

// Tên reference token CIP-68 của thành viên.
pub fn reference_name(member_id: Int) -> ByteArray {
  bytearray.concat(prefix_100, member_name(member_id))
}

// Tên user token CIP-68 của thành viên.
pub fn user_name(member_id: Int) -> ByteArray {
  bytearray.concat(prefix_222, member_name(member_id))
}

// Thời điểm thu phí kế tiếp: cộng một chu kỳ vào cận trên validity range.
pub fn next_due_time(upper: Int, cycle_milliseconds: Int) -> Int {
  upper + cycle_milliseconds
}

// Cửa sổ validity hợp lệ: lower inclusive, upper exclusive, có độ rộng
// dương và không vượt quá 2 phút.
pub fn valid_window(
  lower: Int,
  lower_inclusive: Bool,
  upper: Int,
  upper_inclusive: Bool,
) -> Bool {
  and {
    lower_inclusive,
    !upper_inclusive,
    upper > lower,
    upper - lower <= maximum_validity_window,
  }
}
