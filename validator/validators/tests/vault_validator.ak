// Import khóa xác minh cho chữ ký owner/provider.
use aiken/crypto.{VerificationKeyHash}
// Import interval để chỉnh cận trên exclusive như transaction thật.
use aiken/interval.{Finite, Interval, IntervalBound}
// Import địa chỉ script và verification key.
use cardano/address.{Address}
// Import các hàm tạo và gộp asset.
use cardano/assets.{PolicyId, Value, from_asset, from_lovelace, merge}
// Import tham chiếu output và transaction.
use cardano/transaction.{OutputReference, Transaction}
// Import quy tắc dùng chung.
use common/rules
// Import các kiểu của validator.
use common/types.{
  BurnPair, Cancel, Charge, Initialize, Member, MintPair, Subscribe, TopUp,
  VaultMintRedeemer, VaultRedeemer, VaultState, vault_nft_name,
}
// Import các hàm mocktail để xây transaction test.
use mocktail.{
  complete, invalid_before, invalid_hereafter, mint, mock_policy_id,
  mock_pub_key_hash, mock_utxo_ref, mocktail_tx, required_signer_hash, tx_in,
  tx_in_inline_datum, tx_out, tx_out_inline_datum,
}
// Import validator validator đang được kiểm thử.
use vault_validator as validator_script

// Tham số dùng trong test.
const base_fee = 10_000_000

const cycle_ms = 600_000

const reserve = 2_000_000

const lower_time = 600_000

const upper_time = 660_000

// Provider (ký các giao dịch thu phí).
fn provider_key() -> VerificationKeyHash {
  mock_pub_key_hash(1)
}

// Seed UTxO one-shot.
fn seed_ref() -> OutputReference {
  mock_utxo_ref(9, 0)
}

// Chủ sở hữu thành viên.
fn owner_key() -> VerificationKeyHash {
  mock_pub_key_hash(7)
}

// Policy của validator (chính là script hash vì một script làm cả hai vai trò).
fn validator_policy() -> PolicyId {
  mock_policy_id(0)
}

// Địa chỉ validator.
fn validator_address() -> Address {
  address.from_script(validator_policy())
}

// Địa chỉ provider.
fn provider_address() -> Address {
  address.from_verification_key(provider_key())
}

// Thành viên mẫu: 14 ADA, đã trả 1 kỳ, đến hạn tại lower_time.
fn member(id: Int) -> Member {
  Member {
    id,
    owner: owner_key(),
    balance: 14_000_000,
    paid_cycles: 1,
    next_charge_at: lower_time,
  }
}

// Giá trị validator: ADA + validator NFT + (tuỳ chọn) reference token.
fn vault_value(ada: Int, reference_name: Option<ByteArray>) -> Value {
  let base = merge(
    from_lovelace(ada),
    from_asset(validator_policy(), vault_nft_name, 1),
  )
  when reference_name is {
    Some(name) -> merge(base, from_asset(validator_policy(), name, 1))
    None -> base
  }
}

// Đặt cận trên exclusive như transaction thật.
fn with_exclusive_upper(tx: Transaction, upper: Int) -> Transaction {
  Transaction {
    ..tx,
    validity_range: Interval {
      lower_bound: tx.validity_range.lower_bound,
      upper_bound: IntervalBound {
        bound_type: Finite(upper),
        is_inclusive: False,
      },
    },
  }
}

// Transaction khởi tạo validator.
fn init_tx(
  policy_id: PolicyId,
  spent_seed: OutputReference,
  signed: Bool,
) -> Transaction {
  mocktail_tx()
    |> tx_in(
        True,
        spent_seed.transaction_id,
        spent_seed.output_index,
        from_lovelace(5_000_000),
        address.from_verification_key(mock_pub_key_hash(1)),
      )
    |> mint(True, 1, policy_id, vault_nft_name)
    |> tx_out(
        True,
        address.from_script(policy_id),
        merge(from_lovelace(reserve), from_asset(policy_id, vault_nft_name, 1)),
      )
    |> tx_out_inline_datum(True, VaultState { next_id: 1, members: [] })
    |> required_signer_hash(signed, mock_pub_key_hash(1))
    |> complete()
}

// Chạy entrypoint mint.
fn run_mint(
  redeemer: VaultMintRedeemer,
  policy_id: PolicyId,
  tx: Transaction,
) -> Bool {
  validator_script.vault_validator.mint(
    seed_ref(),
    provider_key(),
    base_fee,
    cycle_ms,
    reserve,
    redeemer,
    policy_id,
    tx,
  )
}

