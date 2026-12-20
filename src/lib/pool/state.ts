import { deserializeDatum, type UTxO } from "@meshsdk/core";
import {
  CIP68_100_PREFIX,
  CIP68_222_PREFIX,
  getDeployment,
  getProvider,
} from "./config";

// Trạng thái một thành viên, giải mã từ datum của pool.
export type MemberState = {
  id: number;
  owner: string;
  balance: bigint;
  paidCycles: number;
  nextChargeAt: number;
};

// Trạng thái pool: bộ đếm id và danh sách thành viên (tăng dần theo id).
export type PoolState = {
  nextId: number;
  members: MemberState[];
};

export type PoolRecord = {
  state: PoolState;
  utxo: UTxO;
  lovelace: bigint;
};

type DataJson = {
  [key: string]: unknown;
  fields?: unknown[];
  int?: number | string;
  bytes?: string;
  constructor?: number;
};

function asRecord(value: unknown): DataJson {
  if (!value || typeof value !== "object") {
    throw new Error("Pool datum is not valid Plutus Data.");
  }
  return value as DataJson;
}

function asInteger(value: unknown, field: string): number {
  const record = asRecord(value);
  if (record.int === undefined) throw new Error(`Pool datum is missing ${field}.`);
  const parsed = Number(record.int);
  if (!Number.isSafeInteger(parsed)) throw new Error(`Pool datum has invalid ${field}.`);
  return parsed;
}

function asBytes(value: unknown, field: string): string {
  const record = asRecord(value);
  if (!record.bytes || !/^(?:[0-9a-f]{2})*$/i.test(record.bytes)) {
    throw new Error(`Pool datum has invalid ${field}.`);
  }
  return record.bytes.toLowerCase();
}

function asConstructor(value: unknown, expected: number, field: string): DataJson {
  const record = asRecord(value);
  const constructor = Object.getOwnPropertyDescriptor(record, "constructor")?.value;
  if (Number(constructor) !== expected || !Array.isArray(record.fields)) {
    throw new Error(`Pool datum has an invalid ${field}.`);
  }
  return record;
}

// Giải mã PoolState { next_id, members } từ JSON Data của Mesh.
export function decodePoolState(datum: unknown): PoolState {
  const state = asConstructor(datum, 0, "PoolState");
  const nextId = asInteger(state.fields?.[0], "next_id");
  const membersField = asRecord(state.fields?.[1]);
  // Mesh có thể biểu diễn list là mảng trần hoặc { list: [...] } tùy chiều
  // encode/decode; chấp nhận cả hai.
  const membersData = Array.isArray(state.fields?.[1])
    ? (state.fields?.[1] as unknown[])
    : membersField.list;
  if (!Array.isArray(membersData)) throw new Error("Pool datum has invalid members.");
  const members = membersData.map((item) => {
    const member = asConstructor(item, 0, "Member");
    const fields = member.fields ?? [];
    if (fields.length !== 5) throw new Error("Pool datum Member must have 5 fields.");
    return {
      id: asInteger(fields[0], "id"),
      owner: asBytes(fields[1], "owner"),
      balance: BigInt(asInteger(fields[2], "balance")),
      paidCycles: asInteger(fields[3], "paid_cycles"),
      nextChargeAt: asInteger(fields[4], "next_charge_at"),
    };
  });
  return { nextId, members };
}

// Mã hoá PoolState thành JSON Data để đưa vào datum inline.
export function encodePoolState(state: PoolState): object {
  return {
    constructor: 0,
    fields: [
      { int: state.nextId },
      {
        list: state.members.map((member) => ({
        constructor: 0,
        fields: [
          { int: member.id },
          { bytes: member.owner },
          { int: member.balance.toString() },
          { int: member.paidCycles },
          { int: member.nextChargeAt },
        ],
        })),
      },
    ],
  };
}

export function memberName(id: number): string {
  return Array.from(new TextEncoder().encode(`Member #${id}`), (byte) =>
    byte.toString(16).padStart(2, "0"),
  ).join("");
}

export function referenceUnit(policyId: string, id: number): string {
  return policyId + CIP68_100_PREFIX + memberName(id);
}

export function userUnit(policyId: string, id: number): string {
  return policyId + CIP68_222_PREFIX + memberName(id);
}

export function unitBalance(utxo: UTxO, unit: string): bigint {
  return BigInt(utxo.output.amount.find((asset) => asset.unit === unit)?.quantity ?? "0");
}

// Lấy UTxO pool hiện tại (giữ pool NFT).
export async function fetchPool(): Promise<PoolRecord | undefined> {
  const deployment = await getDeployment();
  const utxos = await getProvider().fetchAddressUTxOs(deployment.poolAddress);
  const utxo = utxos.find((item) => unitBalance(item, deployment.poolNftUnit) === BigInt(1));
  if (!utxo) return undefined;
  if (!utxo.output.plutusData) throw new Error("Pool UTxO is missing its inline datum.");
  const state = decodePoolState(deserializeDatum(utxo.output.plutusData));
  return { state, utxo, lovelace: BigInt(utxo.output.amount.find((a) => a.unit === "lovelace")?.quantity ?? "0") };
}
