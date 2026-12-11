import { mkdir, readFile, writeFile } from "node:fs/promises";
import { resolve } from "node:path";

export type EvidenceKey =
  | "initializeRegistry"
  | "subscribe"
  | "topUp"
  | "cancel"
  | "chargeOnTime"
  | "collectSingle"
  | "chargeLate"
  | "batchCollect";

export type TransactionEvidence = {
  txHash: string | null;
  feeLovelace: string | null;
  exUnits: {
    memory: string | null;
    cpu: string | null;
  };
  confirmedAt: string | null;
  explorerUrl: string | null;
  note: string;
};

export type EvidenceReport = {
  network: "preprod";
  updatedAt: string | null;
  transactions: Record<EvidenceKey, TransactionEvidence>;
};

const evidencePath = resolve(process.cwd(), "test-results", "preprod-txhashes.json");
const reportPath = resolve(process.cwd(), "test-results", "preprod-txhashes.md");

const emptyEvidence = (note: string): TransactionEvidence => ({
  txHash: null,
  feeLovelace: null,
  exUnits: { memory: null, cpu: null },
  confirmedAt: null,
  explorerUrl: null,
  note,
});

export const initialEvidence: EvidenceReport = {
  network: "preprod",
  updatedAt: null,
  transactions: {
    initializeRegistry: emptyEvidence("Seed one-shot"),
    subscribe: emptyEvidence("Đúng 10 ADA kỳ 1"),
    topUp: emptyEvidence("Không đổi datum"),
    cancel: emptyEvidence("Burn cặp 100/222"),
    chargeOnTime: emptyEvidence("Có ít nhất một lần chạm tier giảm giá"),
    collectSingle: emptyEvidence("Subscribe rồi collect đúng 1 vault"),
    chargeLate: emptyEvidence("Chỉ thu 1 kỳ"),
    batchCollect: emptyEvidence("Chính xác 3 vault"),
  },
};

async function loadEvidence(): Promise<EvidenceReport> {
  try {
    const raw = await readFile(evidencePath, "utf8");
    return JSON.parse(raw) as EvidenceReport;
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === "ENOENT") return initialEvidence;
    throw error;
  }
}

export function renderEvidenceMarkdown(report: EvidenceReport): string {
  const rows = Object.entries(report.transactions)
    .map(([key, evidence]) => {
      const txHash = evidence.txHash ?? "_chờ xác nhận_";
      const fee = evidence.feeLovelace ?? "_chờ xác nhận_";
      const exUnits =
        evidence.exUnits.memory && evidence.exUnits.cpu
          ? `${evidence.exUnits.memory}/${evidence.exUnits.cpu}`
          : "_chờ xác nhận_";
      return `| ${key} | ${txHash} | ${fee} | ${exUnits} | ${evidence.note} |`;
    })
    .join("\n");

  return `# Preprod transaction evidence

Tệp này được tạo tự động bởi integration test. Không điền hash giả hoặc hash
từ giao dịch không thuộc dự án.

| Giao dịch | TxHash | Fee (lovelace) | ExUnits (mem/cpu) | Ghi chú |
| --- | --- | ---: | ---: | --- |
${rows}

Cập nhật lần cuối: ${report.updatedAt ?? "_chờ xác nhận_"}
`;
}

export async function recordEvidence(
  key: EvidenceKey,
  evidence: Omit<TransactionEvidence, "note">,
): Promise<void> {
  const report = await loadEvidence();
  report.updatedAt = new Date().toISOString();
  report.transactions[key] = {
    ...evidence,
    note: report.transactions[key]?.note ?? initialEvidence.transactions[key].note,
  };

  await mkdir(resolve(process.cwd(), "test-results"), { recursive: true });
  await writeFile(evidencePath, `${JSON.stringify(report, null, 2)}\n`, "utf8");
  await writeFile(reportPath, renderEvidenceMarkdown(report), "utf8");
}
