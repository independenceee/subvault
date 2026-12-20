// Import dictionary để đọc token mint theo policy.
use aiken/collection/dict
// Import danh sách để lọc, tìm và ánh xạ phần tử.
use aiken/collection/list
// Import khóa xác minh của provider và chủ sở hữu.
use aiken/crypto.{VerificationKeyHash}
// Import kiểu Finite để yêu cầu validity range có cận rõ ràng.
use aiken/interval.{Finite}
// Import thao tác bytearray để kiểm tra tiền tố token.
use aiken/primitive/bytearray
// Import hàm tạo địa chỉ script.
use cardano/address.{Script, VerificationKey}
// Import credential để phân biệt địa chỉ ví và script.
// Import các hàm đọc asset và tạo Value.
use cardano/assets.{
  PolicyId, from_asset, lovelace_of, merge, quantity_of, tokens,
  without_lovelace,
}
// Import các kiểu transaction và hàm tìm input.
use cardano/transaction.{
  InlineDatum, Input, Output, OutputReference, Transaction, find_input,
}
// Import quy tắc dùng chung.
use common/rules
// Import các kiểu datum/redeemer của validator.
use common/types.{
  BurnPair, Cancel, Charge, Initialize, Member, MintPair, Subscribe, TopUp,
  VaultMintRedeemer, VaultRedeemer, VaultState, vault_nft_name,
}

