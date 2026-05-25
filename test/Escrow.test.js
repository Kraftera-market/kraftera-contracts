const { expect } = require("chai");
const { ethers } = require("hardhat");

describe("KrafteraEscrow", function () {
  let krafteraMarketplace;
  let krafteraToken;
  let royaltyEngine;
  let disputeResolver;
  let escrow;
  let loyaltyPoints;

  let owner;
  let buyer;
  let seller;
  let arbitrator;
  let feeRecipient;

  let mockNFT;
  let mockERC20;

  const ZERO_ADDRESS = "0x0000000000000000000000000000000000000000";

  before(async function () {
    [owner, buyer, seller, arbitrator, feeRecipient] = await ethers.getSigners();

    // Deploy mock NFT
    const MockERC721 = await ethers.getContractFactory("contracts/test/MockERC721.sol:MockERC721");
    mockNFT = await MockERC721.deploy("Mock NFT", "MNFT");
    await mockNFT.deployed();

    // Deploy mock ERC20
    const MockERC20 = await ethers.getContractFactory("contracts/test/MockERC20.sol:MockERC20");
    mockERC20 = await MockERC20.deploy("Mock USDC", "USDC", 6);
    await mockERC20.deployed();

    // Deploy KrafteraToken
    const KrafteraToken = await ethers.getContractFactory("KrafteraToken");
    krafteraToken = await KrafteraToken.deploy();
    await krafteraToken.deployed();

    // Deploy RoyaltyEngine
    const RoyaltyEngine = await ethers.getContractFactory("RoyaltyEngine");
    royaltyEngine = await RoyaltyEngine.deploy();
    await royaltyEngine.deployed();

    // Deploy DisputeResolver
    const DisputeResolver = await ethers.getContractFactory("KrafteraDisputeResolver");
    disputeResolver = await DisputeResolver.deploy();
    await disputeResolver.deployed();

    // Deploy Escrow
    const Escrow = await ethers.getContractFactory("KrafteraEscrow");
    escrow = await Escrow.deploy(disputeResolver.address, feeRecipient.address);
    await escrow.deployed();

    // Deploy LoyaltyPoints
    const LoyaltyPoints = await ethers.getContractFactory("LoyaltyPoints");
    loyaltyPoints = await LoyaltyPoints.deploy();
    await loyaltyPoints.deployed();

    // Deploy Marketplace
    const KrafteraMarketplace = await ethers.getContractFactory("KrafteraMarketplace");
    krafteraMarketplace = await KrafteraMarketplace.deploy(
      feeRecipient.address,
      krafteraToken.address,
      royaltyEngine.address
    );
    await krafteraMarketplace.deployed();

    // Setup
    await krafteraMarketplace.setEscrowContract(escrow.address);
    await disputeResolver.grantRole(await disputeResolver.ARBITRATOR_ROLE(), arbitrator.address);

    // Mint NFTs
    await mockNFT.mint(seller.address, 1);
    await mockNFT.mint(seller.address, 2);

    // Mint ERC20 for buyer
    await mockERC20.mint(buyer.address, ethers.utils.parseUnits("10000", 6));
    await mockERC20.connect(buyer).approve(escrow.address, ethers.utils.parseUnits("10000", 6));
  });

  describe("Create Escrow", function () {
    it("Should create escrow for high-value transaction", async function () {
      const amount = ethers.utils.parseEther("10.0");
      const deadline = Math.floor(Date.now() / 1000) + 7 * 24 * 60 * 60;

      await expect(escrow.connect(buyer).createEscrow(
        seller.address,
        mockNFT.address,
        1,
        1, // ERC721
        amount,
        ZERO_ADDRESS,
        deadline,
        ethers.constants.HashZero
      )).to.emit(escrow, "EscrowCreated");

      const userEscrows = await escrow.getUserEscrows(buyer.address);
      expect(userEscrows.length).to.equal(1);
    });

    it("Should fail with zero amount", async function () {
      const deadline = Math.floor(Date.now() / 1000) + 7 * 24 * 60 * 60;

      await expect(escrow.connect(buyer).createEscrow(
        seller.address,
        mockNFT.address,
        1,
        1,
        0,
        ZERO_ADDRESS,
        deadline,
        ethers.constants.HashZero
      )).to.be.revertedWith("Invalid amount");
    });

    it("Should fail with invalid deadline", async function () {
      const deadline = Math.floor(Date.now() / 1000) + 30 * 60; // 30 minutes

      await expect(escrow.connect(buyer).createEscrow(
        seller.address,
        mockNFT.address,
        1,
        1,
        ethers.utils.parseEther("10.0"),
        ZERO_ADDRESS,
        deadline,
        ethers.constants.HashZero
      )).to.be.revertedWith("Invalid deadline");
    });
  });

  describe("Fund Escrow", function () {
    let escrowId;

    beforeEach(async function () {
      const deadline = Math.floor(Date.now() / 1000) + 7 * 24 * 60 * 60;

      const tx = await escrow.connect(buyer).createEscrow(
        seller.address,
        mockNFT.address,
        1,
        1,
        ethers.utils.parseEther("10.0"),
        ZERO_ADDRESS,
        deadline,
        ethers.constants.HashZero
      );

      const receipt = await tx.wait();
      const event = receipt.events.find(e => e.event === "EscrowCreated");
      escrowId = event.args.escrowId;
    });

    it("Should fund escrow with native token", async function () {
      await expect(escrow.connect(buyer).fundEscrow(escrowId, {
        value: ethers.utils.parseEther("10.0")
      })).to.emit(escrow, "EscrowFunded");

      const escrowData = await escrow.escrowTransactions(escrowId);
      expect(escrowData.status).to.equal(1); // Funded
    });

    it("Should fail if not buyer", async function () {
      await expect(escrow.connect(seller).fundEscrow(escrowId, {
        value: ethers.utils.parseEther("10.0")
      })).to.be.revertedWith("Not buyer");
    });

    it("Should fail with incorrect amount", async function () {
      await expect(escrow.connect(buyer).fundEscrow(escrowId, {
        value: ethers.utils.parseEther("5.0")
      })).to.be.reverted;
    });

    it("Should fund escrow with ERC20 token", async function () {
      // Create escrow with ERC20
      const deadline = Math.floor(Date.now() / 1000) + 7 * 24 * 60 * 60;
      const amount = ethers.utils.parseUnits("1000", 6);

      const tx = await escrow.connect(buyer).createEscrow(
        seller.address,
        mockNFT.address,
        2,
        1,
        amount,
        mockERC20.address,
        deadline,
        ethers.constants.HashZero
      );

      const receipt = await tx.wait();
      const event = receipt.events.find(e => e.event === "EscrowCreated");
      const newEscrowId = event.args.escrowId;

      await expect(escrow.connect(buyer).fundEscrow(newEscrowId))
        .to.emit(escrow, "EscrowFunded");
    });
  });

  describe("Release Escrow", function () {
    let escrowId;

    beforeEach(async function () {
      const deadline = Math.floor(Date.now() / 1000) + 7 * 24 * 60 * 60;

      const tx = await escrow.connect(buyer).createEscrow(
        seller.address,
        mockNFT.address,
        1,
        1,
        ethers.utils.parseEther("10.0"),
        ZERO_ADDRESS,
        deadline,
        ethers.constants.HashZero
      );

      const receipt = await tx.wait();
      const event = receipt.events.find(e => e.event === "EscrowCreated");
      escrowId = event.args.escrowId;

      await escrow.connect(buyer).fundEscrow(escrowId, {
        value: ethers.utils.parseEther("10.0")
      });
    });

    it("Should release escrow to seller", async function () {
      const sellerBalanceBefore = await ethers.provider.getBalance(seller.address);

      await escrow.connect(buyer).releaseEscrow(escrowId);

      const escrowData = await escrow.escrowTransactions(escrowId);
      expect(escrowData.status).to.equal(2); // Released

      const sellerBalanceAfter = await ethers.provider.getBalance(seller.address);
      expect(sellerBalanceAfter).to.be.gt(sellerBalanceBefore);
    });

    it("Should allow resolver to release", async function () {
      await escrow.connect(arbitrator).releaseEscrow(escrowId);

      const escrowData = await escrow.escrowTransactions(escrowId);
      expect(escrowData.status).to.equal(2);
    });

    it("Should fail if unauthorized", async function () {
      await expect(escrow.connect(seller).releaseEscrow(escrowId))
        .to.be.revertedWith("Unauthorized");
    });
  });

  describe("Dispute Resolution", function () {
    let escrowId;

    beforeEach(async function () {
      const deadline = Math.floor(Date.now() / 1000) + 7 * 24 * 60 * 60;

      const tx = await escrow.connect(buyer).createEscrow(
        seller.address,
        mockNFT.address,
        1,
        1,
        ethers.utils.parseEther("10.0"),
        ZERO_ADDRESS,
        deadline,
        ethers.constants.HashZero
      );

      const receipt = await tx.wait();
      const event = receipt.events.find(e => e.event === "EscrowCreated");
      escrowId = event.args.escrowId;

      await escrow.connect(buyer).fundEscrow(escrowId, {
        value: ethers.utils.parseEther("10.0")
      });
    });

    it("Should create dispute", async function () {
      await expect(escrow.connect(buyer).disputeEscrow(escrowId, "Item not as described"))
        .to.emit(escrow, "EscrowDisputed");

      const escrowData = await escrow.escrowTransactions(escrowId);
      expect(escrowData.status).to.equal(4); // Disputed
      expect(escrowData.disputeId).to.be.gt(0);
    });

    it("Should allow both parties to dispute", async function () {
      await escrow.connect(seller).disputeEscrow(escrowId, "Buyer not responding");

      const escrowData = await escrow.escrowTransactions(escrowId);
      expect(escrowData.status).to.equal(4);
    });

    it("Should not dispute if not funded", async function () {
      // Create new escrow without funding
      const deadline = Math.floor(Date.now() / 1000) + 7 * 24 * 60 * 60;

      const tx = await escrow.connect(buyer).createEscrow(
        seller.address,
        mockNFT.address,
        2,
        1,
        ethers.utils.parseEther("5.0"),
        ZERO_ADDRESS,
        deadline,
        ethers.constants.HashZero
      );

      const receipt = await tx.wait();
      const event = receipt.events.find(e => e.event === "EscrowCreated");
      const newEscrowId = event.args.escrowId;

      await expect(escrow.connect(buyer).disputeEscrow(newEscrowId, "Test dispute"))
        .to.be.revertedWith("Invalid status");
    });
  });

  describe("Escrow Fee", function () {
    it("Should deduct escrow fee correctly", async function () {
      const deadline = Math.floor(Date.now() / 1000) + 7 * 24 * 60 * 60;
      const amount = ethers.utils.parseEther("100.0");

      const tx = await escrow.connect(buyer).createEscrow(
        seller.address,
        mockNFT.address,
        1,
        1,
        amount,
        ZERO_ADDRESS,
        deadline,
        ethers.constants.HashZero
      );

      const receipt = await tx.wait();
      const event = receipt.events.find(e => e.event === "EscrowCreated");
      const escrowId = event.args.escrowId;

      const feeBasisPoints = await escrow.escrowFeeBasisPoints();
      const feeAmount = amount.mul(feeBasisPoints).div(10000);
      const escrowAmount = amount.sub(feeAmount);

      const feeRecipientBalanceBefore = await ethers.provider.getBalance(feeRecipient.address);

      await escrow.connect(buyer).fundEscrow(escrowId, { value: amount });
      await escrow.connect(buyer).releaseEscrow(escrowId);

      const feeRecipientBalanceAfter = await ethers.provider.getBalance(feeRecipient.address);
      expect(feeRecipientBalanceAfter.sub(feeRecipientBalanceBefore)).to.equal(feeAmount);
    });
  });
});
