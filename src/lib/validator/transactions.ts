import {
  deserializeAddress,
  serializeData,
  SLOT_CONFIG_NETWORK,
  slotToBeginUnixTime,
  type UTxO,
} from "@meshsdk/core";
import { getUtxoMinLovelace, MeshTxBuilder } from "@meshsdk/transaction";
import {
  getDeployment,
  getProvider,
  getProviderKeyHash,
  lovelaceAsset,
  MAX_VALIDITY_WINDOW_MS,
  VAULT_NFT_NAME,
  type ValidatorDeployment,
} from "./config";
import {
  encodeVaultState,
  fetchValidator,
  referenceUnit,
  unitBalance,
  userUnit,
  type MemberState,
} from "./state";

// Interface ví tối thiểu: dùng được cho cả BrowserWallet (CIP-30) và
// MeshWallet (CLI/test) vì chỉ cần các phương thức ký/gửi/đọc UTxO.
export type SigningWallet = {
  getNetworkId(): Promise<number>;
  getChangeAddress(): Promise<string>;
  getCollateral(): Promise<Array<UTxO>>;
  getUtxos(): Promise<Array<UTxO> | undefined>;
  signTx(tx: string, partialSign?: boolean): Promise<string>;
  submitTx(tx: string): Promise<string>;
};

// Phí của chu kỳ kế tiếp: 2 kỳ đầu gốc, kỳ 3-5 giảm 10%, từ kỳ 6 giảm 20%.
export function feeForCycle(baseFee: bigint, paidCycles: number): bigint {
  const next = paidCycles + 1;
  if (next <= 2) return baseFee;
  if (next <= 5) return (baseFee * BigInt(90)) / BigInt(100);
  return (baseFee * BigInt(80)) / BigInt(100);
}

export function tierForCycles(paidCycles: number): "Bronze" | "Silver" | "Gold" {
  return paidCycles >= 6 ? "Gold" : paidCycles >= 3 ? "Silver" : "Bronze";
}

// Redeemer của entrypoint spend.
export const spendRedeemers = {
  subscribe: (owner: string) => ({ constructor: 0, fields: [{ bytes: owner }] }),
  charge: (ids: number[]) => ({
    constructor: 1,
    fields: [{ list: ids.map((id) => ({ int: id })) }],
  }),
  topUp: (id: number) => ({ constructor: 2, fields: [{ int: id }] }),
  cancel: (id: number) => ({ constructor: 3, fields: [{ int: id }] }),
} as const;

// Redeemer của entrypoint mint.
export const mintRedeemers = {
  initialize: { constructor: 0, fields: [] },
  mintPair: { constructor: 1, fields: [] },
  burnPair: { constructor: 2, fields: [] },
} as const;

type Slots = { start: number; end: number; endTime: number };

function chainTimeMs(time: number): number {
  return time > 10_000_000_000 ? time : time * 1_000;
}

// Cửa sổ validity quanh slot hiện tại: lùi 5 slot bù lệch đồng hồ, tối đa
// MAX_VALIDITY_WINDOW_MS về phía trước.
function validitySlots(latestBlock: { slot: string; time: number }): Slots {
  const config = SLOT_CONFIG_NETWORK.preprod;
  const elapsed = Math.max(0, Math.ceil((Date.now() - chainTimeMs(latestBlock.time)) / config.slotLength));
  const currentSlot = Number(latestBlock.slot) + elapsed;
  const windowSlots = Math.ceil(MAX_VALIDITY_WINDOW_MS / config.slotLength);
  const start = Math.max(0, currentSlot - 5);
  const end = start + windowSlots;
  return { start, end, endTime: slotToBeginUnixTime(end, config) };
}