// Mô hình trạng thái tập trung: toàn bộ thành viên nằm trong MỘT UTxO trạng thái.
// - Batch charge chỉ cần một input, một output và một lần chạy script cho N
//   thành viên (không cần withdraw-zero vì không có N vault độc lập để
//   double-satisfy).
// - Đổi lại, mọi thao tác (subscribe/topup/charge/cancel) phải serialize qua
//   cùng một UTxO: trade-off ngược với thiết kế sharded per-vault.
// Script này vừa là địa chỉ spend vừa là mint policy của cặp CIP-68 và validator
// NFT (một script hash dùng cho cả hai mục đích), nên không có vòng phụ thuộc
// hash giữa policy và địa chỉ.
validator vault_validator(
  // Seed UTxO one-shot: validator chỉ được khởi tạo một lần.
  seed: OutputReference,
  // Provider nhận phí và ký giao dịch thu phí.
  provider: VerificationKeyHash,
  // Phí gốc mỗi chu kỳ.
  base_fee: Int,
  // Độ dài chu kỳ thanh toán (ms).
  cycle_milliseconds: Int,
  // ADA tối thiểu luôn giữ trong validator (min-UTxO + đệm).
  reserve: Int,
) {
  // Nhánh mint: khởi tạo validator, mint/burn cặp CIP-68.
  mint(
    redeemer: VaultMintRedeemer,
    policy_id: PolicyId,
    transaction: Transaction,
  ) {
    // Danh sách token của chính policy này trong transaction.
    let minted = tokens(transaction.mint, policy_id) |> dict.to_pairs
    when redeemer is {
      // Khởi tạo validator một lần duy nhất bằng seed UTxO.
      Initialize -> {
        let own_address = address.from_script(policy_id)
        let vault_outputs = list.filter(
          transaction.outputs,
          fn(output) {
            output.address == own_address && quantity_of(
              output.value,
              policy_id,
              vault_nft_name,
            ) == 1
          },
        )
        expect [vault_output] = vault_outputs
        expect InlineDatum(vault_data) = vault_output.datum
        expect VaultState { next_id, members } = vault_data
        and {
          // Mint đúng một validator NFT.
          minted == [Pair(vault_nft_name, 1)],
          // Provider phải ký.
          list.has(transaction.extra_signatories, provider),
          // Seed phải thực sự bị tiêu để bảo đảm one-shot.
          list.any(
            transaction.inputs,
            fn(input) { input.output_reference == seed },
          ),
          // Trạng thái khởi tạo rỗng.
          next_id == 1,
          list.length(members) == 0,
          // Output giữ đủ ADA dự phòng và chỉ chứa ADA + validator NFT.
          lovelace_of(vault_output.value) >= reserve,
          without_lovelace(vault_output.value) == from_asset(
            policy_id,
            vault_nft_name,
            1,
          ),
        }
      }
      // Mint cặp CIP68: đúng hai token +1 là #100/#222 cùng hậu tố.
      MintPair -> valid_pair(minted, 1)
      // Burn cặp CIP68: đúng hai token -1 là #100/#222 cùng hậu tố.
      BurnPair -> valid_pair(minted, -1)
    }
  }

  // Nhánh spend: mọi thao tác trên validator UTxO.
  spend(
    datum_opt: Option<Data>,
    redeemer: VaultRedeemer,
    output_reference: OutputReference,
    transaction: Transaction,
  ) {
    // Validator UTxO bắt buộc có datum.
    expect Some(datum_data) = datum_opt
    // Tìm input đang bị tiêu.
    expect Some(own_input) = find_input(transaction.inputs, output_reference)
    // Credential của script chính là mint policy của validator NFT và member token.
    expect Script(own_hash) = own_input.output.address.payment_credential
    // Input phải thật sự giữ validator NFT (không phải UTxO rác gửi tới địa chỉ).
    expect quantity_of(own_input.output.value, own_hash, vault_nft_name) == 1
    // Giải mã trạng thái hiện tại.
    expect state: VaultState = datum_data
    // Chỉ được có đúng một validator UTxO được tiêu và một validator UTxO tiếp tục,
    // nhận diện bằng validator NFT duy nhất.
    // So credential trước để input ví không phải đọc token.
    let vault_inputs = list.filter(
      transaction.inputs,
      fn(input) {
        input.output.address.payment_credential == Script(own_hash) && quantity_of(
          input.output.value,
          own_hash,
          vault_nft_name,
        ) == 1
      },
    )
    expect [_] = vault_inputs
    let vault_outputs = list.filter(
      transaction.outputs,
      fn(output) {
        output.address.payment_credential == Script(own_hash) && quantity_of(
          output.value,
          own_hash,
          vault_nft_name,
        ) == 1
      },
    )
    expect [vault_output] = vault_outputs
    // Đọc trạng thái kế tiếp.
    expect InlineDatum(output_data) = vault_output.datum
    expect output_state: VaultState = output_data

    // Phân loại thao tác.
    when redeemer is {
      Subscribe { owner } ->
        valid_subscribe(
          own_input,
          vault_output,
          state,
          output_state,
          owner,
          own_hash,
          transaction,
          provider,
          base_fee,
          cycle_milliseconds,
          reserve,
        )
      Charge { member_ids } ->
        valid_charge(
          own_input,
          vault_output,
          state,
          output_state,
          member_ids,
          own_hash,
          transaction,
          provider,
          base_fee,
          cycle_milliseconds,
          reserve,
        )
      TopUp { member_id } ->
        valid_top_up(
          own_input,
          vault_output,
          state,
          output_state,
          member_id,
          own_hash,
          transaction,
          reserve,
        )
      Cancel { member_id } ->
        valid_cancel(
          own_input,
          vault_output,
          state,
          output_state,
          member_id,
          own_hash,
          transaction,
          reserve,
        )
    }
  }

  // Từ chối mọi entrypoint khác.
  else(_) {
    fail
  }
}

// Kiểm tra cặp CIP-68: đúng hai token, cùng số lượng mong đợi, tiền tố
// #100/#222 và hậu tố giống nhau.
fn valid_pair(
  minted: List<Pair<ByteArray, Int>>,
  expected_quantity: Int,
) -> Bool {
  when minted is {
    [Pair(reference, reference_quantity), Pair(user, user_quantity)] -> and {
        reference_quantity == expected_quantity,
        user_quantity == expected_quantity,
        bytearray.starts_with(reference, rules.prefix_100),
        bytearray.starts_with(user, rules.prefix_222),
        bytearray.drop(reference, 4) == bytearray.drop(user, 4),
      }
    _ -> False
  }
}

