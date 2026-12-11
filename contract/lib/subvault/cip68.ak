// Import các thao tác bytearray để ghép và kiểm tra tên token.
use aiken/primitive/bytearray
// Import các thao tác số nguyên để chuyển member ID sang chuỗi.
use aiken/primitive/int
// Import các thao tác chuỗi để tạo tên thành viên.
use aiken/primitive/string

// Định nghĩa tiền tố CIP68 cho token reference.
pub const prefix_100: ByteArray = #"000643b0"
// Định nghĩa tiền tố CIP68 cho token user.
pub const prefix_222: ByteArray = #"000de140"

// Tạo tên hiển thị của thành viên từ ID số nguyên.
pub fn member_name(member_id: Int) -> ByteArray {
  // Ghép tiền tố "Member #" với ID đã chuyển thành bytearray.
  bytearray.concat(
    #"4d656d6265722023",
    string.to_bytearray(int.to_string(member_id)),
  )
}

// Tạo tên token reference CIP68 bằng cách thêm tiền tố 100.
pub fn reference_name(name: ByteArray) -> ByteArray {
  // Ghép tiền tố reference với phần tên thành viên.
  bytearray.concat(prefix_100, name)
}

// Tạo tên token user CIP68 bằng cách thêm tiền tố 222.
pub fn user_name(name: ByteArray) -> ByteArray {
  // Ghép tiền tố user với phần tên thành viên.
  bytearray.concat(prefix_222, name)
}

// Kiểm tra một cặp reference/user có đúng chuẩn CIP68 hay không.
pub fn is_matching_pair(reference: ByteArray, user: ByteArray) -> Bool {
  // Yêu cầu cả hai tên có tiền tố đúng và phần hậu tố giống nhau.
  and {
    bytearray.starts_with(reference, prefix_100),
    bytearray.starts_with(user, prefix_222),
    bytearray.drop(reference, 4) == bytearray.drop(user, 4),
  }
}

// Kiểm tra các tên token được tạo bằng tiền tố CIP68 chuẩn.
test cip68_labels_use_standard_prefixes() {
  // Tạo tên reference và xác nhận kết quả bytearray mong đợi.
  reference_name(#"4d656d626572202331")
    == #"000643b04d656d626572202331"
    // Tạo tên user và xác nhận kết quả bytearray mong đợi.
    && user_name(#"4d656d626572202331")
      == #"000de1404d656d626572202331"
}

// Kiểm tra cặp token chỉ khớp khi phần hậu tố giống nhau.
test cip68_pair_requires_equal_suffixes() {
  // Hai token cùng member ID phải tạo thành cặp hợp lệ.
  is_matching_pair(
    reference_name(member_name(1)),
    user_name(member_name(1)),
  )
    // Hai token thuộc member ID khác nhau phải bị từ chối.
    && !is_matching_pair(
      reference_name(member_name(1)),
      user_name(member_name(2)),
    )
}
