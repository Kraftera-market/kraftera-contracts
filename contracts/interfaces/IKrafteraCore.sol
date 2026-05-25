// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

/**
 * @title IKrafteraCore
 * @dev Core interface for Kraftera Marketplace operations
 */
interface IKrafteraCore {
    // Struct definitions matching the marketplace
    struct Listing {
        address seller;
        address collection;
        uint256 tokenId;
        uint256 tokenType;
        uint256 quantity;
        uint256 price;
        address paymentToken;
        uint256 startTime;
        uint256 endTime;
        bool isActive;
        bool isAuction;
        uint256 minBid;
        address highestBidder;
        uint256 highestBid;
    }

    struct Sale {
        address buyer;
        address seller;
        address collection;
        uint256 tokenId;
        uint256 quantity;
        uint256 price;
        address paymentToken;
        uint256 timestamp;
        bytes32 saleId;
    }

    // Core marketplace functions
    function createListing(
        address collection,
        uint256 tokenId,
        uint256 tokenType,
        uint256 quantity,
        uint256 price,
        address paymentToken,
        uint256 duration,
        uint256 categoryId
    ) external returns (bytes32 listingId);

    function purchaseItem(
        bytes32 listingId,
        bytes32 referralCode
    ) external payable;

    function cancelListing(bytes32 listingId) external;

    function getUserListings(address user) external view returns (bytes32[] memory);

    // View functions
    function getListing(bytes32 listingId) external view returns (Listing memory);
    function getSale(bytes32 saleId) external view returns (Sale memory);

    // Fee management
    function updatePlatformFee(uint256 newFeeBasisPoints) external;
    function getPlatformFee() external view returns (uint256);

    // Events
    event ListingCreated(
        bytes32 indexed listingId,
        address indexed seller,
        address indexed collection,
        uint256 tokenId,
        uint256 price,
        address paymentToken,
        uint256 quantity
    );

    event SaleCompleted(
        bytes32 indexed saleId,
        bytes32 indexed listingId,
        address indexed buyer,
        address seller,
        uint256 price,
        address paymentToken,
        bytes32 referralCode
    );

    event ListingCancelled(bytes32 indexed listingId, address indexed seller);
}

/**
 * @title IERC20Metadata
 * @dev Extended interface for ERC20 with metadata
 */
interface IERC20Metadata {
    function name() external view returns (string memory);
    function symbol() external view returns (string memory);
    function decimals() external view returns (uint8);
    function totalSupply() external view returns (uint256);
    function balanceOf(address account) external view returns (uint256);
    function transfer(address recipient, uint256 amount) external returns (bool);
    function allowance(address owner, address spender) external view returns (uint256);
    function approve(address spender, uint256 amount) external returns (bool);
    function transferFrom(address sender, address recipient, uint256 amount) external returns (bool);
}

/**
 * @title IERC2981Royalties
 * @dev Interface for EIP-2981 NFT Royalty Standard
 */
interface IERC2981Royalties {
    function royaltyInfo(
        uint256 tokenId,
        uint256 salePrice
    ) external view returns (address receiver, uint256 royaltyAmount);
}

/**
 * @title IKrafteraEscrow
 * @dev Interface for escrow system
 */
interface IKrafteraEscrow {
    struct EscrowTransaction {
        address buyer;
        address seller;
        address collection;
        uint256 tokenId;
        uint256 tokenType;
        uint256 amount;
        address paymentToken;
        uint256 deadline;
        uint256 createdAt;
        EscrowStatus status;
        uint256 disputeId;
        bytes32 saleReference;
    }

    enum EscrowStatus {
        Pending,
        Funded,
        Released,
        Refunded,
        Disputed
    }

    function createEscrow(
        address seller,
        address collection,
        uint256 tokenId,
        uint256 tokenType,
        uint256 amount,
        address paymentToken,
        uint256 deadline,
        bytes32 saleReference
    ) external returns (bytes32 escrowId);

    function fundEscrow(bytes32 escrowId) external payable;
    function releaseEscrow(bytes32 escrowId) external;
    function disputeEscrow(bytes32 escrowId, string memory reason) external;
    function getEscrow(bytes32 escrowId) external view returns (EscrowTransaction memory);
}

/**
 * @title IKrafteraRoyaltyEngine
 * @dev Interface for royalty management
 */
interface IKrafteraRoyaltyEngine {
    struct RoyaltyInfo {
        address receiver;
        uint256 basisPoints;
        bool isEnforced;
    }

    function setTokenRoyalty(
        address collection,
        uint256 tokenId,
        address receiver,
        uint256 basisPoints
    ) external;

    function setDefaultRoyalty(
        address collection,
        address receiver,
        uint256 basisPoints
    ) external;

    function getRoyaltyInfo(
        address collection,
        uint256 tokenId,
        uint256 salePrice
    ) external view returns (address receiver, uint256 amount);

    function isRoyaltyEnforced(address collection, uint256 tokenId) external view returns (bool);
}

/**
 * @title IKrafteraDisputeResolver
 * @dev Interface for dispute resolution
 */
interface IKrafteraDisputeResolver {
    struct Dispute {
        bytes32 escrowId;
        address buyer;
        address seller;
        uint256 amount;
        uint256 createdAt;
        uint256 resolvedAt;
        DisputeStatus status;
        Resolution resolution;
        string reason;
        string evidenceHash;
        address resolver;
    }

    enum DisputeStatus {
        Open,
        UnderReview,
        Resolved,
        Appealed
    }

    enum Resolution {
        None,
        BuyerWins,
        SellerWins,
        Split
    }

    function createDispute(
        bytes32 escrowId,
        address buyer,
        address seller,
        uint256 amount,
        string memory reason
    ) external returns (uint256 disputeId);

    function submitEvidence(uint256 disputeId, string memory evidenceIPFSHash) external;
    function resolveDispute(uint256 disputeId, Resolution resolution, uint256 splitPercentage) external;
    function getDispute(uint256 disputeId) external view returns (Dispute memory);
}

/**
 * @title IKrafteraLoyalty
 * @dev Interface for loyalty points system
 */
interface IKrafteraLoyalty {
    struct UserPoints {
        uint256 points;
        uint256 lastUpdated;
        uint256 lifetimePoints;
        uint256 dailyRewardClaimed;
        uint256 streakDays;
    }

    function claimDailyReward() external;
    function addPurchasePoints(address user, uint256 purchaseAmount, address paymentToken) external;
    function addReferralPoints(address referrer, address referred) external;
    function getUserPoints(address user) external view returns (uint256 points, uint256 lifetime, uint256 streak);
    function canClaimDaily(address user) external view returns (bool);
}