// Đăng ký thành viên mới: thêm member vào state, mint cặp CIP68, chuyển thẻ
// user cho owner và trả phí kỳ đầu cho provider.
fn valid_subscribe(
  own_input: Input,
  vault_output: Output,
  state: VaultState,
  output_state: VaultState,
  owner: VerificationKeyHash,
  own_hash: PolicyId,
  transaction: Transaction,
  provider: VerificationKeyHash,
  base_fee: Int,
  cycle_milliseconds: Int,
  reserve: Int,
) -> Bool {
  let VaultState { next_id, members } = state
  // Cận validity range.
  expect Finite(lower) = transaction.validity_range.lower_bound.bound_type
  expect Finite(upper) = transaction.validity_range.upper_bound.bound_type
  let window_ok = rules.valid_window(
    lower,
    transaction.validity_range.lower_bound.is_inclusive,
    upper,
    transaction.validity_range.upper_bound.is_inclusive,
  )
  // Tên asset của thành viên mới.
  let reference_name = rules.reference_name(next_id)
  let user_name = rules.user_name(next_id)
  // Phần nạp thêm vào validator chính là số dư của thành viên.
  let deposit = lovelace_of(vault_output.value) - lovelace_of(
    own_input.output.value,
  )
  // Thành viên mới với hạn thu phí đầu tiên sau một chu kỳ.
  let new_member = Member {
    id: next_id,
    owner,
    balance: deposit,
    paid_cycles: 1,
    next_charge_at: upper + cycle_milliseconds,
  }
  // Tổng ADA provider nhận trong transaction.
  let provider_paid = lovelace_to_credential(transaction.outputs, provider)
  and {
    // Trạng thái kế tiếp: id tăng 1 và member mới được nối vào danh sách.
    output_state == VaultState {
      next_id: next_id + 1,
      members: list.concat(members, [new_member]),
    },
    window_ok,
    deposit > 0,
    lovelace_of(vault_output.value) >= reserve,
    // Mint đúng cặp token của thành viên này.
    quantity_of(transaction.mint, own_hash, reference_name) == 1,
    quantity_of(transaction.mint, own_hash, user_name) == 1,
    // Thẻ user gửi đúng owner.
    list.any(
      transaction.outputs,
      fn(output) {
        quantity_of(output.value, own_hash, user_name) == 1 && output.address.payment_credential == VerificationKey(
          owner,
        )
      },
    ),
    // Owner ký.
    list.has(transaction.extra_signatories, owner),
    // Provider nhận tối thiểu phí kỳ đầu.
    provider_paid >= base_fee,
    // Validator giữ nguyên token cũ + reference token mới.
    merge(
      without_lovelace(own_input.output.value),
      from_asset(own_hash, reference_name, 1),
    ) == without_lovelace(vault_output.value),
  }
}

// Thu phí một hoặc nhiều thành viên trong cùng một lần chạy script.
fn valid_charge(
  own_input: Input,
  vault_output: Output,
  state: VaultState,
  output_state: VaultState,
  member_ids: List<Int>,
  own_hash: PolicyId,
  transaction: Transaction,
  provider: VerificationKeyHash,
  base_fee: Int,
  cycle_milliseconds: Int,
  reserve: Int,
) -> Bool {
  let VaultState { next_id, members } = state
  expect Finite(lower) = transaction.validity_range.lower_bound.bound_type
  expect Finite(upper) = transaction.validity_range.upper_bound.bound_type
  let window_ok = rules.valid_window(
    lower,
    transaction.validity_range.lower_bound.is_inclusive,
    upper,
    transaction.validity_range.upper_bound.is_inclusive,
  )
  // Cập nhật và đối chiếu output song song trong một lượt O(số member + số id).
  let (total_fee, charge_ok) = charge_members(
    members,
    output_state.members,
    member_ids,
    lower,
    upper,
    base_fee,
    cycle_milliseconds,
    0,
    True,
  )
  let input_ada = lovelace_of(own_input.output.value)
  let output_ada = lovelace_of(vault_output.value)
  let provider_paid = lovelace_to_credential(transaction.outputs, provider)
  and {
    // Bộ đếm id không đổi (members đã được đối chiếu trong charge_members).
    output_state.next_id == next_id,
    charge_ok,
    strictly_increasing(member_ids),
    list.length(member_ids) > 0,
    window_ok,
    // Validator chi đúng tổng phí cho các thành viên được thu.
    output_ada == input_ada - total_fee,
    output_ada >= reserve,
    // Không đụng tới token (kể cả validator NFT và member reference tokens).
    without_lovelace(vault_output.value) == without_lovelace(
      own_input.output.value,
    ),
    // Không mint/burn gì dưới policy này.
    list.length(tokens(transaction.mint, own_hash) |> dict.to_pairs) == 0,
    // Provider ký.
    list.has(transaction.extra_signatories, provider),
    // Provider nhận đủ tổng phí.
    provider_paid >= total_fee,
  }
}