// Dịch cửa sổ để lower bound không sớm hơn thời điểm đến hạn (charge).
function validityNotBefore(slots: Slots, notBeforeMs: number): Slots {
  const config = SLOT_CONFIG_NETWORK.preprod;
  const startTime = slotToBeginUnixTime(slots.start, config);
  if (startTime >= notBeforeMs) return slots;
  const shift = Math.ceil((notBeforeMs - startTime) / config.slotLength);
  const windowSlots = Math.ceil(MAX_VALIDITY_WINDOW_MS / config.slotLength);
  const start = slots.start + shift;
  const end = start + windowSlots;
  return { start, end, endTime: slotToBeginUnixTime(end, config) };
}

// Cửa sổ validity cho charge: chờ tới khi giờ chain đạt thời điểm đến hạn rồi
// mới dựng cửa sổ (đồng hồ local có thể nhanh hơn chain nên "due" theo local
// chưa chắc đã due trên chain).
async function chargeSlots(notBefore: number, marginMs = 0): Promise<Slots> {
  const config = SLOT_CONFIG_NETWORK.preprod;
  for (let attempt = 0; attempt < 40; attempt += 1) {
    const slots = validitySlots(await getProvider().fetchLatestBlock());
    // start lùi 5 slot so với slot hiện tại, nên start + 5 xấp xỉ giờ chain.
    // Cộng margin vì đồng hồ local có thể nhanh hơn chain vài chục giây.
    const chainTime = slotToBeginUnixTime(slots.start + 5, config);
    if (chainTime >= notBefore + marginMs) {
      return validityNotBefore(slots, notBefore);
    }
    await new Promise((resolve) => setTimeout(resolve, 10_000));
  }
  throw new Error("Chain time did not reach the member due time.");
}

// Slot chứa một thời điểm POSIX (ms), dùng để tính chênh lệch khi retry.
function slotAtTime(ms: number): number {
  const config = SLOT_CONFIG_NETWORK.preprod;
  return Math.ceil(config.zeroSlot + (ms - config.zeroTime) / config.slotLength);
}

// Lấy slot hiện tại từ lỗi submit của node (OutsideValidityIntervalUTxO).
function submissionSlot(error: unknown): number | undefined {
  const text =
    error instanceof Error
      ? `${error.message}\n${JSON.stringify(error)}`
      : JSON.stringify(error);
  const slots = [...String(text).matchAll(/SlotNo\s+(\d+)/g)].map((match) => Number(match[1]));
  return slots.at(-1);
}

// Cửa sổ validity quanh một slot bất kỳ.
function slotsAround(slot: number): Slots {
  const config = SLOT_CONFIG_NETWORK.preprod;
  const windowSlots = Math.ceil(MAX_VALIDITY_WINDOW_MS / config.slotLength);
  const start = Math.max(0, slot - 5);
  const end = start + windowSlots;
  return { start, end, endTime: slotToBeginUnixTime(end, config) };
}

// Build + ký + submit; nếu node báo ngoài validity range thì dựng lại theo
// slot thật trong lỗi rồi thử đúng một lần nữa.
async function submitWithValidityRetry(
  build: (slots: Slots) => Promise<MeshTxBuilder>,
  wallet: SigningWallet,
  initial: Slots,
): Promise<string> {
  let slots = initial;
  for (let attempt = 0; attempt < 2; attempt += 1) {
    const builder = await build(slots);
    const unsigned = await builder.complete();
    const signed = await wallet.signTx(unsigned);
    try {
      return await wallet.submitTx(signed);
    } catch (error) {
      const currentSlot = submissionSlot(error);
      if (attempt === 1 || currentSlot === undefined) throw error;
      slots = slotsAround(currentSlot);
    }
  }
  throw new Error("The submission retry is exhausted.");
}

