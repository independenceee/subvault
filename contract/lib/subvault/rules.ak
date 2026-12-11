// Import danh sách để tìm, lọc và ghép các phần tử metadata.
use aiken/collection/list
// Import các hàm tạo tên CIP68.
use subvault/cip68
// Import kiểu datum CIP68.
use subvault/types.{CIP68}
// Import tham chiếu UTxO để lưu seed registry.
use cardano/transaction.{OutputReference}

// Thời lượng một chu kỳ thanh toán tính bằng mili giây.
pub const cycle_milliseconds = 600_000
// Khoảng thời gian hợp lệ tối đa của transaction thu phí.
pub const maximum_validity_window = 120_000
// Phí cho chu kỳ đầu tiên hoặc chu kỳ trong mức Bronze.
pub const base_fee_lovelace = 10_000_000
// Phí cho chu kỳ trong mức Silver.
pub const silver_fee_lovelace = 9_000_000
// Phí cho chu kỳ trong mức Gold.
pub const gold_fee_lovelace = 8_000_000
// Số ADA tối thiểu mà vault thành viên phải giữ lại.
pub const minimum_vault_lovelace = 2_000_000

// Khóa metadata xác định loại datum.
const kind_key = #"6b696e64"
// Giá trị metadata biểu thị datum thành viên.
const member_kind = #"6d656d626572"
// Khóa metadata lưu ID thành viên.
const id_key = #"6d656d6265725f6964"
// Khóa metadata lưu số chu kỳ đã thanh toán.
const cycles_key = #"706169645f6379636c6573"
// Khóa metadata lưu thời điểm thu phí kế tiếp.
const next_charge_key = #"6e6578745f6368617267655f6174"
// Khóa metadata lưu cấp thành viên.
const tier_key = #"74696572"
// Khóa metadata lưu phần trăm giảm giá.
const discount_key = #"646973636f756e745f70657263656e74"
// Khóa metadata lưu owner của thành viên.
const owner_key = #"6f776e6572"
// Khóa metadata lưu tên thành viên.
const name_key = #"6e616d65"
// Khóa metadata lưu hình ảnh thành viên.
const image_key = #"696d616765"
// Giá trị metadata biểu thị datum registry.
const registry_kind = #"7265676973747279"
// Khóa metadata lưu ID thành viên kế tiếp.
const next_id_key = #"6e6578745f6964"

// Tính phí của chu kỳ kế tiếp dựa trên số chu kỳ đã trả.
pub fn fee_for_next_cycle(paid_cycles: Int) -> Int {
  // Xác định số thứ tự của chu kỳ kế tiếp.
  let next_cycle = paid_cycles + 1
  // Hai chu kỳ đầu dùng mức phí cơ bản.
  if next_cycle <= 2 {
    base_fee_lovelace
  // Chu kỳ 3 đến 5 dùng mức phí Silver.
  } else if next_cycle <= 5 {
    silver_fee_lovelace
  // Từ chu kỳ 6 trở đi dùng mức phí Gold.
  } else {
    gold_fee_lovelace
  }
}

// Xác định cấp thành viên theo số chu kỳ đã thanh toán.
pub fn tier_for_cycles(paid_cycles: Int) -> ByteArray {
  // Từ chu kỳ 6 trở đi cấp Gold.
  if paid_cycles >= 6 {
    #"476f6c64"
  // Từ chu kỳ 3 đến 5 cấp Silver.
  } else if paid_cycles >= 3 {
    #"53696c766572"
  // Hai chu kỳ đầu cấp Bronze.
  } else {
    #"42726f6e7a65"
  }
}

// Tính phần trăm giảm giá theo cấp thành viên.
pub fn discount_for_cycles(paid_cycles: Int) -> Int {
  // Cấp Gold được giảm 20%.
  if paid_cycles >= 6 {
    20
  // Cấp Silver được giảm 10%.
  } else if paid_cycles >= 3 {
    10
  // Cấp Bronze không được giảm giá.
  } else {
    0
  }
}

