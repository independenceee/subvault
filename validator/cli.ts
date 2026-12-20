import { MeshWallet } from "@meshsdk/core";
import { getDeployment, getProvider } from "../src/lib/validator/config";
import { fetchValidator } from "../src/lib/validator/state";
import {
  cancel,
  charge,
  deployReferenceScript,
  feeForCycle,
  initializeValidator,
  subscribe,
  tierForCycles,
  topUp,
} from "../src/lib/validator/transactions";

// CLI quản lý pool: bun src/cli.ts <command> [args]
// Dùng mnemonic trong APP_MNEMONIC (chỉ testnet).

async function wallet(): Promise<MeshWallet> {
  const mnemonic = process.env.APP_MNEMONIC?.trim();
  if (!mnemonic) throw new Error("APP_MNEMONIC is required.");
  const meshWallet = new MeshWallet({
    accountIndex: 0,
    networkId: 0,
    fetcher: getProvider(),
    submitter: getProvider(),
    key: { type: "mnemonic", words: mnemonic.split(/\s+/) },
  });
  await meshWallet.init();
  return meshWallet;
}

async function status(): Promise<void> {
  const deployment = await getDeployment();
  const pool = await fetchValidator();
  console.log(`pool address : ${deployment.validatorAddress}`);
  console.log(`script hash  : ${deployment.scriptHash}`);
  console.log(`reference    : ${deployment.reference ? `${deployment.reference.txHash}#${deployment.reference.outputIndex}` : "inline script"}`);
  if (!pool) {
    console.log("pool         : not initialized");
    return;
  }
  console.log(`pool lovelace: ${pool.lovelace}`);
  console.log(`next id      : ${pool.state.nextId}`);
  console.log("");
  console.log("id  owner(8)  balance     cycles tier    next_charge_at");
  for (const member of pool.state.members) {
    console.log(
      `${String(member.id).padEnd(3)} ${member.owner.slice(0, 8)}   ${String(member.balance).padEnd(11)} ${String(member.paidCycles).padEnd(6)} ${tierForCycles(member.paidCycles).padEnd(7)} ${member.nextChargeAt} (${new Date(member.nextChargeAt).toISOString()})`,
    );
  }
  console.log("");
  console.log(`next fee (member mới): ${feeForCycle(deployment.baseFee, pool.state.members.at(-1)?.paidCycles ?? 0)}`);
}

async function main(): Promise<void> {
  const [command, ...args] = process.argv.slice(2);
  const meshWallet = command === "status" ? undefined : await wallet();
  switch (command) {
    case "status":
      return status();
    case "deploy-ref":
      return void console.log(await deployReferenceScript(meshWallet!));
    case "init":
      return void console.log(await initializeValidator(meshWallet!));
    case "subscribe":
      if (!args[0]) throw new Error("Usage: subscribe <depositAda>");
      return void console.log(await subscribe(meshWallet!, args[0]));
    case "topup":
      if (!args[0] || !args[1]) throw new Error("Usage: topup <memberId> <amountAda>");
      return void console.log(await topUp(meshWallet!, Number(args[0]), args[1]));
    case "charge": {
      const ids = args.map(Number);
      if (!ids.length) throw new Error("Usage: charge <memberId...>");
      return void console.log(await charge(meshWallet!, ids));
    }
    case "cancel":
      if (!args[0]) throw new Error("Usage: cancel <memberId>");
      return void console.log(await cancel(meshWallet!, Number(args[0])));
    default:
      throw new Error("Commands: status | deploy-ref | init | subscribe | topup | charge | cancel");
  }
}

main().catch((error) => {
  console.error(error instanceof Error ? error.message : error);
  process.exit(1);
});