async function buildBase(wallet: SigningWallet): Promise<{
  builder: MeshTxBuilder;
  address: string;
  paymentKeyHash: string;
  collateral: UTxO;
  walletUtxos: UTxO[];
}> {
  if ((await wallet.getNetworkId()) !== 0) {
    throw new Error("Connect a Preprod wallet.");
  }
  const deployment = await getDeployment();
  const [address, collateralUtxos, allUtxos] = await Promise.all([
    wallet.getChangeAddress(),
    wallet.getCollateral(),
    wallet.getUtxos(),
  ]);
  const paymentKeyHash = deserializeAddress(address).pubKeyHash;
  if (!paymentKeyHash) throw new Error("The wallet has no key-based payment credential.");
  const collateral = collateralUtxos[0];
  if (!collateral) throw new Error("A pure-ADA collateral UTxO is required.");
  const referenceRef = deployment.reference
    ? `${deployment.reference.txHash}#${deployment.reference.outputIndex}`
    : undefined;
  const walletUtxos = (allUtxos ?? []).filter(
    (utxo) => `${utxo.input.txHash}#${utxo.input.outputIndex}` !== referenceRef,
  );
  if (!walletUtxos.length) throw new Error("The wallet has no spendable UTxOs.");
  return {
    builder: new MeshTxBuilder({
      fetcher: getProvider(),
      evaluator: getProvider(),
      network: "preprod",
    }),
    address,
    paymentKeyHash,
    collateral,
    walletUtxos,
  };
}

function addFunding(
  builder: MeshTxBuilder,
  walletUtxos: UTxO[],
  collateral: UTxO,
  address: string,
  excluded: UTxO[] = [],
): void {
  const excludedRefs = new Set(
    [collateral, ...excluded].map((utxo) => `${utxo.input.txHash}#${utxo.input.outputIndex}`),
  );
  // Tự chọn input funding đủ lớn trước khi giao phần còn lại cho coin
  // selection: ví nhiều UTxO nhỏ (1 ADA) làm selection chọn vừa đủ, khiến
  // change còn lại thấp hơn min-UTxO và build lỗi INSUFFICIENT_FUNDS
  // (reason "change"). Gom UTxO lớn nhất cho tới khi đủ ngưỡng đệm.
  const fundable = walletUtxos
    .filter((utxo) => !excludedRefs.has(`${utxo.input.txHash}#${utxo.input.outputIndex}`))
    .sort((a, b) => Number(utxoLovelace(b) - utxoLovelace(a)));
  const fundingTarget = BigInt(10_000_000);
  let funding = BigInt(0);
  let taken = 0;
  while (taken < fundable.length && funding < fundingTarget) {
    const utxo = fundable[taken];
    builder.txIn(utxo.input.txHash, utxo.input.outputIndex, utxo.output.amount, utxo.output.address);
    funding += utxoLovelace(utxo);
    taken += 1;
  }
  builder
    .txInCollateral(
      collateral.input.txHash,
      collateral.input.outputIndex,
      collateral.output.amount,
      collateral.output.address,
    )
    .selectUtxosFrom(fundable.slice(taken))
    .changeAddress(address);
}

// Tổng lovelace của một UTxO.
function utxoLovelace(utxo: UTxO): bigint {
  return BigInt(utxo.output.amount.find((asset) => asset.unit === "lovelace")?.quantity ?? "0");
}

function attachSpendScript(builder: MeshTxBuilder, deployment: ValidatorDeployment): void {
  if (deployment.reference) {
    builder.spendingTxInReference(
      deployment.reference.txHash,
      deployment.reference.outputIndex,
    );
  } else {
    builder.txInScript(deployment.script.code);
  }
}

function attachMintScript(builder: MeshTxBuilder, deployment: ValidatorDeployment): void {
  if (deployment.reference) {
    builder.mintTxInReference(
      deployment.reference.txHash,
      deployment.reference.outputIndex,
    );
  } else {
    builder.mintingScript(deployment.script.code);
  }
}

async function signAndSubmit(builder: MeshTxBuilder, wallet: SigningWallet): Promise<string> {
  const unsigned = await builder.complete();
  const signed = await wallet.signTx(unsigned);
  return wallet.submitTx(signed);
}

function adaToLovelace(value: string): bigint {
  const match = /^(0|[1-9]\d*)(?:\.(\d{1,6}))?$/.exec(value.trim());
  if (!match) throw new Error("Enter an ADA amount with up to 6 decimal places.");
  return BigInt(match[1]) * BigInt(1_000_000) + BigInt((match[2] ?? "").padEnd(6, "0"));
}