// Kiểm tra danh sách id tăng nghiêm ngặt (không thu trùng một member).
fn strictly_increasing(ids: List<Int>) -> Bool {
  when ids is {
    [] -> True
    [_] -> True
    [first, second, ..rest] ->
      first < second && strictly_increasing([second, ..rest])
  }
}

// Duyệt members và output members song song: thu đúng các id (đã sắp tăng
// dần), mỗi member output phải khớp kỳ vọng (đã thu hoặc giữ nguyên). Không
// dựng lại cả danh sách rồi so sánh toàn bộ datum như trước.
fn charge_members(
  members: List<Member>,
  output_members: List<Member>,
  ids: List<Int>,
  lower: Int,
  upper: Int,
  base_fee: Int,
  cycle_milliseconds: Int,
  total_fee: Int,
  ok: Bool,
) -> (Int, Bool) {
  when members is {
    // Hết member: ids và output cũng phải hết.
    [] ->
      (
        total_fee,
        ok && list.length(ids) == 0 && list.length(output_members) == 0,
      )
    [member, ..rest] ->
      when output_members is {
        // Thiếu output tiếp tục.
        [] -> (total_fee, False)
        [output_member, ..output_rest] ->
          when ids is {
            // Không còn id cần thu: phần đuôi input/output phải y nguyên.
            [] -> (total_fee, ok && output_members == members)
            [id, ..remaining_ids] ->
              if id == member.id {
                // Thu phí thành viên này và đối chiếu output tương ứng.
                let fee = rules.fee_for_cycle(base_fee, member.paid_cycles)
                let expected = Member {
                  id: member.id,
                  owner: member.owner,
                  balance: member.balance - fee,
                  paid_cycles: member.paid_cycles + 1,
                  next_charge_at: upper + cycle_milliseconds,
                }
                let (fee_sum, tail_ok) = charge_members(
                  rest,
                  output_rest,
                  remaining_ids,
                  lower,
                  upper,
                  base_fee,
                  cycle_milliseconds,
                  total_fee + fee,
                  ok,
                )
                (
                  fee_sum,
                  tail_ok && output_member == expected && lower >= member.next_charge_at && member.balance - fee >= 0,
                )
              } else if id < member.id {
                // id không tồn tại (members tăng dần theo id).
                (total_fee, False)
              } else {
                // Member này không bị thu: output phải giữ nguyên.
                let (fee_sum, tail_ok) = charge_members(
                  rest,
                  output_rest,
                  ids,
                  lower,
                  upper,
                  base_fee,
                  cycle_milliseconds,
                  total_fee,
                  ok,
                )
                (fee_sum, tail_ok && output_member == member)
              }
          }
      }
  }
}