// Kiểm tra khoảng thời gian transaction thu phí hợp lệ.
pub fn valid_time_window(lower: Int, upper: Int, not_before: Int) -> Bool {
  // Lower không được trước thời điểm đến hạn, upper phải sau lower và đủ ngắn.
  and {
    lower >= not_before,
    upper > lower,
    upper - lower <= maximum_validity_window,
  }
}

// Tính thời điểm thu phí kế tiếp từ cuối khoảng validity.
pub fn next_due_time(upper: Int) -> Int {
  // Cộng một chu kỳ vào thời điểm kết thúc hiện tại.
  upper + cycle_milliseconds
}

// Lấy giá trị metadata theo khóa đã chỉ định.
pub fn metadata_value(metadata: CIP68, key: ByteArray) -> Data {
  // Chuyển khóa bytearray sang kiểu Data để so sánh trong metadata.
  let data_key: Data = key
  // Tìm cặp metadata có khóa trùng khớp và lấy giá trị.
  expect Some(Pair(_, value)) =
    metadata.metadata
      |> list.find(fn(Pair(item_key, _)) { item_key == data_key })
  // Trả về giá trị tìm được.
  value
}

// Lấy giá trị metadata dưới dạng số nguyên.
pub fn metadata_int(metadata: CIP68, key: ByteArray) -> Int {
  // Ép kiểu giá trị tìm được thành Int.
  expect value: Int = metadata_value(metadata, key)
  // Trả về số nguyên.
  value
}

// Lấy giá trị metadata dưới dạng bytearray.
pub fn metadata_bytes(metadata: CIP68, key: ByteArray) -> ByteArray {
  // Ép kiểu giá trị tìm được thành ByteArray.
  expect value: ByteArray = metadata_value(metadata, key)
  // Trả về bytearray.
  value
}

// Cập nhật hoặc thêm một cặp metadata trong datum CIP68.
fn set_metadata(metadata: CIP68, key: ByteArray, value: Data) -> CIP68 {
  // Chuyển khóa sang Data để loại bỏ bản ghi cũ.
  let data_key: Data = key
  // Giữ lại mọi metadata không trùng khóa cần cập nhật.
  let kept = list.filter(metadata.metadata, fn(Pair(item_key, _)) {
    item_key != data_key
  })
  // Tạo datum mới với giá trị cập nhật và giữ nguyên phiên bản.
  CIP68 {
    metadata: list.concat(kept, [Pair(data_key, value)]),
    version: metadata.version,
  }
}

// Tạo datum registry chứa ID kế tiếp và tham chiếu seed.
pub fn registry_metadata(next_id: Int, seed: OutputReference) -> CIP68 {
  // Chuyển loại registry sang Data.
  let kind: Data = registry_kind
  // Chuyển ID kế tiếp sang Data.
  let next: Data = next_id
  // Lấy transaction ID của seed.
  let seed_transaction_id: Data = seed.transaction_id
  // Lấy chỉ số output của seed.
  let seed_output_index: Data = seed.output_index
  // Chuyển khóa loại datum sang Data.
  let kind_data: Data = kind_key
  // Chuyển khóa ID kế tiếp sang Data.
  let next_id_data: Data = next_id_key
  // Tạo khóa metadata cho transaction ID seed.
  let seed_transaction_id_data: Data = #"736565645f74785f68617368"
  // Tạo khóa metadata cho chỉ số output seed.
  let seed_output_index_data: Data = #"736565645f6f75747075745f696e646578"
  // Trả về datum registry phiên bản 1.
  CIP68 {
    metadata: [
      Pair(kind_data, kind),
      Pair(next_id_data, next),
      Pair(seed_transaction_id_data, seed_transaction_id),
      Pair(seed_output_index_data, seed_output_index),
    ],
    version: 1,
  }
}