// Đăng ký một UTxO chứa reference script (CIP-33) tại địa chỉ ví hiện tại.
export async function deployReferenceScript(wallet: SigningWallet): Promise<string> {
  const deployment = await getDeployment();
  if (deployment.reference) throw new Error("Reference script already configured.");
  const protocolParameters = await getProvider().fetchProtocolParameters();
  const { builder, address, collateral, walletUtxos } = await buildBase(wallet);
  const minimum = getUtxoMinLovelace(
    {
      address,
      amount: [lovelaceAsset(BigInt(1))],
      scriptRef: deployment.script.code,
    } as Parameters<typeof getUtxoMinLovelace>[0],
    protocolParameters.coinsPerUtxoSize,
  );
  builder
    .txOut(address, [lovelaceAsset(minimum + BigInt(1_000_000))])
    .txOutReferenceScript(deployment.script.code, "V3");
  addFunding(builder, walletUtxos, collateral, address);
  return signAndSubmit(builder, wallet);
}

// Khởi tạo pool một lần bằng seed UTxO: mint pool NFT và tạo UTxO trạng thái.
export async function initializeValidator(wallet: SigningWallet): Promise<string> {
  const deployment = await getDeployment();
  const existing = await fetchValidator();
  if (existing) throw new Error("The pool is already initialized.");
  const latestBlock = await getProvider().fetchLatestBlock();
  const slots = validitySlots(latestBlock);
  const protocolParameters = await getProvider().fetchProtocolParameters();
  const seedRef = `${deployment.seed.txHash}#${deployment.seed.outputIndex}`;
  const initialDatum = encodeVaultState({ nextId: 1, members: [] });
  const poolMinimum = getUtxoMinLovelace(
    {
      address: deployment.validatorAddress,
      amount: [
        lovelaceAsset(deployment.reserve),
        { unit: deployment.validatorNftUnit, quantity: "1" },
      ],
      plutusData: serializeData(initialDatum, "JSON"),
    },
    protocolParameters.coinsPerUtxoSize,
  );
  return submitWithValidityRetry(async (validity) => {
    const { builder, address, paymentKeyHash, collateral, walletUtxos } =
      await buildBase(wallet);
    const seedUtxo = walletUtxos.find(
      (utxo) => `${utxo.input.txHash}#${utxo.input.outputIndex}` === seedRef,
    );
    if (!seedUtxo) {
      throw new Error(`VALIDATOR_SEED_UTXO ${seedRef} is not available in the wallet.`);
    }
    if (seedUtxo.output.amount.length !== 1 || seedUtxo.output.amount[0].unit !== "lovelace") {
      throw new Error("VALIDATOR_SEED_UTXO must be a pure-ADA UTxO.");
    }
    builder
      .txIn(seedUtxo.input.txHash, seedUtxo.input.outputIndex, seedUtxo.output.amount, seedUtxo.output.address)
      .mintPlutusScriptV3()
      .mint("1", deployment.scriptHash, VAULT_NFT_NAME);
    attachMintScript(builder, deployment);
    builder
      .mintRedeemerValue(mintRedeemers.initialize, "JSON")
      .txOut(deployment.validatorAddress, [
        lovelaceAsset(poolMinimum > deployment.reserve ? poolMinimum : deployment.reserve),
        { unit: deployment.validatorNftUnit, quantity: "1" },
      ])
      .txOutInlineDatumValue(initialDatum, "JSON")
      .requiredSignerHash(paymentKeyHash)
      .invalidBefore(validity.start)
      .invalidHereafter(validity.end);
    addFunding(builder, walletUtxos, collateral, address, [seedUtxo]);
    return builder;
  }, wallet, slots);
}