// Nạp thêm ADA cho một thành viên: số ADA vào validator chính là phần tăng số dư.
fn valid_top_up(
  own_input: Input,
  vault_output: Output,
  state: VaultState,
  output_state: VaultState,
  member_id: Int,
  own_hash: PolicyId,
  transaction: Transaction,
  reserve: Int,
) -> Bool {
  let VaultState { next_id, members } = state
  // Thành viên phải tồn tại.
  expect Some(target) = list.find(members, fn(m) { m.id == member_id })
  let delta = lovelace_of(vault_output.value) - lovelace_of(
    own_input.output.value,
  )
  let expected_members = list.map(
    members,
    fn(m) {
      if m.id == member_id {
        Member { ..m, balance: m.balance + delta }
      } else {
        m
      }
    },
  )
  and {
    output_state == VaultState { next_id, members: expected_members },
    // Chỉ nạp thêm, không rút bớt.
    delta > 0,
    lovelace_of(vault_output.value) >= reserve,
    // Không đổi token và không mint/burn.
    without_lovelace(vault_output.value) == without_lovelace(
      own_input.output.value,
    ),
    list.length(tokens(transaction.mint, own_hash) |> dict.to_pairs) == 0,
    // Thành viên đích có số dư mới dương.
    target.balance + delta > 0,
  }
}

// Hủy thành viên: xóa khỏi state, hoàn tiền cho ví giữ thẻ 222, burn cặp CIP-68.
// Quyền sở hữu gắn với User NFT (222) đúng như đề: ai đang giữ thẻ (key address)
// thì người đó ký và nhận hoàn tiền, không dựa vào owner lưu trong datum.
fn valid_cancel(
  own_input: Input,
  vault_output: Output,
  state: VaultState,
  output_state: VaultState,
  member_id: Int,
  own_hash: PolicyId,
  transaction: Transaction,
  reserve: Int,
) -> Bool {
  let VaultState { next_id, members } = state
  // Thành viên phải tồn tại.
  expect Some(target) = list.find(members, fn(m) { m.id == member_id })
  let reference_name = rules.reference_name(member_id)
  let user_name = rules.user_name(member_id)
  // Tìm input chứa đúng thẻ 222 của thành viên này.
  let user_inputs = list.filter(
    transaction.inputs,
    fn(input) { quantity_of(input.output.value, own_hash, user_name) == 1 },
  )
  // Bắt buộc đúng một thẻ 222 và nó nằm ở địa chỉ ví (khóa xác minh).
  expect [user_input] = user_inputs
  expect VerificationKey(holder) = user_input.output.address.payment_credential
  // Tổng ADA gửi về ví giữ thẻ (gồm cả change về cùng địa chỉ).
  let refunded = lovelace_to_credential(transaction.outputs, holder)
  and {
    // Xóa đúng thành viên khỏi danh sách.
    output_state == VaultState {
      next_id,
      members: list.filter(members, fn(m) { m.id != member_id }),
    },
    // Validator chỉ mất đúng số dư của thành viên.
    lovelace_of(vault_output.value) == lovelace_of(own_input.output.value) - target.balance,
    lovelace_of(vault_output.value) >= reserve,
    // Ví giữ thẻ nhận lại tối thiểu số dư.
    refunded >= target.balance,
    // Chính chủ thẻ ký hủy.
    list.has(transaction.extra_signatories, holder),
    // Burn đúng cặp token của thành viên này.
    quantity_of(transaction.mint, own_hash, reference_name) == -1,
    quantity_of(transaction.mint, own_hash, user_name) == -1,
    // Validator mất reference token của thành viên, giữ nguyên token khác.
    merge(
      without_lovelace(vault_output.value),
      from_asset(own_hash, reference_name, 1),
    ) == without_lovelace(own_input.output.value),
  }
}

// Cộng lovelace của mọi output gửi tới credential khóa xác minh cho trước.
fn lovelace_to_credential(
  outputs: List<Output>,
  recipient: VerificationKeyHash,
) -> Int {
  when outputs is {
    [] -> 0
    [output, ..rest] ->
      if output.address.payment_credential == VerificationKey(recipient) {
        lovelace_of(output.value)
      } else {
        0
      } + lovelace_to_credential(rest, recipient)
  }
}
