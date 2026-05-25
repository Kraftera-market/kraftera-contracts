const hre = require("hardhat");

async function main() {
  console.log("Deploying Kraftera Smart Contracts to Base Testnet...");

  const [deployer] = await hre.ethers.getSigners();
  console.log("Deploying with account:", deployer.address);
  console.log("Balance:", hre.ethers.utils.formatEther(await deployer.getBalance()), "ETH");

  // Deploy KrafteraToken (simple ERC20)
  const KrafteraToken = await hre.ethers.getContractFactory("KrafteraToken");
  const token = await KrafteraToken.deploy();
  await token.deployed();
  console.log("KrafteraToken deployed to:", token.address);

  // Deploy RoyaltyEngine
  const RoyaltyEngine = await hre.ethers.getContractFactory("RoyaltyEngine");
  const royaltyEngine = await RoyaltyEngine.deploy();
  await royaltyEngine.deployed();
  console.log("RoyaltyEngine deployed to:", royaltyEngine.address);

  // Deploy DisputeResolver
  const DisputeResolver = await hre.ethers.getContractFactory("KrafteraDisputeResolver");
  const disputeResolver = await DisputeResolver.deploy();
  await disputeResolver.deployed();
  console.log("DisputeResolver deployed to:", disputeResolver.address);

  // Deploy Escrow
  const Escrow = await hre.ethers.getContractFactory("KrafteraEscrow");
  const escrow = await Escrow.deploy(disputeResolver.address, deployer.address);
  await escrow.deployed();
  console.log("Escrow deployed to:", escrow.address);

  // Deploy LoyaltyPoints
  const LoyaltyPoints = await hre.ethers.getContractFactory("LoyaltyPoints");
  const loyaltyPoints = await LoyaltyPoints.deploy();
  await loyaltyPoints.deployed();
  console.log("LoyaltyPoints deployed to:", loyaltyPoints.address);

  // Deploy Marketplace
  const Marketplace = await hre.ethers.getContractFactory("KrafteraMarketplace");
  const marketplace = await Marketplace.deploy(
    deployer.address,
    token.address,
    royaltyEngine.address
  );
  await marketplace.deployed();
  console.log("Marketplace deployed to:", marketplace.address);

  // Grant roles
  await token.grantMinterRole(marketplace.address);
  await loyaltyPoints.grantRole(await loyaltyPoints.MINTER_ROLE(), marketplace.address);

  // Setup escrow in marketplace
  await marketplace.setEscrowContract(escrow.address);

  console.log("\n=== Deployment Complete ===");
  console.log("KrafteraToken:", token.address);
  console.log("Marketplace:", marketplace.address);
  console.log("Escrow:", escrow.address);
  console.log("RoyaltyEngine:", royaltyEngine.address);
  console.log("DisputeResolver:", disputeResolver.address);
  console.log("LoyaltyPoints:", loyaltyPoints.address);

  // Verify contracts
  console.log("\nVerifying contracts on BaseScan...");
  await hre.run("verify:verify", {
    address: marketplace.address,
    constructorArguments: [deployer.address, token.address, royaltyEngine.address],
  });
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
