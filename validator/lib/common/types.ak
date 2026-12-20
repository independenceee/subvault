// Import khóa xác minh của chủ sở hữu thành viên.
use aiken/crypto.{VerificationKeyHash}

// Một thành viên trong validator. Toàn bộ trạng thái của mọi thành viên nằm trong
// một datum duy nhất của UTxO validator (mô hình trạng thái tập trung), khác với thiết kế
// mỗi thành viên một vault UTxO riêng.
pub type Member {
  Member {
    // Số thứ tự thành viên, tăng dần và duy nhất.
    id: Int,
    // Khóa xác minh của chủ sở hữu (người ký khi cancel).
    owner: VerificationKeyHash,
    // Số ADA còn lại trong validator thuộc về thành viên này (trả phí).
    balance: Int,
    // Số chu kỳ đã thanh toán (tính hạng giảm giá).
    paid_cycles: Int,
    // Thời điểm (ms) được thu phí kế tiếp.
    next_charge_at: Int,
  }
}

// Trạng thái của validator: bộ đếm id và danh sách thành viên sắp xếp theo id.
pub type VaultState {
  VaultState { next_id: Int, members: List<Member> }
}

// Redeemer cho entrypoint spend (mọi thao tác trên validator UTxO).
pub type VaultRedeemer {
  // Đăng ký thành viên mới, mint cặp CIP68; owner nhận thẻ #222.
  Subscribe { owner: VerificationKeyHash }
  // Thu phí nhiều thành viên trong một lần chạy script (batch).
  Charge { member_ids: List<Int> }
  // Nạp thêm ADA cho một thành viên.
  TopUp { member_id: Int }
  // Hủy thành viên, hoàn tiền và burn cặp token.
  Cancel { member_id: Int }
}

// Redeemer cho entrypoint mint.
pub type VaultMintRedeemer {
  // Khởi tạo validator một lần duy nhất bằng seed UTxO.
  Initialize
  // Mint cặp CIP68 reference/user.
  MintPair
  // Burn cặp CIP68 reference/user.
  BurnPair
}

// Tên asset của validator NFT đánh dấu UTxO trạng thái duy nhất ("Vault").
pub const vault_nft_name = #"5661756c74"
