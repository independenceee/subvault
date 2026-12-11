import { readFile, writeFile } from "node:fs/promises";
import { resolve } from "node:path";
import { renderEvidenceMarkdown, type EvidenceReport } from "./preprod-evidence";

const evidencePath = resolve(process.cwd(), "test-results", "preprod-txhashes.json");
const reportPath = resolve(process.cwd(), "test-results", "preprod-txhashes.md");

const raw = await readFile(evidencePath, "utf8");
const report = JSON.parse(raw) as EvidenceReport;
await writeFile(reportPath, renderEvidenceMarkdown(report), "utf8");
