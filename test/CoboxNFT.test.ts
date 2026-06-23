import { expect } from "chai";
import { ethers } from "hardhat";

/**
 * Cobox NFT contract tests.
 *
 * These run against the in-process Hardhat EVM, which is byte-compatible
 * with BNB Smart Chain (BSC). The same bytecode is deployed to BNB Smart
 * Chain Mainnet (chainId 56) in production.
 */
describe("Cobox NFT Contracts (BNB Smart Chain)", () => {
  async function deployFixture() {
    const [admin, treasury, user, sponsor, other] = await ethers.getSigners();

    const UsernameNFT = await ethers.getContractFactory("UsernameNFT");
    const username = await UsernameNFT.deploy(admin.address, treasury.address, 0n);
    await username.waitForDeployment();

    const EnvironmentNFT = await ethers.getContractFactory("EnvironmentNFT");
    const environment = await EnvironmentNFT.deploy(
      admin.address,
      treasury.address,
      0n
    );
    await environment.waitForDeployment();

    return { username, environment, admin, treasury, user, sponsor, other };
  }

  describe("COBX (ERC-20 token)", () => {
    async function deployToken() {
      const [owner, other] = await ethers.getSigners();
      const COBX = await ethers.getContractFactory("COBX");
      const supply = 1_000_000n;
      const token = await COBX.deploy("Cobox", "COBX", owner.address, supply);
      await token.waitForDeployment();
      return { token, owner, other, supply };
    }

    it("has correct name, symbol and decimals", async () => {
      const { token } = await deployToken();
      expect(await token.name()).to.equal("Cobox");
      expect(await token.symbol()).to.equal("COBX");
      expect(await token.decimals()).to.equal(18n);
    });

    it("mints the full initial supply to the owner", async () => {
      const { token, owner, supply } = await deployToken();
      const expected = supply * 10n ** 18n;
      expect(await token.totalSupply()).to.equal(expected);
      expect(await token.balanceOf(owner.address)).to.equal(expected);
    });

    it("allows transfers between accounts", async () => {
      const { token, owner, other } = await deployToken();
      const amount = ethers.parseEther("100");
      await token.connect(owner).transfer(other.address, amount);
      expect(await token.balanceOf(other.address)).to.equal(amount);
    });

    it("has no public mint function (fixed supply)", async () => {
      const { token } = await deployToken();
      expect((token as any).mint).to.equal(undefined);
    });
  });

  describe("UsernameNFT (CBXU)", () => {
    it("has correct name and symbol", async () => {
      const { username } = await deployFixture();
      expect(await username.name()).to.equal("Cobox Username");
      expect(await username.symbol()).to.equal("CBXU");
    });

    it("lets a user mint a username to themselves", async () => {
      const { username, user } = await deployFixture();
      await username.connect(user).mintUsername("player_one", "ipfs://meta-1");
      expect(await username.balanceOf(user.address)).to.equal(1n);
      expect(await username.totalMinted()).to.equal(1n);
    });

    it("rejects an already-taken username", async () => {
      const { username, user, other } = await deployFixture();
      await username.connect(user).mintUsername("samehandle", "ipfs://a");
      await expect(
        username.connect(other).mintUsername("samehandle", "ipfs://b")
      ).to.be.revertedWithCustomError(username, "UsernameUnavailable");
    });

    it("enforces one username per wallet", async () => {
      const { username, user } = await deployFixture();
      await username.connect(user).mintUsername("first", "ipfs://a");
      await expect(
        username.connect(user).mintUsername("second", "ipfs://b")
      ).to.be.revertedWithCustomError(username, "AlreadyOwnsUsername");
    });

    it("rejects invalid characters in a username", async () => {
      const { username, user } = await deployFixture();
      await expect(
        username.connect(user).mintUsername("Bad Name!", "ipfs://x")
      ).to.be.revertedWithCustomError(username, "InvalidUsername");
    });

    it("reports availability correctly", async () => {
      const { username, user } = await deployFixture();
      expect(await username.usernameAvailable("freehandle")).to.equal(true);
      await username.connect(user).mintUsername("freehandle", "ipfs://a");
      expect(await username.usernameAvailable("freehandle")).to.equal(false);
    });

    it("blocks sponsor mints unless whitelisted", async () => {
      const { username, admin, sponsor } = await deployFixture();
      await expect(
        username.connect(admin).grantRole(await username.SPONSOR_ROLE(), sponsor.address)
      ).to.be.revertedWithCustomError(username, "SponsorNotWhitelisted");
    });
  });

  describe("EnvironmentNFT (CBXE)", () => {
    it("has correct name and symbol", async () => {
      const { environment } = await deployFixture();
      expect(await environment.name()).to.equal("Cobox Environment");
      expect(await environment.symbol()).to.equal("CBXE");
    });

    it("mints an environment with royalties (ERC-2981)", async () => {
      const { environment, user } = await deployFixture();
      const tx = await environment
        .connect(user)
        .mintEnvironment("world-001", 500, "ipfs://env-1"); // 5% royalty
      await tx.wait();

      expect(await environment.balanceOf(user.address)).to.equal(1n);

      const [receiver, amount] = await environment.royaltyInfo(1, 10_000);
      expect(receiver).to.equal(user.address);
      expect(amount).to.equal(500n); // 5% of 10,000
    });

    it("rejects royalty above the cap", async () => {
      const { environment, user } = await deployFixture();
      await expect(
        environment.connect(user).mintEnvironment("world-x", 6000, "ipfs://x")
      ).to.be.revertedWithCustomError(environment, "RoyaltyTooHigh");
    });

    it("prevents duplicate externalId", async () => {
      const { environment, user, other } = await deployFixture();
      await environment.connect(user).mintEnvironment("dup-id", 0, "ipfs://a");
      await expect(
        environment.connect(other).mintEnvironment("dup-id", 0, "ipfs://b")
      ).to.be.revertedWithCustomError(environment, "ExternalIdTaken");
    });
  });

  describe("Treasury (revenue sweep)", () => {
    it("collects paid mints and sweeps to treasury", async () => {
      const [admin, treasury, user] = await ethers.getSigners();
      const UsernameNFT = await ethers.getContractFactory("UsernameNFT");
      const price = ethers.parseEther("0.01");
      const username = await UsernameNFT.deploy(
        admin.address,
        treasury.address,
        price
      );
      await username.waitForDeployment();

      await username
        .connect(user)
        .mintUsername("payer", "ipfs://a", { value: price });

      expect(await username.pendingTreasuryWithdrawals()).to.equal(price);

      const before = await ethers.provider.getBalance(treasury.address);
      await username.connect(user).withdrawTreasury();
      const after = await ethers.provider.getBalance(treasury.address);

      expect(after - before).to.equal(price);
      expect(await username.pendingTreasuryWithdrawals()).to.equal(0n);
    });

    it("rejects incorrect payment", async () => {
      const [admin, treasury, user] = await ethers.getSigners();
      const UsernameNFT = await ethers.getContractFactory("UsernameNFT");
      const price = ethers.parseEther("0.01");
      const username = await UsernameNFT.deploy(
        admin.address,
        treasury.address,
        price
      );
      await username.waitForDeployment();

      await expect(
        username.connect(user).mintUsername("u", "ipfs://a", {
          value: ethers.parseEther("0.005"),
        })
      ).to.be.revertedWithCustomError(username, "IncorrectPayment");
    });
  });
});
