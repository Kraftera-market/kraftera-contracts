const { expect } = require("chai");
const { ethers } = require("hardhat");

describe("KrafteraMarketplace", function () {
  let krafteraMarketplace;
  let krafteraToken;
  let royaltyEngine;
  let disputeResolver;
  let escrow;
  let loyaltyPoints;

  let owner;
  let seller;
  let buyer;
  let referrer;
  let moderator;
  let feeRecipient;

  let mockNFT;
  let mockERC20;

  const platformFee = 250; // 2.5%
  const ZERO_ADDRESS = "0x0000000000000000000000000000000000000000";

  before(async function () {
    [owner, seller, buyer, referrer, moderator, feeRecipient] = await ethers.getSigners();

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

    // Setup roles
    await krafteraToken.grantMinterRole(krafteraMarketplace.address);
    await loyaltyPoints.grantRole(await loyaltyPoints.MINTER_ROLE(), krafteraMarketplace.address);
    await krafteraMarketplace.setEscrowContract(escrow.address);

    // Mint NFTs for testing
    await mockNFT.mint(seller.address, 1);
    await mockNFT.mint(seller.address, 2);
    await mockNFT.mint(seller.address, 3);

    // Mint ERC20 tokens for buyer
    await mockERC20.mint(buyer.address, ethers.utils.parseUnits("10000", 6));
  });

  describe("Deployment", function () {
    it("Should set correct initial values", async function () {
      expect(await krafteraMarketplace.platformFeeBasisPoints()).to.equal(250);
      expect(await krafteraMarketplace.feeRecipient()).to.equal(feeRecipient.address);
      expect(await krafteraMarketplace.hasRole(await krafteraMarketplace.ADMIN_ROLE(), owner.address)).to.be.true;
    });

    it("Should have 5 default categories", async function () {
      const categories = await krafteraMarketplace.activeCategories();
      expect(categories.length).to.equal(5);
    });
  });

  describe("Create Listing", function () {
    it("Should create a valid listing", async function () {
      const price = ethers.utils.parseEther("0.1");
      const duration = 7 * 24 * 60 * 60; // 7 days
      const categoryId = 1;

      await mockNFT.connect(seller).approve(krafteraMarketplace.address, 1);

      await expect(krafteraMarketplace.connect(seller).createListing(
        mockNFT.address,
        1,
        1, // ERC721
        1,
        price,
        ZERO_ADDRESS,
        duration,
        categoryId
      )).to.emit(krafteraMarketplace, "ListingCreated");

      const listings = await krafteraMarketplace.getUserListings(seller.address);
      expect(listings.length).to.equal(1);
    });

    it("Should fail with invalid price", async function () {
      await mockNFT.connect(seller).approve(krafteraMarketplace.address, 2);

      await expect(krafteraMarketplace.connect(seller).createListing(
        mockNFT.address,
        2,
        1,
        1,
        0, // Zero price
        ZERO_ADDRESS,
        7 * 24 * 60 * 60,
        1
      )).to.be.revertedWith("Price must be greater than 0");
    });

    it("Should fail with invalid duration", async function () {
      await expect(krafteraMarketplace.connect(seller).createListing(
        mockNFT.address,
        3,
        1,
        1,
        ethers.utils.parseEther("0.1"),
        ZERO_ADDRESS,
        30 * 60, // 30 minutes (too short)
        1
      )).to.be.revertedWith("Invalid duration");
    });

    it("Should fail if not approved", async function () {
      // Don't approve
      await expect(krafteraMarketplace.connect(seller).createListing(
        mockNFT.address,
        1,
        1,
        1,
        ethers.utils.parseEther("0.1"),
        ZERO_ADDRESS,
        7 * 24 * 60 * 60,
        1
      )).to.be.reverted;
    });
  });

  describe("Purchase Item", function () {
    let listingId;

    beforeEach(async function () {
      // Create a new listing for each test
      await mockNFT.mint(seller.address, 10);
      await mockNFT.connect(seller).approve(krafteraMarketplace.address, 10);

      const tx = await krafteraMarketplace.connect(seller).createListing(
        mockNFT.address,
        10,
        1,
        1,
        ethers.utils.parseEther("0.1"),
        ZERO_ADDRESS,
        7 * 24 * 60 * 60,
        1
      );

      const receipt = await tx.wait();
      const event = receipt.events.find(e => e.event === "ListingCreated");
      listingId = event.args.listingId;
    });

    it("Should purchase item with native token", async function () {
      const purchaseAmount = ethers.utils.parseEther("0.1");

      await expect(krafteraMarketplace.connect(buyer).purchaseItem(
        listingId,
        ethers.constants.HashZero,
        { value: purchaseAmount }
      )).to.emit(krafteraMarketplace, "SaleCompleted");

      // Verify NFT ownership transferred
      expect(await mockNFT.ownerOf(10)).to.equal(buyer.address);
    });

    it("Should fail with insufficient payment", async function () {
      await expect(krafteraMarketplace.connect(buyer).purchaseItem(
        listingId,
        ethers.constants.HashZero,
        { value: ethers.utils.parseEther("0.05") }
      )).to.be.reverted;
    });

    it("Should fail for inactive listing", async function () {
      await krafteraMarketplace.connect(seller).cancelListing(listingId);

      await expect(krafteraMarketplace.connect(buyer).purchaseItem(
        listingId,
        ethers.constants.HashZero,
        { value: ethers.utils.parseEther("0.1") }
      )).to.be.revertedWith("Listing not active");
    });
  });

  describe("Purchase with Referral", function () {
    let listingId;
    let referralCode;

    beforeEach(async function () {
      await mockNFT.mint(seller.address, 20);
      await mockNFT.connect(seller).approve(krafteraMarketplace.address, 20);

      const tx = await krafteraMarketplace.connect(seller).createListing(
        mockNFT.address,
        20,
        1,
        1,
        ethers.utils.parseEther("1.0"),
        ZERO_ADDRESS,
        7 * 24 * 60 * 60,
        1
      );

      const receipt = await tx.wait();
      const event = receipt.events.find(e => e.event === "ListingCreated");
      listingId = event.args.listingId;

      // Create referral code (simplified - in production would be off-chain)
      referralCode = ethers.utils.formatBytes32String(referrer.address.slice(2));
    });

    it("Should process referral rewards", async function () {
      const initialReferrerCount = await krafteraMarketplace.referralCount(referrer.address);

      await krafteraMarketplace.connect(buyer).purchaseItem(
        listingId,
        referralCode,
        { value: ethers.utils.parseEther("1.0") }
      );

      const finalReferrerCount = await krafteraMarketplace.referralCount(referrer.address);
      expect(finalReferrerCount).to.equal(initialReferrerCount.add(1));
    });

    it("Should not allow duplicate referral usage", async function () {
      await krafteraMarketplace.connect(buyer).purchaseItem(
        listingId,
        referralCode,
        { value: ethers.utils.parseEther("1.0") }
      );

      // Create another listing for second purchase
      await mockNFT.mint(seller.address, 21);
      await mockNFT.connect(seller).approve(krafteraMarketplace.address, 21);

      const tx2 = await krafteraMarketplace.connect(seller).createListing(
        mockNFT.address,
        21,
        1,
        1,
        ethers.utils.parseEther("1.0"),
        ZERO_ADDRESS,
        7 * 24 * 60 * 60,
        1
      );

      const receipt2 = await tx2.wait();
      const event2 = receipt2.events.find(e => e.event === "ListingCreated");
      const listingId2 = event2.args.listingId;

      await expect(krafteraMarketplace.connect(buyer).purchaseItem(
        listingId2,
        referralCode,
        { value: ethers.utils.parseEther("1.0") }
      )).to.be.reverted;
    });
  });

  describe("Cancel Listing", function () {
    let listingId;

    beforeEach(async function () {
      await mockNFT.mint(seller.address, 30);
      await mockNFT.connect(seller).approve(krafteraMarketplace.address, 30);

      const tx = await krafteraMarketplace.connect(seller).createListing(
        mockNFT.address,
        30,
        1,
        1,
        ethers.utils.parseEther("0.1"),
        ZERO_ADDRESS,
        7 * 24 * 60 * 60,
        1
      );

      const receipt = await tx.wait();
      const event = receipt.events.find(e => e.event === "ListingCreated");
      listingId = event.args.listingId;
    });

    it("Should cancel listing and return NFT", async function () {
      expect(await mockNFT.ownerOf(30)).to.equal(krafteraMarketplace.address);

      await krafteraMarketplace.connect(seller).cancelListing(listingId);

      expect(await mockNFT.ownerOf(30)).to.equal(seller.address);

      const listings = await krafteraMarketplace.getUserListings(seller.address);
      expect(listings.length).to.equal(0);
    });

    it("Should fail if not seller", async function () {
      await expect(krafteraMarketplace.connect(buyer).cancelListing(listingId))
        .to.be.revertedWith("Not seller");
    });
  });

  describe("Royalty Management", function () {
    let listingId;
    const royaltyBasisPoints = 500; // 5%

    beforeEach(async function () {
      // Set royalty for collection
      await royaltyEngine.connect(owner).setDefaultRoyalty(
        mockNFT.address,
        seller.address,
        royaltyBasisPoints
      );

      await mockNFT.mint(seller.address, 40);
      await mockNFT.connect(seller).approve(krafteraMarketplace.address, 40);

      const tx = await krafteraMarketplace.connect(seller).createListing(
        mockNFT.address,
        40,
        1,
        1,
        ethers.utils.parseEther("1.0"),
        ZERO_ADDRESS,
        7 * 24 * 60 * 60,
        1
      );

      const receipt = await tx.wait();
      const event = receipt.events.find(e => e.event === "ListingCreated");
      listingId = event.args.listingId;
    });

    it("Should distribute royalties correctly", async function () {
      const sellerBalanceBefore = await ethers.provider.getBalance(seller.address);
      const royaltyReceiverBalanceBefore = await ethers.provider.getBalance(seller.address);

      await krafteraMarketplace.connect(buyer).purchaseItem(
        listingId,
        ethers.constants.HashZero,
        { value: ethers.utils.parseEther("1.0") }
      );

      // Check royalty received (simplified check)
      const sellerBalanceAfter = await ethers.provider.getBalance(seller.address);
      expect(sellerBalanceAfter).to.be.gt(sellerBalanceBefore);
    });
  });

  describe("Admin Functions", function () {
    it("Should update platform fee", async function () {
      const newFee = 300; // 3%
      await krafteraMarketplace.connect(owner).updatePlatformFee(newFee);
      expect(await krafteraMarketplace.platformFeeBasisPoints()).to.equal(newFee);
    });

    it("Should prevent non-admin from updating fee", async function () {
      await expect(krafteraMarketplace.connect(seller).updatePlatformFee(300))
        .to.be.reverted;
    });

    it("Should not allow fee above max", async function () {
      await expect(krafteraMarketplace.connect(owner).updatePlatformFee(1500))
        .to.be.revertedWith("Fee too high");
    });

    it("Should pause and unpause marketplace", async function () {
      await krafteraMarketplace.connect(owner).pause();
      expect(await krafteraMarketplace.paused()).to.be.true;

      await expect(krafteraMarketplace.connect(seller).createListing(
        mockNFT.address,
        100,
        1,
        1,
        ethers.utils.parseEther("0.1"),
        ZERO_ADDRESS,
        7 * 24 * 60 * 60,
        1
      )).to.be.revertedWith("Pausable: paused");

      await krafteraMarketplace.connect(owner).unpause();
      expect(await krafteraMarketplace.paused()).to.be.false;
    });
  });

  describe("Category Management", function () {
    it("Should have valid categories", async function () {
      const categoryId = 1;
      const category = await krafteraMarketplace.categories(categoryId);
      expect(category.name).to.equal("Digital Art");
      expect(category.isActive).to.be.true;
    });

    it("Should reject listing with invalid category", async function () {
      await mockNFT.mint(seller.address, 50);
      await mockNFT.connect(seller).approve(krafteraMarketplace.address, 50);

      await expect(krafteraMarketplace.connect(seller).createListing(
        mockNFT.address,
        50,
        1,
        1,
        ethers.utils.parseEther("0.1"),
        ZERO_ADDRESS,
        7 * 24 * 60 * 60,
        999 // Invalid category
      )).to.be.revertedWith("Invalid category");
    });
  });
});
