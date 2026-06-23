import { ethers, network, run } from "hardhat";
import * as fs from "fs";
import * as path from "path";

/**
 * Cobox NFT deployment script — BNB Smart Chain.
 *
 * Deploys the two Cobox NFT contracts to BNB Smart Chain (BSC):
 *   1. UsernameNFT    (CBXU) — on-chain identity, user-paid mints in BNB.
 *   2. EnvironmentNFT (CBXE) — creator worlds with ERC-2981 royalties.
 *
 * Run on mainnet:  npm run deploy:bsc
 * Run on testnet:  npm run deploy:bsc-testnet
 */

// Recognized BNB Smart Chain network IDs.
const BNB_CHAIN_IDS: Record<number, string> = {
  56: "BNB Smart Chain Mainnet",
  97: "BNB Smart Chain Testnet",
};

async function main() {
  const [deployer] = await ethers.getSigners();
  const chainId = Number(network.config.chainId);

  const bnbNetworkName = BNB_CHAIN_IDS[chainId];
  if (!bnbNetworkName) {
    console.warn(
      `\n⚠️  WARNING: chainId ${chainId} is not a recognized BNB Smart Chain network.\n` +
        `   Cobox contracts are intended for BNB Smart Chain (56 mainnet / 97 testnet).\n`
    );
  }

  console.log("=".repeat(64));
  console.log(`Deploying Cobox NFT contracts to ${bnbNetworkName || network.name}`);
  console.log(`Chain ID : ${chainId}`);
  console.log(`Deployer : ${deployer.address}`);
  const balance = await ethers.provider.getBalance(deployer.address);
  console.log(`Balance  : ${ethers.formatEther(balance)} BNB`);
  console.log("=".repeat(64));

  // ---- constructor params (from .env, with safe defaults) ----
  const admin = process.env.ADMIN_ADDRESS || deployer.address;
  const treasury = process.env.TREASURY_ADDRESS || deployer.address;
  const usernameMintPrice = BigInt(process.env.USERNAME_MINT_PRICE || "0");
  const environmentMintPrice = BigInt(process.env.ENVIRONMENT_MINT_PRICE || "0");

  // COBX token params
  const cobxName = process.env.COBX_NAME || "Cobox";
  const cobxSymbol = process.env.COBX_SYMBOL || "COBX";
  const cobxOwner = process.env.COBX_OWNER || deployer.address;
  const cobxInitialSupply = BigInt(process.env.COBX_INITIAL_SUPPLY || "1000000000");

  // ---- 0. COBX token ----
  console.log("\n→ Deploying COBX (ERC-20)...");
  const COBX = await ethers.getContractFactory("COBX");
  const cobx = await COBX.deploy(
    cobxName,
    cobxSymbol,
    cobxOwner,
    cobxInitialSupply
  );
  await cobx.waitForDeployment();
  const cobxAddr = await cobx.getAddress();
  console.log(`  ✓ COBX deployed: ${cobxAddr}`);

  // ---- 1. UsernameNFT ----
  console.log("\n→ Deploying UsernameNFT (CBXU)...");
  const UsernameNFT = await ethers.getContractFactory("UsernameNFT");
  const usernameNFT = await UsernameNFT.deploy(admin, treasury, usernameMintPrice);
  await usernameNFT.waitForDeployment();
  const usernameAddr = await usernameNFT.getAddress();
  console.log(`  ✓ UsernameNFT deployed: ${usernameAddr}`);

  // ---- 2. EnvironmentNFT ----
  console.log("\n→ Deploying EnvironmentNFT (CBXE)...");
  const EnvironmentNFT = await ethers.getContractFactory("EnvironmentNFT");
  const environmentNFT = await EnvironmentNFT.deploy(
    admin,
    treasury,
    environmentMintPrice
  );
  await environmentNFT.waitForDeployment();
  const environmentAddr = await environmentNFT.getAddress();
  console.log(`  ✓ EnvironmentNFT deployed: ${environmentAddr}`);

  // ---- persist deployment record ----
  const record = {
    network: bnbNetworkName || network.name,
    chainId,
    blockExplorer:
      chainId === 56
        ? "https://bscscan.com"
        : chainId === 97
        ? "https://testnet.bscscan.com"
        : "",
    deployedAt: new Date().toISOString(),
    deployer: deployer.address,
    admin,
    treasury,
    contracts: {
      COBX: {
        address: cobxAddr,
        symbol: cobxSymbol,
        standard: "ERC-20",
        initialSupply: cobxInitialSupply.toString(),
        owner: cobxOwner,
      },
      UsernameNFT: {
        address: usernameAddr,
        symbol: "CBXU",
        mintPrice: usernameMintPrice.toString(),
      },
      EnvironmentNFT: {
        address: environmentAddr,
        symbol: "CBXE",
        mintPrice: environmentMintPrice.toString(),
      },
    },
  };

  const outDir = path.join(__dirname, "..", "deployments");
  fs.mkdirSync(outDir, { recursive: true });
  const outFile = path.join(outDir, `${network.name}.json`);
  fs.writeFileSync(outFile, JSON.stringify(record, null, 2));
  console.log(`\n📝 Deployment record written to deployments/${network.name}.json`);

  console.log("\n✅ Done. Verify on BscScan with: npm run verify:bsc");
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
