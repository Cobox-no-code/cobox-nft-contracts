import { HardhatUserConfig } from "hardhat/config";
import "@nomicfoundation/hardhat-toolbox";
import * as dotenv from "dotenv";

dotenv.config();

const DEPLOYER_PRIVATE_KEY = process.env.DEPLOYER_PRIVATE_KEY || "";
const BSCSCAN_API_KEY = process.env.BSCSCAN_API_KEY || "";

/**
 * Cobox NFT Contracts — Hardhat configuration.
 *
 * This project is built for and deployed on the BNB Chain ecosystem.
 * BNB Smart Chain (BSC) Mainnet (chainId 56) is the PRIMARY production network.
 * BSC Testnet (chainId 97) is used for staging.
 *
 * RPC endpoints below point explicitly at BNB Smart Chain nodes.
 */
const config: HardhatUserConfig = {
  solidity: {
    version: "0.8.24",
    settings: {
      optimizer: {
        enabled: true,
        runs: 200,
      },
      evmVersion: "paris", // BNB Smart Chain compatible EVM target
    },
  },

  defaultNetwork: "hardhat",

  networks: {
    // ------------------------------------------------------------------ //
    //          BNB Smart Chain Mainnet — PRIMARY production target        //
    // ------------------------------------------------------------------ //
    bscMainnet: {
      url: process.env.BSC_MAINNET_RPC || "https://bsc-dataseed.bnbchain.org",
      chainId: 56,
      accounts: DEPLOYER_PRIVATE_KEY ? [DEPLOYER_PRIVATE_KEY] : [],
    },

    // ------------------------------------------------------------------ //
    //              BNB Smart Chain Testnet — staging network              //
    // ------------------------------------------------------------------ //
    bscTestnet: {
      url:
        process.env.BSC_TESTNET_RPC ||
        "https://data-seed-prebsc-1-s1.bnbchain.org:8545",
      chainId: 97,
      accounts: DEPLOYER_PRIVATE_KEY ? [DEPLOYER_PRIVATE_KEY] : [],
    },

    hardhat: {
      chainId: 31337,
    },
  },

  // BscScan verification for BNB Smart Chain Mainnet + Testnet.
  etherscan: {
    apiKey: {
      bsc: BSCSCAN_API_KEY,
      bscTestnet: BSCSCAN_API_KEY,
    },
    customChains: [
      {
        network: "bsc",
        chainId: 56,
        urls: {
          apiURL: "https://api.bscscan.com/api",
          browserURL: "https://bscscan.com",
        },
      },
      {
        network: "bscTestnet",
        chainId: 97,
        urls: {
          apiURL: "https://api-testnet.bscscan.com/api",
          browserURL: "https://testnet.bscscan.com",
        },
      },
    ],
  },

  gasReporter: {
    enabled: process.env.REPORT_GAS === "true",
    currency: "USD",
    token: "BNB", // Gas is paid in BNB on BNB Smart Chain
  },

  paths: {
    sources: "./contracts",
    tests: "./test",
    cache: "./cache",
    artifacts: "./artifacts",
  },
};

export default config;
