// Import dictionary để đọc danh sách token mint.
use aiken/collection/dict
// Import danh sách để lọc và kiểm tra output/input.
use aiken/collection/list
// Import khóa xác minh của provider.
use aiken/crypto.{VerificationKeyHash}
// Import các hàm đọc asset và flatten value.
use cardano/assets.{PolicyId, flatten, lovelace_of, quantity_of, tokens}
// Import datum inline và transaction.
use cardano/transaction.{InlineDatum, Transaction}
// Import quy tắc tạo datum registry.
use subvault/rules
// Import datum và redeemer registry.
use subvault/types.{CIP68, RegistryMintRedeemer, MintRegistry}

// Định nghĩa validator registry nhận tên asset từ lúc biên dịch.
// Tên này không còn nằm trong hằng số cứng của contract.
validator registry_policy(
  provider: VerificationKeyHash,
  registry_token_name: ByteArray,
) {
  // Nhánh mint chỉ được gọi khi có hành động mint/burn registry.
  mint(
    redeemer: RegistryMintRedeemer,
    policy_id: PolicyId,
    transaction: Transaction,
  ) {
    // Lấy UTxO seed mà redeemer yêu cầu phải được tiêu.
    let MintRegistry { seed } = redeemer
    // Đọc danh sách token được mint/burn trong policy hiện tại.
    let own_tokens = tokens(transaction.mint, policy_id) |> dict.to_pairs
    // Registry chỉ được phép mint đúng một token duy nhất.
    expect [Pair(name, quantity)] = own_tokens
    // Tìm output có chứa đúng registry asset name được truyền vào validator.
    let registry_outputs = list.filter(transaction.outputs, fn(output) {
      quantity_of(output.value, policy_id, registry_token_name) == 1
    })
    // Registry transaction bắt buộc tạo đúng một output registry.
    expect [registry_output] = registry_outputs
    // Đọc datum inline của output registry.
    expect InlineDatum(datum_data) = registry_output.datum
    // Ép kiểu datum về cấu trúc CIP68 của Subvault.
    expect datum: CIP68 = datum_data
    and {
      // Tên token minted phải khớp tham số truyền vào.
      name == registry_token_name,
      // Số lượng mint phải là 1.
      quantity == 1,
      // Provider phải ký transaction để tạo registry.
      list.has(transaction.extra_signatories, provider),
      // Phải tiêu UTxO trùng với seed trong redeemer.
      list.any(
        transaction.inputs,
        fn(input) { input.output_reference == seed },
      ),
      // Chỉ được tạo một registry output.
      list.length(registry_outputs) == 1,
      // Datum phải chứa ID registry 1 và seed reference chính xác.
      datum == rules.registry_metadata(1, seed),
      // Output chỉ được chứa ADA và đúng một registry asset.
      list.length(flatten(registry_output.value)) == 2,
      // Registry output phải giữ tối thiểu số ADA được yêu cầu.
      lovelace_of(registry_output.value) >= rules.minimum_vault_lovelace,
    }
  }

  // Từ chối mọi entrypoint khác ngoài mint registry.
  else(_) {
    fail
  }
}