// Đăng ký thành viên: thêm member vào state, mint cặp CIP68, gửi thẻ user.
export async function subscribe(wallet: SigningWallet, depositAda: string): Promise<string> {
  const deployment = await getDeployment();
  const pool = await fetchValidator();
  if (!pool) throw new Error("Initialize the pool before subscribing.");
  const deposit = adaToLovelace(depositAda);
  if (deposit <= BigInt(0)) throw new Error("Deposit must be greater than zero.");
  const latestBlock = await getProvider().fetchLatestBlock();
  const slots = validitySlots(latestBlock);
  const protocolParameters = await getProvider().fetchProtocolParameters();
  const id = pool.state.nextId;
  const reference = referenceUnit(deployment.scriptHash, id);
  const user = userUnit(deployment.scriptHash, id);

  return submitWithValidityRetry(async (validity) => {
  const { builder, address, paymentKeyHash, collateral, walletUtxos } =
    await buildBase(wallet);
  const member: MemberState = {
    id,
    owner: paymentKeyHash,
    balance: deposit,
    paidCycles: 1,
    nextChargeAt: validity.endTime + deployment.cycleMs,
  };
  const nextState = {
    nextId: id + 1,
    members: [...pool.state.members, member],
  };
  const userMinimum = getUtxoMinLovelace(
    { address, amount: [{ unit: user, quantity: "1" }] },
    protocolParameters.coinsPerUtxoSize,
  );

  builder
    .spendingPlutusScriptV3()
    .txIn(pool.utxo.input.txHash, pool.utxo.input.outputIndex, pool.utxo.output.amount, pool.utxo.output.address)
    .txInInlineDatumPresent()
    .txInRedeemerValue(spendRedeemers.subscribe(paymentKeyHash), "JSON");
  attachSpendScript(builder, deployment);
  builder
    .mintPlutusScriptV3()
    .mint("1", deployment.scriptHash, reference.slice(deployment.scriptHash.length));
  attachMintScript(builder, deployment);
  builder
    .mintRedeemerValue(mintRedeemers.mintPair, "JSON")
    .mintPlutusScriptV3()
    .mint("1", deployment.scriptHash, user.slice(deployment.scriptHash.length));
  attachMintScript(builder, deployment);
  builder
    .mintRedeemerValue(mintRedeemers.mintPair, "JSON")
    .txOut(deployment.validatorAddress, [
      lovelaceAsset(pool.lovelace + deposit),
      { unit: reference, quantity: "1" },
      ...pool.utxo.output.amount.filter((asset) => asset.unit !== "lovelace" && asset.unit !== reference),
    ])
    .txOutInlineDatumValue(encodeVaultState(nextState), "JSON")
    .txOut(address, [
      lovelaceAsset(userMinimum),
      { unit: user, quantity: "1" },
    ])
    .txOut(deployment.providerAddress, [lovelaceAsset(deployment.baseFee)])
    .requiredSignerHash(paymentKeyHash)
    .invalidBefore(validity.start)
    .invalidHereafter(validity.end);
  addFunding(builder, walletUtxos, collateral, address, [pool.utxo]);
  return builder;
  }, wallet, slots);
}

// Nạp thêm ADA cho một thành viên.
export async function topUp(wallet: SigningWallet, memberId: number, amountAda: string): Promise<string> {
  const deployment = await getDeployment();
  const pool = await fetchValidator();
  if (!pool) throw new Error("The pool is not initialized.");
  const amount = adaToLovelace(amountAda);
  if (amount <= BigInt(0)) throw new Error("Top-up amount must be greater than zero.");
  const target = pool.state.members.find((member) => member.id === memberId);
  if (!target) throw new Error(`Member #${memberId} does not exist.`);
  const { builder, address, collateral, walletUtxos } = await buildBase(wallet);
  const nextState = {
    nextId: pool.state.nextId,
    members: pool.state.members.map((member) =>
      member.id === memberId
        ? { ...member, balance: member.balance + amount }
        : member,
    ),
  };
  builder
    .spendingPlutusScriptV3()
    .txIn(pool.utxo.input.txHash, pool.utxo.input.outputIndex, pool.utxo.output.amount, pool.utxo.output.address)
    .txInInlineDatumPresent()
    .txInRedeemerValue(spendRedeemers.topUp(memberId), "JSON");
  attachSpendScript(builder, deployment);
  builder
    .txOut(deployment.validatorAddress, [
      lovelaceAsset(pool.lovelace + amount),
      ...pool.utxo.output.amount.filter((asset) => asset.unit !== "lovelace"),
    ])
    .txOutInlineDatumValue(encodeVaultState(nextState), "JSON");
  addFunding(builder, walletUtxos, collateral, address, [pool.utxo]);
  return signAndSubmit(builder, wallet);
}