// Chạy entrypoint spend trên validator input tại mock_utxo_ref(1, 0).
fn run_spend(
  state_in: VaultState,
  redeemer: VaultRedeemer,
  tx: Transaction,
) -> Bool {
  // Datum truyền vào validator ở dạng Data thô như transaction thật.
  let state_data: Data = state_in
  validator_script.vault_validator.spend(
    seed_ref(),
    provider_key(),
    base_fee,
    cycle_ms,
    reserve,
    Some(state_data),
    redeemer,
    mock_utxo_ref(1, 0),
    tx,
  )
}

// Transaction subscribe: validator input rỗng + member mới id 1.
fn subscribe_tx(
  policy_id: PolicyId,
  input_ada: Int,
  output_ada: Int,
  provider_paid: Int,
  owner_signed: Bool,
  mint_pair: Bool,
) -> Transaction {
  let user_name = rules.user_name(1)
  let reference_name = rules.reference_name(1)
  let owner_address = address.from_verification_key(owner_key())
  mocktail_tx()
    |> tx_in(
        True,
        mock_utxo_ref(1, 0).transaction_id,
        mock_utxo_ref(1, 0).output_index,
        vault_value(input_ada, None),
        validator_address(),
      )
    |> tx_in_inline_datum(True, VaultState { next_id: 1, members: [] })
    |> invalid_before(True, lower_time)
    |> invalid_hereafter(True, upper_time)
    |> mint(mint_pair, 1, policy_id, reference_name)
    |> mint(mint_pair, 1, policy_id, user_name)
    |> tx_out(
        True,
        validator_address(),
        vault_value(output_ada, Some(reference_name)),
      )
    |> tx_out_inline_datum(
        True,
        VaultState {
          next_id: 2,
          members: [
            Member {
              id: 1,
              owner: owner_key(),
              balance: output_ada - input_ada,
              paid_cycles: 1,
              next_charge_at: rules.next_due_time(upper_time, cycle_ms),
            },
          ],
        },
      )
    |> tx_out(
        True,
        owner_address,
        merge(from_lovelace(1_500_000), from_asset(policy_id, user_name, 1)),
      )
    |> tx_out(True, provider_address(), from_lovelace(provider_paid))
    |> required_signer_hash(owner_signed, owner_key())
    |> complete()
    |> with_exclusive_upper(upper_time)
}

