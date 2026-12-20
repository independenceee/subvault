import {
  applyParamsToScript,
  deserializeAddress,
  resolveScriptHash,
  serializePlutusScript,
  type PlutusScript,
} from "@meshsdk/core";
import { BlockfrostProvider } from "@meshsdk/provider";

// Mạng Preprod.
const NETWORK_ID = 0;
// Tên validator NFT ("Vault") dùng đánh dấu UTxO trạng thái duy nhất.
export const VAULT_NFT_NAME = "5661756c74";
// Tiền tố CIP-68.
export const CIP68_100_PREFIX = "000643b0";
export const CIP68_222_PREFIX = "000de140";
// Tham số mặc định khớp với rules.ak của contract.
export const DEFAULT_BASE_FEE = BigInt(10_000_000);
export const DEFAULT_CYCLE_MS = 600_000;
export const DEFAULT_RESERVE = BigInt(2_000_000);
// Cửa sổ validity tối đa (khớp rules.maximum_validity_window).
export const MAX_VALIDITY_WINDOW_MS = 120_000;

export type OutputReference = { txHash: string; outputIndex: number };

export type ValidatorDeployment = {
  providerAddress: string;
  seed: OutputReference;
  script: PlutusScript;
  scriptHash: string;
  validatorAddress: string;
  validatorNftUnit: string;
  reference?: OutputReference;
  baseFee: bigint;
  cycleMs: number;
  reserve: bigint;
};

type BlueprintValidator = { title: string; compiledCode: string };
type Blueprint = { validators: BlueprintValidator[] };

let provider: BlockfrostProvider | undefined;
let deployment: ValidatorDeployment | undefined;

// Provider đọc chain: ưu tiên Demeter Blockfrost port, sau đó Blockfrost.io.
export function getProvider(): BlockfrostProvider {
  if (provider) return provider;
  const demeterKey =
    process.env.NEXT_PUBLIC_DEMETER_API_KEY?.trim() ||
    process.env.DEMETER_API_KEY?.trim();
  const projectId =
    process.env.NEXT_PUBLIC_BLOCKFROST_PREPROD_PROJECT_ID?.trim() ||
    process.env.BLOCKFROST_PREPROD_PROJECT_ID?.trim() ||
    process.env.BLOCKFROST_API_KEY?.trim();
  if (demeterKey) {
    // Mesh không gửi header khi dùng base URL tùy chỉnh: đưa key làm first
    // label của host theo tài liệu Demeter.
    provider = new BlockfrostProvider(
      `https://${demeterKey}.cardano-preprod.blockfrost-m1.dmtr.host/api/v0`,
    );
  } else if (projectId) {
    provider = new BlockfrostProvider(projectId);
  } else {
    throw new Error(
      "Missing provider credentials. Set DEMETER_API_KEY or BLOCKFROST_PREPROD_PROJECT_ID.",
    );
  }
  return provider;
}

function requiredEnv(name: string): string {
  const value =
    name === "APP_WALLET_ADDRESS"
      ? process.env.NEXT_PUBLIC_APP_WALLET_ADDRESS?.trim() ||
        process.env.APP_WALLET_ADDRESS?.trim()
      : process.env[name]?.trim();
  if (!value) throw new Error(`Missing ${name}.`);
  return value;
}

function parseOutputReference(raw: string, name: string): OutputReference {
  const match = /^([0-9a-fA-F]{64})#(0|[1-9]\d*)$/.exec(raw);
  if (!match) throw new Error(`${name} must use the form <64-hex-tx-hash>#<output-index>.`);
  return { txHash: match[1].toLowerCase(), outputIndex: Number(match[2]) };
}

function optionalOutputReference(...names: string[]): OutputReference | undefined {
  const raw = names.map((name) => process.env[name]?.trim()).find((value) => value);
  return raw ? parseOutputReference(raw, names[0]) : undefined;
}

async function loadBlueprint(): Promise<Blueprint> {
  const blueprint = await import("../../../public/contracts/plutus.json");
  const validators = blueprint.default?.validators ?? blueprint.validators;
  if (!Array.isArray(validators)) {
    throw new Error("The Aiken blueprint is missing. Run `aiken build` in validator/.");
  }
  return { validators };
}

// Deployment: một script duy nhất vừa là địa chỉ validator vừa
// là mint policy của validator NFT và cặp CIP-68. Script hash phụ thuộc seed UTxO
// (one-shot) và provider address.
export async function getDeployment(): Promise<ValidatorDeployment> {
  if (deployment) return deployment;
  const providerAddress = requiredEnv("APP_WALLET_ADDRESS");
  const providerKeyHash = deserializeAddress(providerAddress).pubKeyHash;
  if (!providerKeyHash) {
    throw new Error("APP_WALLET_ADDRESS must have a public-key payment credential.");
  }
  // Seed có thể được cấu hình qua biến public để browser tính cùng deployment.
  const seedRaw =
    process.env.NEXT_PUBLIC_VALIDATOR_SEED_UTXO?.trim() ||
    process.env.VALIDATOR_SEED_UTXO?.trim();
  if (!seedRaw) throw new Error("Missing VALIDATOR_SEED_UTXO.");
  const seed = parseOutputReference(seedRaw, "VALIDATOR_SEED_UTXO");
  const blueprint = await loadBlueprint();
  const validator = blueprint.validators.find((item) =>
    item.title.endsWith(".vault_validator.spend"),
  );
  if (!validator?.compiledCode) {
    throw new Error("The Aiken blueprint is missing vault_validator.vault_validator.spend.");
  }
  const baseFee = BigInt(process.env.VALIDATOR_BASE_FEE?.trim() || DEFAULT_BASE_FEE.toString());
  const cycleMs = Number(process.env.VALIDATOR_CYCLE_MS?.trim() || DEFAULT_CYCLE_MS);
  const reserve = BigInt(process.env.VALIDATOR_RESERVE?.trim() || DEFAULT_RESERVE.toString());
  const code = applyParamsToScript(
    validator.compiledCode,
    [
      { alternative: 0, fields: [seed.txHash, seed.outputIndex] },
      providerKeyHash,
      Number(baseFee),
      cycleMs,
      Number(reserve),
    ] as Parameters<typeof applyParamsToScript>[1],
  );
  const script: PlutusScript = { code, version: "V3" };
  const scriptHash = resolveScriptHash(code, "V3");
  deployment = {
    providerAddress,
    seed,
    script,
    scriptHash,
    validatorAddress: serializePlutusScript(script, undefined, NETWORK_ID).address,
    validatorNftUnit: scriptHash + VAULT_NFT_NAME,
    reference: optionalOutputReference(
      "NEXT_PUBLIC_VALIDATOR_REFERENCE_UTXO",
      "VALIDATOR_REFERENCE_UTXO",
    ),
    baseFee,
    cycleMs,
    reserve,
  };
  return deployment;
}

export function getProviderKeyHash(): string {
  const hash = deserializeAddress(requiredEnv("APP_WALLET_ADDRESS")).pubKeyHash;
  if (!hash) throw new Error("The provider address must be key-based.");
  return hash;
}

export function lovelaceAsset(value: bigint): { unit: string; quantity: string } {
  return { unit: "lovelace", quantity: value.toString() };
}
