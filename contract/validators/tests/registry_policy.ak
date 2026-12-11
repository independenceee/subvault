// Import khóa xác minh provider.
use aiken/crypto.{VerificationKeyHash}
// Import hàm tạo địa chỉ từ khóa xác minh.
use cardano/address
// Import các hàm tạo và gộp asset.
use cardano/assets.{PolicyId, from_asset, from_lovelace, merge}
// Import tham chiếu output và transaction.
use cardano/transaction.{OutputReference, Transaction}
// Import các hàm mocktail để xây transaction registry.
use mocktail.{
  complete, mint, mock_policy_id, mock_pub_key_hash, mock_utxo_ref,
  mocktail_tx, required_signer_hash, tx_in, tx_out, tx_out_inline_datum,
}
// Import validator registry đang được kiểm thử.
use registry_policy as registry_script
// Import quy tắc tạo datum registry.
use subvault/rules
// Import redeemer mint registry.
use subvault/types.{MintRegistry, RegistryMintRedeemer}

// Tạo transaction registry mô phỏng với seed và chữ ký tùy chọn.
fn registry_transaction(
  policy_id: PolicyId,
  provider: VerificationKeyHash,
  redeemer_seed: OutputReference,
  input_seed: OutputReference,
  signed_by_provider: Bool,
) -> Transaction {
  // Tên registry dùng trong test; production cung cấp tên qua tham số validator.
  let registry_token_name = #"5355425641554c542d494e444558"
  // Tạo datum registry mong đợi từ seed.
  let datum: Data = rules.registry_metadata(1, redeemer_seed)
  // Xây transaction với input seed, mint, output và chữ ký.
  mocktail_tx()
    |> tx_in(
        True,
        input_seed.transaction_id,
        input_seed.output_index,
        from_lovelace(5_000_000),
        address.from_verification_key(provider),
      )
    |> mint(True, 1, policy_id, registry_token_name)
    |> tx_out(
        True,
        address.from_script(mock_policy_id(8)),
        merge(
          from_lovelace(rules.minimum_vault_lovelace),
          from_asset(
            policy_id,
            registry_token_name,
            1,
          ),
        ),
      )
    |> tx_out_inline_datum(True, datum)
    |> required_signer_hash(signed_by_provider, provider)
    |> complete()
}

// Chạy validator registry với transaction và redeemer mẫu.
fn run_registry(
  policy_id: PolicyId,
  provider: VerificationKeyHash,
  redeemer_seed: OutputReference,
  transaction: Transaction,
) -> Bool {
  // Tạo redeemer chứa seed UTxO cần tiêu.
  let redeemer: RegistryMintRedeemer =
    MintRegistry { seed: redeemer_seed }
  // Tạo tên asset registry cho invocation test.
  let registry_token_name = #"5355425641554c542d494e444558"
  // Gọi entrypoint mint của registry policy.
  registry_script.registry_policy.mint(
    provider,
    registry_token_name,
    redeemer,
    policy_id,
    transaction,
  )
}

// Kiểm tra registry mint chấp nhận seed và ghi lại seed.
test registry_mint_accepts_provider_seed_and_records_it() {
  // Tạo provider, policy và seed mẫu.
  let provider = mock_pub_key_hash(1)
  let policy_id = mock_policy_id(0)
  let seed = mock_utxo_ref(2, 0)
  // Chạy transaction có đúng seed và chữ ký provider.
  run_registry(
    policy_id,
    provider,
    seed,
    registry_transaction(policy_id, provider, seed, seed, True),
  )
}

// Kiểm tra registry mint từ chối seed không được tiêu.
test registry_mint_rejects_seed_not_spent() {
  // Tạo provider, policy và hai seed khác nhau.
  let provider = mock_pub_key_hash(1)
  let policy_id = mock_policy_id(0)
  let redeemer_seed = mock_utxo_ref(2, 0)
  let other_input = mock_utxo_ref(3, 0)
  // Kỳ vọng transaction tiêu input khác thì bị từ chối.
  !run_registry(
    policy_id,
    provider,
    redeemer_seed,
    registry_transaction(
      policy_id,
      provider,
      redeemer_seed,
      other_input,
      True,
    ),
  )
}

// Kiểm tra registry mint yêu cầu chữ ký provider.
test registry_mint_requires_provider_signature() {
  // Tạo provider, policy và seed mẫu.
  let provider = mock_pub_key_hash(1)
  let policy_id = mock_policy_id(0)
  let seed = mock_utxo_ref(2, 0)
  // Kỳ vọng transaction không có chữ ký provider bị từ chối.
  !run_registry(
    policy_id,
    provider,
    seed,
    registry_transaction(policy_id, provider, seed, seed, False),
  )
}
