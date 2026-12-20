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
// Import các kiểu datum/redeemer của pool.
use common/types.{
  BurnPair, Cancel, Charge, Initialize, Member, MintPair, PoolMintRedeemer,
  PoolRedeemer, PoolState, Subscribe, TopUp, pool_nft_name,
}

// Pooled state machine: toàn bộ thành viên nằm trong MỘT UTxO trạng thái.
// - Batch charge chỉ cần một input, một output và một lần chạy script cho N
//   thành viên (không cần withdraw-zero vì không có N vault độc lập để
//   double-satisfy).
// - Đổi lại, mọi thao tác (subscribe/topup/charge/cancel) phải serialize qua
//   cùng một UTxO: trade-off ngược với thiết kế sharded per-vault.
// Script này vừa là địa chỉ spend vừa là mint policy của cặp CIP-68 và pool
// NFT (một script hash dùng cho cả hai mục đích), nên không có vòng phụ thuộc
// hash giữa policy và địa chỉ.
validator pool(
  // Seed UTxO one-shot: pool chỉ được khởi tạo một lần.
  seed: OutputReference,
  // Provider nhận phí và ký giao dịch thu phí.
  provider: VerificationKeyHash,
  // Phí gốc mỗi chu kỳ.
  base_fee: Int,
  // Độ dài chu kỳ thanh toán (ms).
  cycle_milliseconds: Int,
  // ADA tối thiểu luôn giữ trong pool (min-UTxO + đệm).
  reserve: Int,
) {
  // Nhánh mint: khởi tạo pool, mint/burn cặp CIP-68.
  mint(
    redeemer: PoolMintRedeemer,
    policy_id: PolicyId,
    transaction: Transaction,
  ) {
    // Danh sách token của chính policy này trong transaction.
    let minted = tokens(transaction.mint, policy_id) |> dict.to_pairs
    when redeemer is {
      // Khởi tạo pool một lần duy nhất bằng seed UTxO.
      Initialize -> {
        let own_address = address.from_script(policy_id)
        let pool_outputs = list.filter(
          transaction.outputs,
          fn(output) {
            output.address == own_address && quantity_of(
              output.value,
              policy_id,
              pool_nft_name,
            ) == 1
          },
        )
        expect [pool_output] = pool_outputs
        expect InlineDatum(pool_data) = pool_output.datum
        expect PoolState { next_id, members } = pool_data
        and {
          // Mint đúng một pool NFT.
          minted == [Pair(pool_nft_name, 1)],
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
          // Output giữ đủ ADA dự phòng và chỉ chứa ADA + pool NFT.
          lovelace_of(pool_output.value) >= reserve,
          without_lovelace(pool_output.value) == from_asset(
            policy_id,
            pool_nft_name,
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

  // Nhánh spend: mọi thao tác trên pool UTxO.
  spend(
    datum_opt: Option<Data>,
    redeemer: PoolRedeemer,
    output_reference: OutputReference,
    transaction: Transaction,
  ) {
    // Pool UTxO bắt buộc có datum.
    expect Some(datum_data) = datum_opt
    // Tìm input đang bị tiêu.
    expect Some(own_input) = find_input(transaction.inputs, output_reference)
    // Credential của script chính là mint policy của pool NFT và member token.
    expect Script(own_hash) = own_input.output.address.payment_credential
    // Input phải thật sự giữ pool NFT (không phải UTxO rác gửi tới địa chỉ).
    expect quantity_of(own_input.output.value, own_hash, pool_nft_name) == 1
    // Giải mã trạng thái hiện tại.
    expect state: PoolState = datum_data
    // Chỉ được có đúng một pool UTxO được tiêu và một pool UTxO tiếp tục,
    // nhận diện bằng pool NFT duy nhất.
    let pool_inputs = list.filter(
      transaction.inputs,
      fn(input) {
        quantity_of(input.output.value, own_hash, pool_nft_name) == 1
      },
    )
    expect [_] = pool_inputs
    let pool_outputs = list.filter(
      transaction.outputs,
      fn(output) { quantity_of(output.value, own_hash, pool_nft_name) == 1 },
    )
    expect [pool_output] = pool_outputs
    // Đọc trạng thái kế tiếp.
    expect InlineDatum(output_data) = pool_output.datum
    expect output_state: PoolState = output_data

    // Phân loại thao tác.
    when redeemer is {
      Subscribe { owner } ->
        valid_subscribe(
          own_input,
          pool_output,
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
          pool_output,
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
          pool_output,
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
          pool_output,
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
  pool_output: Output,
  state: PoolState,
  output_state: PoolState,
  owner: VerificationKeyHash,
  own_hash: PolicyId,
  transaction: Transaction,
  provider: VerificationKeyHash,
  base_fee: Int,
  cycle_milliseconds: Int,
  reserve: Int,
) -> Bool {
  let PoolState { next_id, members } = state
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
  // Phần nạp thêm vào pool chính là số dư của thành viên.
  let deposit = lovelace_of(pool_output.value) - lovelace_of(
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
    output_state == PoolState {
      next_id: next_id + 1,
      members: list.concat(members, [new_member]),
    },
    window_ok,
    deposit > 0,
    lovelace_of(pool_output.value) >= reserve,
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
    // Pool giữ nguyên token cũ + reference token mới.
    merge(
      without_lovelace(own_input.output.value),
      from_asset(own_hash, reference_name, 1),
    ) == without_lovelace(pool_output.value),
  }
}

// Thu phí một hoặc nhiều thành viên trong cùng một lần chạy script.
fn valid_charge(
  own_input: Input,
  pool_output: Output,
  state: PoolState,
  output_state: PoolState,
  member_ids: List<Int>,
  own_hash: PolicyId,
  transaction: Transaction,
  provider: VerificationKeyHash,
  base_fee: Int,
  cycle_milliseconds: Int,
  reserve: Int,
) -> Bool {
  let PoolState { next_id, members } = state
  expect Finite(lower) = transaction.validity_range.lower_bound.bound_type
  expect Finite(upper) = transaction.validity_range.upper_bound.bound_type
  let window_ok = rules.valid_window(
    lower,
    transaction.validity_range.lower_bound.is_inclusive,
    upper,
    transaction.validity_range.upper_bound.is_inclusive,
  )
  // Cập nhật các thành viên cần thu trong một lượt O(số member + số id).
  let (charged_members, total_fee, charge_ok) = charge_members(
    members,
    member_ids,
    lower,
    upper,
    base_fee,
    cycle_milliseconds,
    0,
    True,
  )
  let input_ada = lovelace_of(own_input.output.value)
  let output_ada = lovelace_of(pool_output.value)
  let provider_paid = lovelace_to_credential(transaction.outputs, provider)
  and {
    // Trạng thái kế tiếp chỉ khác ở các member được thu.
    output_state == PoolState { next_id, members: charged_members },
    charge_ok,
    strictly_increasing(member_ids),
    list.length(member_ids) > 0,
    window_ok,
    // Pool chi đúng tổng phí cho các thành viên được thu.
    output_ada == input_ada - total_fee,
    output_ada >= reserve,
    // Không đụng tới token (kể cả pool NFT và member reference tokens).
    without_lovelace(pool_output.value) == without_lovelace(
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

// Duyệt members một lần, thu đúng các id trong danh sách (đã sắp tăng dần).
fn charge_members(
  members: List<Member>,
  ids: List<Int>,
  lower: Int,
  upper: Int,
  base_fee: Int,
  cycle_milliseconds: Int,
  total_fee: Int,
  ok: Bool,
) -> (List<Member>, Int, Bool) {
  when members is {
    // Hết member: chỉ hợp lệ khi không còn id nào chưa khớp.
    [] -> ([], total_fee, ok && list.length(ids) == 0)
    [member, ..rest] ->
      when ids is {
        // Không còn id cần thu: giữ nguyên phần còn lại, không duyệt thêm.
        [] -> (members, total_fee, ok)
        [id, ..remaining_ids] ->
          if id == member.id {
            // Thu phí thành viên này.
            let fee = rules.fee_for_cycle(base_fee, member.paid_cycles)
            let charged = Member {
              id: member.id,
              owner: member.owner,
              balance: member.balance - fee,
              paid_cycles: member.paid_cycles + 1,
              next_charge_at: upper + cycle_milliseconds,
            }
            let (tail, fee_sum, tail_ok) = charge_members(
              rest,
              remaining_ids,
              lower,
              upper,
              base_fee,
              cycle_milliseconds,
              total_fee + fee,
              ok,
            )
            (
              [charged, ..tail],
              fee_sum,
              tail_ok && lower >= member.next_charge_at && member.balance - fee >= 0,
            )
          } else if id < member.id {
            // id không tồn tại (members tăng dần theo id).
            ([], total_fee, False)
          } else {
            // Member này không bị thu, giữ nguyên.
            let (tail, fee_sum, tail_ok) = charge_members(
              rest,
              ids,
              lower,
              upper,
              base_fee,
              cycle_milliseconds,
              total_fee,
              ok,
            )
            ([member, ..tail], fee_sum, tail_ok)
          }
      }
  }
}

// Nạp thêm ADA cho một thành viên: số ADA vào pool chính là phần tăng số dư.
fn valid_top_up(
  own_input: Input,
  pool_output: Output,
  state: PoolState,
  output_state: PoolState,
  member_id: Int,
  own_hash: PolicyId,
  transaction: Transaction,
  reserve: Int,
) -> Bool {
  let PoolState { next_id, members } = state
  // Thành viên phải tồn tại.
  expect Some(target) = list.find(members, fn(m) { m.id == member_id })
  let delta = lovelace_of(pool_output.value) - lovelace_of(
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
    output_state == PoolState { next_id, members: expected_members },
    // Chỉ nạp thêm, không rút bớt.
    delta > 0,
    lovelace_of(pool_output.value) >= reserve,
    // Không đổi token và không mint/burn.
    without_lovelace(pool_output.value) == without_lovelace(
      own_input.output.value,
    ),
    list.length(tokens(transaction.mint, own_hash) |> dict.to_pairs) == 0,
    // Thành viên đích có số dư mới dương.
    target.balance + delta > 0,
  }
}

// Hủy thành viên: xóa khỏi state, hoàn tiền cho owner, burn cặp CIP-68.
fn valid_cancel(
  own_input: Input,
  pool_output: Output,
  state: PoolState,
  output_state: PoolState,
  member_id: Int,
  own_hash: PolicyId,
  transaction: Transaction,
  reserve: Int,
) -> Bool {
  let PoolState { next_id, members } = state
  // Thành viên phải tồn tại.
  expect Some(target) = list.find(members, fn(m) { m.id == member_id })
  let reference_name = rules.reference_name(member_id)
  let user_name = rules.user_name(member_id)
  // Tổng ADA gửi về owner (gồm cả change về cùng địa chỉ).
  let refunded = lovelace_to_credential(transaction.outputs, target.owner)
  and {
    // Xóa đúng thành viên khỏi danh sách.
    output_state == PoolState {
      next_id,
      members: list.filter(members, fn(m) { m.id != member_id }),
    },
    // Pool chỉ mất đúng số dư của thành viên.
    lovelace_of(pool_output.value) == lovelace_of(own_input.output.value) - target.balance,
    lovelace_of(pool_output.value) >= reserve,
    // Owner nhận lại tối thiểu số dư.
    refunded >= target.balance,
    // Owner ký hủy.
    list.has(transaction.extra_signatories, target.owner),
    // Burn đúng cặp token của thành viên này.
    quantity_of(transaction.mint, own_hash, reference_name) == -1,
    quantity_of(transaction.mint, own_hash, user_name) == -1,
    // Pool mất reference token của thành viên, giữ nguyên token khác.
    merge(
      without_lovelace(pool_output.value),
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