// Thu phí một hoặc nhiều thành viên trong một giao dịch.
export async function charge(wallet: SigningWallet, memberIds: number[]): Promise<string> {
  const deployment = await getDeployment();
  const pool = await fetchValidator();
  if (!pool) throw new Error("The pool is not initialized.");
  if (!memberIds.length) throw new Error("Select at least one member.");
  const targets = memberIds.map((id) => {
    const member = pool.state.members.find((item) => item.id === id);
    if (!member) throw new Error(`Member #${id} does not exist.`);
    return member;
  });
  const totalFee = targets.reduce(
    (sum, member) => sum + feeForCycle(deployment.baseFee, member.paidCycles),
    BigInt(0),
  );
  // Báo rõ thành viên nào không đủ số dư cho kỳ tới (thay vì lỗi chung).
  for (const member of targets) {
    const fee = feeForCycle(deployment.baseFee, member.paidCycles);
    if (member.balance < fee) {
      throw new Error(
        `Member #${member.id} không đủ số dư cho kỳ tới: cần ${Number(fee) / 1e6} ADA, hiện có ${Number(member.balance) / 1e6} ADA. Hãy nạp thêm trước khi thu.`,
      );
    }
  }
  if (pool.lovelace - totalFee < deployment.reserve) {
    throw new Error(
      `Pool không đủ ADA để trả ${Number(totalFee) / 1e6} ADA phí thu (còn ${Number(pool.lovelace) / 1e6} ADA, giữ lại ${Number(deployment.reserve) / 1e6} ADA dự phòng).`,
    );
  }
  const notBefore = Math.max(...targets.map((member) => member.nextChargeAt));
  // Thử tối đa 4 lần: nếu node báo lower bound còn ở tương lai (đồng hồ local
  // nhanh hơn chain), ngủ đúng phần chênh rồi dựng lại với margin lớn hơn.
  for (let attempt = 0; attempt < 4; attempt += 1) {
    const slotsForAttempt = await chargeSlots(notBefore, attempt * 20_000);
    try {
      return await submitWithValidityRetry(async (rawValidity) => {
        const validity = validityNotBefore(rawValidity, notBefore);
        const { builder, address, collateral, walletUtxos } = await buildBase(wallet);
        const nextState = {
          nextId: pool.state.nextId,
          members: pool.state.members.map((member) => {
            if (!memberIds.includes(member.id)) return member;
            const fee = feeForCycle(deployment.baseFee, member.paidCycles);
            return {
              ...member,
              balance: member.balance - fee,
              paidCycles: member.paidCycles + 1,
              nextChargeAt: validity.endTime + deployment.cycleMs,
            };
          }),
        };
        for (const member of targets) {
          if (member.nextChargeAt > slotToBeginUnixTime(validity.start, SLOT_CONFIG_NETWORK.preprod)) {
            throw new Error(`Member #${member.id} is not due yet.`);
          }
        }
        builder
          .spendingPlutusScriptV3()
          .txIn(pool.utxo.input.txHash, pool.utxo.input.outputIndex, pool.utxo.output.amount, pool.utxo.output.address)
          .txInInlineDatumPresent()
          .txInRedeemerValue(spendRedeemers.charge(memberIds), "JSON");
        attachSpendScript(builder, deployment);
        builder
          .txOut(deployment.validatorAddress, [
            lovelaceAsset(pool.lovelace - totalFee),
            ...pool.utxo.output.amount.filter((asset) => asset.unit !== "lovelace"),
          ])
          .txOutInlineDatumValue(encodeVaultState(nextState), "JSON")
          .txOut(deployment.providerAddress, [lovelaceAsset(totalFee)])
          .requiredSignerHash(getProviderKeyHash())
          .invalidBefore(validity.start)
          .invalidHereafter(validity.end);
        addFunding(builder, walletUtxos, collateral, address, [pool.utxo]);
        return builder;
      }, wallet, slotsForAttempt);
    } catch (error) {
      const currentSlot = submissionSlot(error);
      const dueSlot = slotAtTime(notBefore);
      if (!currentSlot || currentSlot >= dueSlot || attempt === 3) throw error;
      const waitMs = (dueSlot - currentSlot + 15) * 1000;
      console.log(`Charge: chain chưa tới hạn, chờ ${Math.ceil(waitMs / 1000)}s rồi thử lại.`);
      await new Promise((resolve) => setTimeout(resolve, waitMs));
    }
  }
  throw new Error("Charge retry is exhausted.");
}