// Transaction charge cho danh sách member.
fn charge_tx(
  members_in: List<Member>,
  members_out: List<Member>,
  ids: List<Int>,
  input_ada: Int,
  output_ada: Int,
  provider_paid: Int,
  lower: Int,
  upper: Int,
  provider_signed: Bool,
  extra_mint: Bool,
) -> Transaction {
  // Reference token của member đầu tiên (giữ trong validator).
  let first_name = rules.reference_name(
    when members_in is {
      [first, ..] -> first.id
      [] -> 1
    },
  )
  let next_id = when members_in is {
    [first, ..] -> first.id + 1
    [] -> 1
  }
  mocktail_tx()
    |> tx_in(
        True,
        mock_utxo_ref(1, 0).transaction_id,
        mock_utxo_ref(1, 0).output_index,
        vault_value(input_ada, Some(first_name)),
        validator_address(),
      )
    |> tx_in_inline_datum(True, VaultState { next_id, members: members_in })
    |> invalid_before(True, lower)
    |> invalid_hereafter(True, upper)
    |> mint(extra_mint, 1, validator_policy(), #"00")
    |> tx_out(
        True,
        validator_address(),
        vault_value(output_ada, Some(first_name)),
      )
    |> tx_out_inline_datum(True, VaultState { next_id, members: members_out })
    |> tx_out(True, provider_address(), from_lovelace(provider_paid))
    |> required_signer_hash(provider_signed, provider_key())
    |> complete()
    |> with_exclusive_upper(upper)
}

// Transaction top-up: tăng ADA của validator, giữ nguyên token.
fn topup_tx(
  member_in: Member,
  member_out: Member,
  input_ada: Int,
  output_ada: Int,
) -> Transaction {
  let reference_name = rules.reference_name(member_in.id)
  mocktail_tx()
    |> tx_in(
        True,
        mock_utxo_ref(1, 0).transaction_id,
        mock_utxo_ref(1, 0).output_index,
        vault_value(input_ada, Some(reference_name)),
        validator_address(),
      )
    |> tx_in_inline_datum(True, VaultState { next_id: 2, members: [member_in] })
    |> tx_out(
        True,
        validator_address(),
        vault_value(output_ada, Some(reference_name)),
      )
    |> tx_out_inline_datum(
        True,
        VaultState { next_id: 2, members: [member_out] },
      )
    |> complete()
}

// Transaction cancel: xóa member, hoàn tiền cho ví giữ thẻ 222, burn cặp.
// `holder` là ví đang giữ thẻ 222; `token_member` cho phép giả thẻ của member khác.
fn cancel_tx(
  member_in: Member,
  holder: VerificationKeyHash,
  token_member: Int,
  input_ada: Int,
  output_ada: Int,
  refund_ada: Int,
  owner_signed: Bool,
  burn_pair: Bool,
) -> Transaction {
  let reference_name = rules.reference_name(member_in.id)
  let user_name = rules.user_name(member_in.id)
  let token_name = rules.user_name(token_member)
  mocktail_tx()
    |> tx_in(
        True,
        mock_utxo_ref(1, 0).transaction_id,
        mock_utxo_ref(1, 0).output_index,
        vault_value(input_ada, Some(reference_name)),
        validator_address(),
      )
    |> tx_in_inline_datum(True, VaultState { next_id: 2, members: [member_in] })
    |> tx_in(
        True,
        mock_utxo_ref(2, 0).transaction_id,
        mock_utxo_ref(2, 0).output_index,
        merge(
          from_lovelace(1_500_000),
          from_asset(validator_policy(), token_name, 1),
        ),
        address.from_verification_key(holder),
      )
    |> mint(burn_pair, -1, validator_policy(), reference_name)
    |> mint(burn_pair, -1, validator_policy(), user_name)
    |> tx_out(True, validator_address(), vault_value(output_ada, None))
    |> tx_out_inline_datum(True, VaultState { next_id: 2, members: [] })
    |> tx_out(
        True,
        address.from_verification_key(holder),
        from_lovelace(refund_ada),
      )
    |> required_signer_hash(owner_signed, holder)
    |> complete()
}

// ===== Initialize =====

test initialize_accepts_seed_and_provider_signature() {
  let policy_id = validator_policy()
  run_mint(Initialize, policy_id, init_tx(policy_id, seed_ref(), True))
}

test initialize_rejects_unspent_seed() {
  let policy_id = validator_policy()
  !run_mint(
    Initialize,
    policy_id,
    init_tx(policy_id, mock_utxo_ref(8, 0), True),
  )
}

test initialize_rejects_missing_provider_signature() {
  let policy_id = validator_policy()
  !run_mint(Initialize, policy_id, init_tx(policy_id, seed_ref(), False))
}

// ===== Mint / burn pair shape =====

fn pair_tx(quantity: Int, reference: ByteArray, user: ByteArray) -> Transaction {
  mocktail_tx()
    |> mint(True, quantity, validator_policy(), reference)
    |> mint(True, quantity, validator_policy(), user)
    |> complete()
}

test mint_pair_accepts_matching_cip68_pair() {
  run_mint(
    MintPair,
    validator_policy(),
    pair_tx(1, rules.reference_name(3), rules.user_name(3)),
  )
}

test mint_pair_rejects_mismatched_pair() {
  !run_mint(
    MintPair,
    validator_policy(),
    pair_tx(1, rules.reference_name(3), rules.user_name(4)),
  )
}

test burn_pair_accepts_matching_cip68_pair() {
  run_mint(
    BurnPair,
    validator_policy(),
    pair_tx(-1, rules.reference_name(3), rules.user_name(3)),
  )
}

test burn_pair_rejects_mint() {
  !run_mint(
    BurnPair,
    validator_policy(),
    pair_tx(1, rules.reference_name(3), rules.user_name(3)),
  )
}

// ===== Subscribe =====

test subscribe_accepts_valid_registration() {
  let policy_id = validator_policy()
  run_spend(
    VaultState { next_id: 1, members: [] },
    Subscribe { owner: owner_key() },
    subscribe_tx(policy_id, 10_000_000, 20_000_000, base_fee, True, True),
  )
}

test subscribe_rejects_missing_owner_token_output() {
  let policy_id = validator_policy()
  // Mint cặp nhưng không gửi user token cho owner.
  let tx = mocktail_tx()
    |> tx_in(
        True,
        mock_utxo_ref(1, 0).transaction_id,
        mock_utxo_ref(1, 0).output_index,
        vault_value(10_000_000, None),
        validator_address(),
      )
    |> tx_in_inline_datum(True, VaultState { next_id: 1, members: [] })
    |> invalid_before(True, lower_time)
    |> invalid_hereafter(True, upper_time)
    |> mint(True, 1, policy_id, rules.reference_name(1))
    |> mint(True, 1, policy_id, rules.user_name(1))
    |> tx_out(
        True,
        validator_address(),
        vault_value(20_000_000, Some(rules.reference_name(1))),
      )
    |> tx_out_inline_datum(
        True,
        VaultState {
          next_id: 2,
          members: [
            Member {
              id: 1,
              owner: owner_key(),
              balance: 10_000_000,
              paid_cycles: 1,
              next_charge_at: rules.next_due_time(upper_time, cycle_ms),
            },
          ],
        },
      )
    |> tx_out(True, provider_address(), from_lovelace(base_fee))
    |> required_signer_hash(True, owner_key())
    |> complete()
    |> with_exclusive_upper(upper_time)
  !run_spend(
    VaultState { next_id: 1, members: [] },
    Subscribe { owner: owner_key() },
    tx,
  )
}

test subscribe_rejects_underpaid_provider() {
  let policy_id = validator_policy()
  !run_spend(
    VaultState { next_id: 1, members: [] },
    Subscribe { owner: owner_key() },
    subscribe_tx(policy_id, 10_000_000, 20_000_000, base_fee - 1, True, True),
  )
}

test subscribe_rejects_missing_owner_signature() {
  let policy_id = validator_policy()
  !run_spend(
    VaultState { next_id: 1, members: [] },
    Subscribe { owner: owner_key() },
    subscribe_tx(policy_id, 10_000_000, 20_000_000, base_fee, False, True),
  )
}

// ===== Charge =====

// Trạng thái sau khi thu member mẫu đúng 1 kỳ.
fn charged_member(id: Int, upper: Int) -> Member {
  let m = member(id)
  Member {
    ..m,
    balance: m.balance - rules.fee_for_cycle(base_fee, m.paid_cycles),
    paid_cycles: m.paid_cycles + 1,
    next_charge_at: upper + cycle_ms,
  }
}

test charge_accepts_single_member() {
  run_spend(
    VaultState { next_id: 2, members: [member(1)] },
    Charge { member_ids: [1] },
    charge_tx(
      [member(1)],
      [charged_member(1, upper_time)],
      [1],
      20_000_000,
      10_000_000,
      10_000_000,
      lower_time,
      upper_time,
      True,
      False,
    ),
  )
}

test charge_accepts_two_members_in_one_script_run() {
  let first = member(1)
  let second = Member { ..member(2), paid_cycles: 2 }
  let first_out = charged_member(1, upper_time)
  let second_out = Member {
    ..second,
    balance: second.balance - rules.fee_for_cycle(base_fee, second.paid_cycles),
    paid_cycles: 3,
    next_charge_at: upper_time + cycle_ms,
  }
  run_spend(
    VaultState { next_id: 2, members: [first, second] },
    Charge { member_ids: [1, 2] },
    charge_tx(
      [first, second],
      [first_out, second_out],
      [1, 2],
      40_000_000,
      21_000_000,
      19_000_000,
      lower_time,
      upper_time,
      True,
      False,
    ),
  )
}

test charge_rejects_early_charge() {
  !run_spend(
    VaultState { next_id: 2, members: [member(1)] },
    Charge { member_ids: [1] },
    charge_tx(
      [member(1)],
      [charged_member(1, upper_time)],
      [1],
      20_000_000,
      10_000_000,
      10_000_000,
      lower_time - 1,
      upper_time,
      True,
      False,
    ),
  )
}

test charge_rejects_underpaid_provider() {
  !run_spend(
    VaultState { next_id: 2, members: [member(1)] },
    Charge { member_ids: [1] },
    charge_tx(
      [member(1)],
      [charged_member(1, upper_time)],
      [1],
      20_000_000,
      10_000_000,
      9_999_999,
      lower_time,
      upper_time,
      True,
      False,
    ),
  )
}

test charge_rejects_tampered_continuing_datum() {
  let tampered = Member {
    ..charged_member(1, upper_time),
    next_charge_at: upper_time + 1,
  }
  !run_spend(
    VaultState { next_id: 2, members: [member(1)] },
    Charge { member_ids: [1] },
    charge_tx(
      [member(1)],
      [tampered],
      [1],
      20_000_000,
      10_000_000,
      10_000_000,
      lower_time,
      upper_time,
      True,
      False,
    ),
  )
}

test charge_rejects_duplicate_member_id() {
  !run_spend(
    VaultState { next_id: 2, members: [member(1)] },
    Charge { member_ids: [1, 1] },
    charge_tx(
      [member(1)],
      [charged_member(1, upper_time)],
      [1, 1],
      20_000_000,
      10_000_000,
      20_000_000,
      lower_time,
      upper_time,
      True,
      False,
    ),
  )
}

test charge_rejects_missing_provider_signature() {
  !run_spend(
    VaultState { next_id: 2, members: [member(1)] },
    Charge { member_ids: [1] },
    charge_tx(
      [member(1)],
      [charged_member(1, upper_time)],
      [1],
      20_000_000,
      10_000_000,
      10_000_000,
      lower_time,
      upper_time,
      False,
      False,
    ),
  )
}

test charge_rejects_mint_during_batch() {
  !run_spend(
    VaultState { next_id: 2, members: [member(1)] },
    Charge { member_ids: [1] },
    charge_tx(
      [member(1)],
      [charged_member(1, upper_time)],
      [1],
      20_000_000,
      10_000_000,
      10_000_000,
      lower_time,
      upper_time,
      True,
      True,
    ),
  )
}

// ===== TopUp =====

test topup_accepts_increase() {
  let m = member(1)
  run_spend(
    VaultState { next_id: 2, members: [m] },
    TopUp { member_id: 1 },
    topup_tx(
      m,
      Member { ..m, balance: m.balance + 5_000_000 },
      20_000_000,
      25_000_000,
    ),
  )
}

test topup_rejects_no_increase() {
  let m = member(1)
  !run_spend(
    VaultState { next_id: 2, members: [m] },
    TopUp { member_id: 1 },
    topup_tx(m, m, 20_000_000, 20_000_000),
  )
}

test topup_rejects_balance_without_ada() {
  let m = member(1)
  // Datum tăng số dư nhưng validator không nhận thêm ADA.
  !run_spend(
    VaultState { next_id: 2, members: [m] },
    TopUp { member_id: 1 },
    topup_tx(
      m,
      Member { ..m, balance: m.balance + 5_000_000 },
      20_000_000,
      20_000_000,
    ),
  )
}

// ===== Cancel =====

test cancel_accepts_owner_signature_and_burn() {
  let m = member(1)
  run_spend(
    VaultState { next_id: 2, members: [m] },
    Cancel { member_id: 1 },
    cancel_tx(m, m.owner, 1, 20_000_000, 6_000_000, m.balance, True, True),
  )
}

test cancel_accepts_when_holder_differs_from_datum_owner() {
  let m = member(1)
  // Thẻ 222 đã được chuyển cho ví khác: ví đó ký và nhận hoàn tiền.
  let holder = mock_pub_key_hash(9)
  run_spend(
    VaultState { next_id: 2, members: [m] },
    Cancel { member_id: 1 },
    cancel_tx(m, holder, 1, 20_000_000, 6_000_000, m.balance, True, True),
  )
}

test cancel_rejects_missing_owner_signature() {
  let m = member(1)
  !run_spend(
    VaultState { next_id: 2, members: [m] },
    Cancel { member_id: 1 },
    cancel_tx(m, m.owner, 1, 20_000_000, 6_000_000, m.balance, False, True),
  )
}

test cancel_rejects_missing_burn() {
  let m = member(1)
  !run_spend(
    VaultState { next_id: 2, members: [m] },
    Cancel { member_id: 1 },
    cancel_tx(m, m.owner, 1, 20_000_000, 6_000_000, m.balance, True, False),
  )
}

test cancel_rejects_insufficient_refund() {
  let m = member(1)
  !run_spend(
    VaultState { next_id: 2, members: [m] },
    Cancel { member_id: 1 },
    cancel_tx(m, m.owner, 1, 20_000_000, 6_000_000, m.balance - 1, True, True),
  )
}

test cancel_rejects_fake_user_token_of_another_member() fail {
  let m = member(1)
  // Input chỉ có thẻ 222 của member 8, không phải của member 1.
  let result = run_spend(
    VaultState { next_id: 2, members: [m] },
    Cancel { member_id: 1 },
    cancel_tx(m, m.owner, 8, 20_000_000, 6_000_000, m.balance, True, True),
  )
  if result {
    fail @"fake user token was accepted"
  } else {
    True
  }
}

test charge_rejects_underpaid_silver_fee() {
  // Member đã trả 2 kỳ: phí kỳ tới là 9 ADA, trả 8 ADA phải bị từ chối.
  let m = Member { ..member(1), paid_cycles: 2 }
  let next = Member {
    ..m,
    balance: m.balance - rules.fee_for_cycle(base_fee, 2),
    paid_cycles: 3,
    next_charge_at: upper_time + cycle_ms,
  }
  !run_spend(
    VaultState { next_id: 2, members: [m] },
    Charge { member_ids: [1] },
    charge_tx(
      [m],
      [next],
      [1],
      20_000_000,
      11_000_000,
      8_000_000,
      lower_time,
      upper_time,
      True,
      False,
    ),
  )
}
