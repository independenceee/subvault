// Import hàm băm khóa xác minh dùng để định danh tính chủ sở hữu.
use aiken/crypto.{VerificationKeyHash}
// Import tham chiếu UTxO dùng làm seed duy nhất của registry.
use cardano/transaction.{OutputReference}

// Định nghĩa datum CIP68 gồm metadata và phiên bản schema.
pub type CIP68 {
  CIP68 {
    // Lưu các cặp khóa và giá trị metadata dưới dạng Data.
    metadata: Pairs<Data, Data>,
    // Lưu phiên bản schema để validator kiểm tra tương thích.
    version: Int,
  }
}

// Định nghĩa các hành động có thể thực hiện trên vault thành viên hoặc registry.
pub type VaultRedeemer {
  // Đăng ký thành viên mới và gắn owner là khóa xác minh.
  Subscribe { owner: VerificationKeyHash }
  // Nạp thêm ADA vào vault hiện có.
  TopUp
  // Yêu cầu thu phí chu kỳ cho thành viên.
  Charge
  // Hủy thành viên và hoàn trả tài sản.
  Cancel
}

// Định nghĩa các hành động mint/burn cho cặp token CIP68.
pub type MintRedeemer {
  // Mint cặp token reference/user cho owner được chỉ định.
  MintPair { owner: VerificationKeyHash }
  // Burn cặp token reference/user hiện có.
  BurnPair
}

// Định nghĩa redeemer dùng để mint registry.
pub type RegistryMintRedeemer {
  // Mint registry dựa trên UTxO seed duy nhất.
  MintRegistry { seed: OutputReference }
}

// Định nghĩa redeemer dùng cho quy trình thu phí hàng loạt.
pub type BatchRedeemer {
  // Thu phí cho toàn bộ vault thành viên trong transaction.
  BatchCollect
}
