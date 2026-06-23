import { run, network } from "hardhat";
import * as fs from "fs";
import * as path from "path";

/**
 * Verify deployed Cobox NFT contracts on BscScan (BNB Smart Chain explorer).
 *
 * Reads the deployment record produced by scripts/deploy.ts and submits
 * source verification to BscScan for the active BNB Smart Chain network.
 *
 *   npm run verify:bsc          # BNB Smart Chain Mainnet (56)
 *   npm run verify:bsc-testnet  # BNB Smart Chain Testnet (97)
 */
async function main() {
  const recordPath = path.join(
    __dirname,
    "..",
    "deployments",
    `${network.name}.json`
  );

  if (!fs.existsSync(recordPath)) {
    throw new Error(
      `No deployment record found at deployments/${network.name}.json. Deploy first.`
    );
  }

  const record = JSON.parse(fs.readFileSync(recordPath, "utf8"));
  const { admin, treasury, contracts } = record;

  console.log(`Verifying Cobox contracts on ${record.network} (BscScan)...\n`);

  // COBX
  if (contracts.COBX) {
    console.log("→ Verifying COBX...");
    await run("verify:verify", {
      address: contracts.COBX.address,
      constructorArguments: [
        contracts.COBX.symbol === "COBX" ? "Cobox" : contracts.COBX.symbol,
        contracts.COBX.symbol,
        contracts.COBX.owner,
        contracts.COBX.initialSupply,
      ],
    }).catch((e) => console.log(`  (skip) ${e.message}`));
  }

  // UsernameNFT
  console.log("→ Verifying UsernameNFT...");
  await run("verify:verify", {
    address: contracts.UsernameNFT.address,
    constructorArguments: [admin, treasury, contracts.UsernameNFT.mintPrice],
  }).catch((e) => console.log(`  (skip) ${e.message}`));

  // EnvironmentNFT
  console.log("→ Verifying EnvironmentNFT...");
  await run("verify:verify", {
    address: contracts.EnvironmentNFT.address,
    constructorArguments: [admin, treasury, contracts.EnvironmentNFT.mintPrice],
  }).catch((e) => console.log(`  (skip) ${e.message}`));

  console.log("\n✅ Verification complete. View on " + record.blockExplorer);
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