// Kiểm tra datum registry lưu lại đúng tham chiếu seed.
test registry_metadata_persists_seed_reference() {
  // Tạo một output reference seed mẫu.
  let seed = OutputReference {
    transaction_id: #"abcdef",
    output_index: 7,
  }
  // Tạo datum registry từ seed mẫu.
  let registry = registry_metadata(1, seed)
  // Xác nhận transaction ID được lưu đúng.
  metadata_bytes(registry, #"736565645f74785f68617368")
    == seed.transaction_id
    // Xác nhận output index được lưu đúng.
    && metadata_int(registry, #"736565645f6f75747075745f696e646578")
      == seed.output_index
}

// Tạo datum CIP68 cho một thành viên.
pub fn member_metadata(
  member_id: Int,
  paid_cycles: Int,
  next_charge_at: Int,
  owner: Data,
) -> CIP68 {
  // Chuyển loại thành viên sang Data.
  let kind: Data = member_kind
  // Chuyển ID thành viên sang Data.
  let id: Data = member_id
  // Chuyển số chu kỳ đã trả sang Data.
  let cycles: Data = paid_cycles
  // Chuyển thời điểm thu phí kế tiếp sang Data.
  let due: Data = next_charge_at
  // Xác định cấp thành viên theo số chu kỳ.
  let tier: Data = tier_for_cycles(paid_cycles)
  // Xác định mức giảm giá theo số chu kỳ.
  let discount: Data = discount_for_cycles(paid_cycles)
  // Tạo tên thành viên từ ID.
  let name: Data = cip68.member_name(member_id)
  // Gán URI hình ảnh mặc định cho thành viên.
  let image: Data = #"697066733a2f2f7375627661756c742d6d656d626572"
  // Chuyển khóa loại datum sang Data.
  let kind_data: Data = kind_key
  // Chuyển khóa ID thành viên sang Data.
  let id_data: Data = id_key
  // Chuyển khóa số chu kỳ sang Data.
  let cycles_data: Data = cycles_key
  // Chuyển khóa thời điểm đến hạn sang Data.
  let next_charge_data: Data = next_charge_key
  // Chuyển khóa cấp thành viên sang Data.
  let tier_data: Data = tier_key
  // Chuyển khóa giảm giá sang Data.
  let discount_data: Data = discount_key
  // Chuyển khóa owner sang Data.
  let owner_data: Data = owner_key
  // Chuyển khóa tên sang Data.
  let name_data: Data = name_key
  // Chuyển khóa hình ảnh sang Data.
  let image_data: Data = image_key
  // Trả về datum thành viên phiên bản 1.
  CIP68 {
    metadata: [
      Pair(kind_data, kind),
      Pair(id_data, id),
      Pair(cycles_data, cycles),
      Pair(next_charge_data, due),
      Pair(tier_data, tier),
      Pair(discount_data, discount),
      Pair(owner_data, owner),
      Pair(name_data, name),
      Pair(image_data, image),
    ],
    version: 1,
  }
}

// Cập nhật datum thành viên sau khi thu phí thành công.
pub fn update_after_charge(
  metadata: CIP68,
  paid_cycles: Int,
  next_charge_at: Int,
) -> CIP68 {
  // Cập nhật số chu kỳ đã thanh toán.
  let updated = set_metadata(metadata, cycles_key, paid_cycles)
  // Cập nhật thời điểm thu phí kế tiếp.
  let updated = set_metadata(updated, next_charge_key, next_charge_at)
  // Cập nhật cấp thành viên theo chu kỳ mới.
  let updated = set_metadata(updated, tier_key, tier_for_cycles(paid_cycles))
  // Cập nhật mức giảm giá theo chu kỳ mới.
  set_metadata(updated, discount_key, discount_for_cycles(paid_cycles))
}

// Kiểm tra chuyển trạng thái datum sau một lần thu phí.
pub fn valid_charge_datum_transition(
  current: CIP68,
  next: CIP68,
  lower: Int,
  upper: Int,
) -> Bool {
  // Đọc số chu kỳ hiện tại từ datum.
  let paid_cycles =
    metadata_int(current, cycles_key)
  // Đọc thời điểm đến hạn hiện tại.
  let due_at =
    metadata_int(current, next_charge_key)
  // Yêu cầu thời gian hợp lệ và datum kế tiếp đúng với trạng thái mong đợi.
  and {
    valid_time_window(lower, upper, due_at),
    next == update_after_charge(
      current,
      paid_cycles + 1,
      next_due_time(upper),
    ),
  }
}

// Kiểm tra tổng phí thu hàng loạt khớp chính xác với provider payment.
pub fn batch_payment_matches(cycle_counts: List<Int>, provider_paid: Int) -> Bool {
  // Tính tổng phí theo số chu kỳ của từng thành viên.
  let expected = sum_fees(cycle_counts)
  // Chỉ chấp nhận danh sách có phí và số tiền trả đúng tuyệt đối.
  expected > 0 && provider_paid == expected
}

// Kiểm tra provider nhận đúng phí đăng ký kỳ đầu.
pub fn subscription_fee_is_exact(provider_paid: Int) -> Bool {
  // Không chấp nhận trả thiếu hoặc trả thừa phí kỳ đầu.
  provider_paid == base_fee_lovelace
}

// Tính tổng phí cho danh sách số chu kỳ đã thanh toán.
fn sum_fees(cycle_counts: List<Int>) -> Int {
  // Phân rã danh sách đệ quy để cộng từng phí.
  when cycle_counts is {
    // Danh sách rỗng có tổng bằng 0.
    [] -> 0
    // Cộng phí của chu kỳ đầu với tổng các phần tử còn lại.
    [paid_cycles, ..rest] ->
      fee_for_next_cycle(paid_cycles) + sum_fees(rest)
  }
}

// Kiểm tra lần thu phí đầu tiên dùng giá Bronze.
test first_subscription_charge_is_bronze_price() {
  // Chu kỳ 1 phải có phí 10_000_000 lovelace.
  fee_for_next_cycle(1) == 10_000_000
}

// Kiểm tra chu kỳ thứ ba dùng giá Silver.
test third_paid_cycle_uses_silver_price() {
  // Chu kỳ 2 đã trả thì chu kỳ kế tiếp phải có phí 9_000_000 lovelace.
  fee_for_next_cycle(2) == 9_000_000
}

// Kiểm tra chu kỳ thứ sáu dùng giá Gold.
test sixth_paid_cycle_uses_gold_price() {
  // Chu kỳ 5 đã trả thì chu kỳ kế tiếp phải có phí 8_000_000 lovelace.
  fee_for_next_cycle(5) == 8_000_000
}

// Kiểm tra cấp Bronze bao phủ hai chu kỳ đầu.
test bronze_tier_covers_first_two_cycles() {
  // Chu kỳ 1 và 2 đều phải là Bronze.
  tier_for_cycles(1) == #"42726f6e7a65"
    && tier_for_cycles(2) == #"42726f6e7a65"
}

// Kiểm tra cấp Silver bao phủ chu kỳ 3 đến 5.
test silver_tier_covers_cycles_three_to_five() {
  // Chu kỳ 3 và 5 đều phải là Silver.
  tier_for_cycles(3) == #"53696c766572"
    && tier_for_cycles(5) == #"53696c766572"
}

// Kiểm tra cấp Gold bắt đầu từ chu kỳ 6.
test gold_tier_starts_at_cycle_six() {
  // Chu kỳ 6 phải là Gold.
  tier_for_cycles(6) == #"476f6c64"
}

// Kiểm tra mức giảm giá khớp với từng cấp.
test discounts_match_membership_tiers() {
  // Bronze không giảm giá.
  discount_for_cycles(1) == 0
    && discount_for_cycles(2) == 0
    && discount_for_cycles(3) == 10
    && discount_for_cycles(5) == 10
    && discount_for_cycles(6) == 20
}

// Kiểm tra cửa sổ thời gian chấp nhận đúng tại biên đến hạn.
test validity_window_accepts_due_boundary() {
  // Lower bằng thời điểm đến hạn phải được chấp nhận.
  valid_time_window(600_000, 660_000, 600_000)
}

// Kiểm tra cửa sổ thời gian từ chối charge quá sớm.
test validity_window_rejects_early_charge() {
  // Lower trước thời điểm đến hạn phải bị từ chối.
  !valid_time_window(599_999, 660_000, 600_000)
}

// Kiểm tra cửa sổ thời gian từ chối khoảng không giới hạn hoặc quá rộng.
test validity_window_rejects_unbounded_or_wide_intervals() {
  // Khoảng 120_001 ms và khoảng bằng 0 đều phải bị từ chối.
  !valid_time_window(600_000, 720_001, 600_000)
    && !valid_time_window(600_000, 600_000, 600_000)
}

// Kiểm tra thời điểm đến hạn kế tiếp tính từ cửa sổ thực tế.
test next_charge_slides_from_the_actual_charge_window() {
  // Upper 660_000 cộng một chu kỳ phải bằng 1_260_000.
  next_due_time(660_000) == 1_260_000
}

// Kiểm tra thu phí hàng loạt yêu cầu tổng chính xác.
test batch_requires_exact_aggregate_payment() {
  // Tổng phí của các chu kỳ 1, 3, 6 phải bằng 27_000_000.
  batch_payment_matches([1, 3, 6], 27_000_000)
}

// Kiểm tra thu phí hàng loạt từ chối trả thiếu và trả trùng.
test batch_rejects_underpayment_and_double_satisfaction() {
  // Trả thiếu hoặc dùng phí một thành viên để đáp ứng toàn bộ phải bị từ chối.
  !batch_payment_matches([1, 3, 6], 26_000_000)
    && !batch_payment_matches([1, 3, 6], 10_000_000)
}

// Kiểm tra phí đăng ký phải đúng tuyệt đối.
test subscription_fee_requires_exact_base_fee() {
  // Chỉ đúng mức phí cơ bản mới được chấp nhận.
  subscription_fee_is_exact(base_fee_lovelace)
    && !subscription_fee_is_exact(base_fee_lovelace - 1)
    && !subscription_fee_is_exact(base_fee_lovelace + 1)
}

// Kiểm tra charge chỉ thay đổi đúng các trường cần thiết.
test charge_datum_changes_once_and_preserves_member_identity() {
  // Tạo owner và datum thành viên hiện tại.
  let owner: Data = #"001122"
  let current = member_metadata(12, 2, 600_000, owner)
  // Tạo datum sau charge với chu kỳ và thời hạn mới.
  let next = update_after_charge(current, 3, 1_260_000)
  // Xác nhận chuyển trạng thái hợp lệ và dữ liệu identity không đổi.
  valid_charge_datum_transition(current, next, 600_000, 660_000)
    && metadata_int(next, cycles_key) == 3
    && metadata_bytes(next, tier_key) == #"53696c766572"
    && metadata_value(next, owner_key) == owner
}

// Kiểm tra charge từ chối thời gian muộn hoặc trạng thái giả mạo.
test charge_datum_rejects_late_or_tampered_state() {
  // Tạo owner và datum thành viên hiện tại.
  let owner: Data = #"001122"
  let current = member_metadata(12, 2, 600_000, owner)
  // Tạo trạng thái đúng, bỏ qua chu kỳ và sai thời hạn.
  let correct = update_after_charge(current, 3, 1_260_000)
  let skipped_cycle = update_after_charge(current, 4, 1_260_000)
  let wrong_due = update_after_charge(current, 3, 1_860_000)
  // Tất cả trường hợp sai phải bị từ chối.
  !valid_charge_datum_transition(current, correct, 599_999, 660_000)
    && !valid_charge_datum_transition(current, skipped_cycle, 600_000, 660_000)
    && !valid_charge_datum_transition(current, wrong_due, 600_000, 660_000)
}

// Kiểm tra charge từ chối mức giảm giá bị giả mạo.
test charge_datum_rejects_tampered_discount() {
  // Tạo owner và datum thành viên hiện tại.
  let owner: Data = #"001122"
  let current = member_metadata(12, 2, 600_000, owner)
  // Tạo trạng thái đúng rồi thay đổi giảm giá thành 0.
  let correct = update_after_charge(current, 3, 1_260_000)
  let discount: Data = 0
  let wrong_discount = set_metadata(correct, discount_key, discount)
  // Chuyển trạng thái giả mạo phải bị từ chối.
  !valid_charge_datum_transition(current, wrong_discount, 600_000, 660_000)
}
