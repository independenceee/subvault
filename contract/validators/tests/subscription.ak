// Import địa chỉ Cardano để tạo provider address.
use cardano/address
// Import policy ID để mô phỏng asset.
use cardano/assets.{PolicyId}
// Import transaction để khai báo kiểu dữ liệu test.
use cardano/transaction.{Transaction}
// Import các hàm mocktail để xây transaction test.
use mocktail.{complete, mint, mock_policy_id, mock_pub_key_hash, mocktail_tx}
// Import validator subscription đang được kiểm thử.
use subscription as vault_script
// Import hàm tạo tên CIP68.
use subvault/cip68
// Import tất cả redeemer của vault và mint.
use subvault/types.{
  BatchCollect, BatchRedeemer, BurnPair, Cancel, Charge, MintPair, MintRedeemer,
  Subscribe, TopUp, VaultRedeemer,
}

// Kiểm tra hai constructor của MintRedeemer được bao phủ.
test mint_redeemers_cover_pair_mint_and_burn() {
  // Tạo redeemer mint với owner mẫu.
  let mint: MintRedeemer =
    MintPair { owner: mock_pub_key_hash(1) }
  // Tạo redeemer burn.
  let burn: MintRedeemer = BurnPair
  // Xác nhận mint chỉ khớp constructor MintPair.
  when mint is {
    MintPair { .. } -> True
    BurnPair -> False
  // Xác nhận burn chỉ khớp constructor BurnPair.
  } && when burn is {
    MintPair { .. } -> False
    BurnPair -> True
  }
}

// Kiểm tra tất cả action của VaultRedeemer được bao phủ.
test vault_redeemers_cover_all_spend_actions() {
  // Tạo redeemer Subscribe với owner mẫu.
  let subscribe: VaultRedeemer =
    Subscribe { owner: mock_pub_key_hash(1) }
  // Tạo redeemer nạp tiền.
  let top_up: VaultRedeemer = TopUp
  // Tạo redeemer thu phí.
  let charge: VaultRedeemer = Charge
  // Tạo redeemer hủy.
  let cancel: VaultRedeemer = Cancel
  // Xác nhận Subscribe chỉ khớp đúng constructor.
  when subscribe is {
    Subscribe { .. } -> True
    _ -> False
  // Xác nhận TopUp chỉ khớp đúng constructor.
  } && when top_up is {
    TopUp -> True
    _ -> False
  // Xác nhận Charge chỉ khớp đúng constructor.
  } && when charge is {
    Charge -> True
    _ -> False
  // Xác nhận Cancel chỉ khớp đúng constructor.
  } && when cancel is {
    Cancel -> True
    _ -> False
  }
}

// Kiểm tra BatchRedeemer có duy nhất constructor BatchCollect.
test batch_redeemer_collects_with_one_constructor() {
  // Tạo redeemer batch.
  let redeemer: BatchRedeemer = BatchCollect
  // Khớp mẫu constructor để xác nhận kiểu.
  let BatchCollect = redeemer
  // Test thành công khi mọi bước đều khớp.
  True
}

// Tạo transaction mô phỏng burn cặp token CIP68.
fn burn_transaction(
  policy_id: PolicyId,
  reference_name: ByteArray,
  user_name: ByteArray,
  burn_reference: Bool,
  burn_user: Bool,
) -> Transaction {
  // Bắt đầu transaction mock và thêm burn cho từng token.
  mocktail_tx()
    |> mint(burn_reference, -1, policy_id, reference_name)
    |> mint(burn_user, -1, policy_id, user_name)
    |> complete()
}

// Chạy validator burn với các tham số mock.
fn run_burn(policy_id: PolicyId, transaction: Transaction) -> Bool {
  // Tạo địa chỉ provider mẫu.
  let provider = address.from_verification_key(mock_pub_key_hash(1))
  // Tạo policy registry mẫu.
  let registry_policy = mock_policy_id(8)
  // Tạo tên registry token mẫu.
  let registry_token_name = #"5355425641554c542d494e444558"
  // Gọi entrypoint mint của validator subscription.
  vault_script.subscription.mint(
    provider,
    registry_policy,
    registry_token_name,
    BurnPair,
    policy_id,
    transaction,
  )
}

// Kiểm tra burn chấp nhận cặp CIP68 khớp nhau.
test burn_accepts_the_matching_cip68_pair() {
  // Tạo policy và tên thành viên mẫu.
  let policy_id = mock_policy_id(0)
  let name = cip68.member_name(7)
  // Chạy burn với reference và user token khớp.
  run_burn(
    policy_id,
    burn_transaction(
      policy_id,
      cip68.reference_name(name),
      cip68.user_name(name),
      True,
      True,
    ),
  )
}

// Kiểm tra burn từ chối khi reference token không bị burn.
test burn_rejects_an_unburned_reference_token() fail {
  // Tạo policy và tên thành viên mẫu.
  let policy_id = mock_policy_id(0)
  let name = cip68.member_name(7)
  // Kỳ vọng validator trả False khi reference không bị burn.
  expect !run_burn(
    policy_id,
    burn_transaction(
      policy_id,
      cip68.reference_name(name),
      cip68.user_name(name),
      False,
      True,
    ),
  )
}

// Kiểm tra burn từ chối khi user token không bị burn.
test burn_rejects_an_unburned_user_token() fail {
  // Tạo policy và tên thành viên mẫu.
  let policy_id = mock_policy_id(0)
  let name = cip68.member_name(7)
  // Kỳ vọng validator trả False khi user token không bị burn.
  expect !run_burn(
    policy_id,
    burn_transaction(
      policy_id,
      cip68.reference_name(name),
      cip68.user_name(name),
      True,
      False,
    ),
  )
}

// Kiểm tra burn từ chối cặp token có hậu tố khác nhau.
test burn_rejects_mismatched_asset_suffixes() {
  // Tạo policy và hai tên thành viên khác nhau.
  let policy_id = mock_policy_id(0)
  !run_burn(
    policy_id,
    burn_transaction(
      policy_id,
      cip68.reference_name(cip68.member_name(7)),
      cip68.user_name(cip68.member_name(8)),
      True,
      True,
    ),
  )
}
