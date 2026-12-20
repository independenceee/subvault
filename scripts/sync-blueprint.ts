import { copyFileSync, existsSync, mkdirSync } from "node:fs";
import { resolve } from "node:path";

// Build contract trong pool/ trước, rồi copy blueprint sang public/ để
// browser và server dùng chung một bản.
const source = resolve(process.cwd(), "validator", "plutus.json");
const targetDirectory = resolve(process.cwd(), "public", "contracts");
const target = resolve(targetDirectory, "plutus.json");

if (!existsSync(source)) {
  console.error(`Blueprint không tồn tại: ${source}. Chạy "aiken build" trong validator/ trước.`);
  process.exit(1);
}

mkdirSync(targetDirectory, { recursive: true });
copyFileSync(source, target);
console.log(`Copied Aiken blueprint to ${target}`);