// Hủy thành viên: xóa khỏi state, hoàn tiền cho owner, burn cặp CIP68.
export async function cancel(wallet: SigningWallet, memberId: number): Promise<string> {
  const deployment = await getDeployment();
  const pool = await fetchValidator();
  if (!pool) throw new Error("The pool is not initialized.");
  const target = pool.state.members.find((member) => member.id === memberId);
  if (!target) throw new Error(`Member #${memberId} does not exist.`);
  const walletUtxos = await wallet.getUtxos();
  const user = userUnit(deployment.scriptHash, memberId);
  const userToken = (walletUtxos ?? []).find((utxo) => unitBalance(utxo, user) === BigInt(1));
  if (!userToken) throw new Error("The wallet does not hold this membership user token.");
  const holder = deserializeAddress(userToken.output.address).pubKeyHash;
  if (holder !== target.owner) {
    throw new Error("The membership user token is not held by the recorded owner.");
  }
  const { builder, address, collateral, walletUtxos: spendable } = await buildBase(wallet);
  const nextState = {
    nextId: pool.state.nextId,
    members: pool.state.members.filter((member) => member.id !== memberId),
  };
  const reference = referenceUnit(deployment.scriptHash, memberId);
  builder
    .spendingPlutusScriptV3()
    .txIn(pool.utxo.input.txHash, pool.utxo.input.outputIndex, pool.utxo.output.amount, pool.utxo.output.address)
    .txInInlineDatumPresent()
    .txInRedeemerValue(spendRedeemers.cancel(memberId), "JSON");
  attachSpendScript(builder, deployment);
  builder
    .txIn(userToken.input.txHash, userToken.input.outputIndex, userToken.output.amount, userToken.output.address)
    .mintPlutusScriptV3()
    .mint("-1", deployment.scriptHash, reference.slice(deployment.scriptHash.length));
  attachMintScript(builder, deployment);
  builder
    .mintRedeemerValue(mintRedeemers.burnPair, "JSON")
    .mintPlutusScriptV3()
    .mint("-1", deployment.scriptHash, user.slice(deployment.scriptHash.length));
  attachMintScript(builder, deployment);
  builder
    .mintRedeemerValue(mintRedeemers.burnPair, "JSON")
    .txOut(address, [lovelaceAsset(target.balance)])
    .txOut(deployment.validatorAddress, [
      lovelaceAsset(pool.lovelace - target.balance),
      ...pool.utxo.output.amount.filter((asset) => asset.unit !== "lovelace" && asset.unit !== reference),
    ])
    .txOutInlineDatumValue(encodeVaultState(nextState), "JSON")
    .requiredSignerHash(holder);
  addFunding(builder, spendable, collateral, address, [pool.utxo, userToken]);
  return signAndSubmit(builder, wallet);
}
