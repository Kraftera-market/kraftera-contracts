// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import "@openzeppelin/contracts/token/ERC1155/IERC1155.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@openzeppelin/contracts/security/Pausable.sol";
import "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";
import "./KrafteraEscrow.sol";
import "./RoyaltyEngine.sol";

/**
 * @title KrafteraMarketplace
 * @dev Core marketplace contract for Kraftera Web3 Digital Marketplace
 * Supports ERC721, ERC1155 with royalties, escrow, and dispute resolution
 */
contract KrafteraMarketplace is AccessControl, ReentrancyGuard, Pausable {
    using EnumerableSet for EnumerableSet.AddressSet;
    using EnumerableSet for EnumerableSet.UintSet;

    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant MODERATOR_ROLE = keccak256("MODERATOR_ROLE");
    bytes32 public constant TREASURY_ROLE = keccak256("TREASURY_ROLE");

    // Structs
    struct Listing {
        address seller;
        address collection;
        uint256 tokenId;
        uint256 tokenType; // 1 = ERC721, 2 = ERC1155
        uint256 quantity;
        uint256 price;
        address paymentToken; // address(0) for native token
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

    struct Category {
        string name;
        uint256 feeBasisPoints;
        bool isActive;
    }

    // State variables
    IERC20 public krafteraToken;
    KrafteraEscrow public escrowContract;
    RoyaltyEngine public royaltyEngine;

    uint256 public platformFeeBasisPoints = 250; // 2.5%
    uint256 public referralFeeBasisPoints = 100; // 1%
    address public feeRecipient;

    mapping(bytes32 => Listing) public listings;
    mapping(bytes32 => Sale) public sales;
    mapping(address => EnumerableSet.Bytes32Set) private userListings;
    mapping(address => uint256) public referralCount;
    mapping(bytes32 => bool) public usedReferrals;

    uint256[] public activeCategories;
    mapping(uint256 => Category) public categories;
    uint256 public nextCategoryId = 1;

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
    event PlatformFeeUpdated(uint256 oldFee, uint256 newFee);
    event EscrowContractUpdated(address oldEscrow, address newEscrow);

    constructor(
        address _feeRecipient,
        address _krafteraToken,
        address _royaltyEngine
    ) {
        require(_feeRecipient != address(0), "Invalid fee recipient");
        require(_royaltyEngine != address(0), "Invalid royalty engine");

        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _grantRole(ADMIN_ROLE, msg.sender);
        _grantRole(TREASURY_ROLE, _feeRecipient);

        feeRecipient = _feeRecipient;
        krafteraToken = IERC20(_krafteraToken);
        royaltyEngine = RoyaltyEngine(_royaltyEngine);

        // Initialize default categories
        _createCategory("Digital Art", 250); // 2.5%
        _createCategory("Music & Sound", 250);
        _createCategory("Ebooks & Courses", 200); // 2%
        _createCategory("Templates & Files", 200);
        _createCategory("NFTs & Signatures", 300); // 3%
    }

    /**
     * @dev Create a fixed price listing
     */
    function createListing(
        address collection,
        uint256 tokenId,
        uint256 tokenType,
        uint256 quantity,
        uint256 price,
        address paymentToken,
        uint256 duration,
        uint256 categoryId
    ) external nonReentrant whenNotPaused returns (bytes32 listingId) {
        require(price > 0, "Price must be greater than 0");
        require(duration >= 1 hours && duration <= 365 days, "Invalid duration");
        require(categories[categoryId].isActive, "Invalid category");

        // Verify ownership
        if (tokenType == 1) {
            IERC721(collection).transferFrom(msg.sender, address(this), tokenId);
        } else if (tokenType == 2) {
            IERC1155(collection).safeTransferFrom(
                msg.sender,
                address(this),
                tokenId,
                quantity,
                ""
            );
        } else {
            revert("Invalid token type");
        }

        listingId = keccak256(
            abi.encodePacked(
                block.timestamp,
                msg.sender,
                collection,
                tokenId,
                block.number
            )
        );

        listings[listingId] = Listing({
            seller: msg.sender,
            collection: collection,
            tokenId: tokenId,
            tokenType: tokenType,
            quantity: quantity,
            price: price,
            paymentToken: paymentToken,
            startTime: block.timestamp,
            endTime: block.timestamp + duration,
            isActive: true,
            isAuction: false,
            minBid: 0,
            highestBidder: address(0),
            highestBid: 0
        });

        userListings[msg.sender].add(listingId);

        emit ListingCreated(
            listingId,
            msg.sender,
            collection,
            tokenId,
            price,
            paymentToken,
            quantity
        );
    }

    /**
     * @dev Purchase a listed item with optional referral
     */
    function purchaseItem(
        bytes32 listingId,
        bytes32 referralCode
    ) external payable nonReentrant whenNotPaused {
        Listing storage listing = listings[listingId];
        require(listing.isActive, "Listing not active");
        require(block.timestamp >= listing.startTime, "Listing not started");
        require(block.timestamp <= listing.endTime, "Listing ended");
        require(!listing.isAuction, "Use auction purchase method");

        uint256 totalPrice = listing.price;
        uint256 platformFee = (totalPrice * platformFeeBasisPoints) / 10000;
        uint256 referralFee = 0;

        // Handle referral
        if (referralCode != bytes32(0) && !usedReferrals[referralCode]) {
            address referrer = _getReferrerFromCode(referralCode);
            if (referrer != address(0) && referrer != listing.seller) {
                referralFee = (totalPrice * referralFeeBasisPoints) / 10000;
                usedReferrals[referralCode] = true;
                referralCount[referrer]++;
            }
        }

        uint256 royaltyAmount = 0;
        address royaltyReceiver = address(0);

        // Get royalty info
        (royaltyReceiver, royaltyAmount) = royaltyEngine.getRoyaltyInfo(
            listing.collection,
            listing.tokenId,
            totalPrice
        );

        uint256 sellerPayout = totalPrice - platformFee - referralFee - royaltyAmount;

        // Process payment
        _processPayment(
            listing.paymentToken,
            msg.sender,
            listing.seller,
            royaltyReceiver,
            feeRecipient,
            sellerPayout,
            platformFee,
            royaltyAmount,
            referralFee
        );

        // Transfer NFT
        if (listing.tokenType == 1) {
            IERC721(listing.collection).transferFrom(
                address(this),
                msg.sender,
                listing.tokenId
            );
        } else {
            IERC1155(listing.collection).safeTransferFrom(
                address(this),
                msg.sender,
                listing.tokenId,
                listing.quantity,
                ""
            );
        }

        // Create sale record
        bytes32 saleId = keccak256(
            abi.encodePacked(listingId, msg.sender, block.timestamp)
        );

        sales[saleId] = Sale({
            buyer: msg.sender,
            seller: listing.seller,
            collection: listing.collection,
            tokenId: listing.tokenId,
            quantity: listing.quantity,
            price: totalPrice,
            paymentToken: listing.paymentToken,
            timestamp: block.timestamp,
            saleId: saleId
        });

        // Deactivate listing
        listing.isActive = false;
        userListings[listing.seller].remove(listingId);

        emit SaleCompleted(
            saleId,
            listingId,
            msg.sender,
            listing.seller,
            totalPrice,
            listing.paymentToken,
            referralCode
        );
    }

    /**
     * @dev Cancel an active listing
     */
    function cancelListing(bytes32 listingId) external nonReentrant {
        Listing storage listing = listings[listingId];
        require(listing.seller == msg.sender, "Not seller");
        require(listing.isActive, "Listing not active");

        listing.isActive = false;
        userListings[msg.sender].remove(listingId);

        // Return NFT to seller
        if (listing.tokenType == 1) {
            IERC721(listing.collection).transferFrom(
                address(this),
                msg.sender,
                listing.tokenId
            );
        } else {
            IERC1155(listing.collection).safeTransferFrom(
                address(this),
                msg.sender,
                listing.tokenId,
                listing.quantity,
                ""
            );
        }

        emit ListingCancelled(listingId, msg.sender);
    }

    /**
     * @dev Internal payment processor
     */
    function _processPayment(
        address paymentToken,
        address from,
        address seller,
        address royaltyReceiver,
        address treasury,
        uint256 sellerAmount,
        uint256 platformFee,
        uint256 royaltyAmount,
        uint256 referralFee
    ) internal {
        if (paymentToken == address(0)) {
            // Native token payment
            require(msg.value == sellerAmount + platformFee + royaltyAmount + referralFee, "Incorrect ETH amount");

            payable(seller).transfer(sellerAmount);
            payable(treasury).transfer(platformFee);
            if (royaltyAmount > 0) {
                payable(royaltyReceiver).transfer(royaltyAmount);
            }
            if (referralFee > 0) {
                // Referrer would need to be tracked separately
                payable(treasury).transfer(referralFee); // Placeholder
            }
        } else {
            // ERC20 payment
            IERC20 token = IERC20(paymentToken);
            require(
                token.transferFrom(from, seller, sellerAmount) &&
                token.transferFrom(from, treasury, platformFee),
                "Payment transfer failed"
            );

            if (royaltyAmount > 0) {
                require(token.transferFrom(from, royaltyReceiver, royaltyAmount), "Royalty transfer failed");
            }
        }
    }

    /**
     * @dev Get all active listings for a user
     */
    function getUserListings(address user) external view returns (bytes32[] memory) {
        uint256 length = userListings[user].length();
        bytes32[] memory userListingIds = new bytes32[](length);

        for (uint256 i = 0; i < length; i++) {
            userListingIds[i] = userListings[user].at(i);
        }

        return userListingIds;
    }

    /**
     * @dev Update platform fee (admin only)
     */
    function updatePlatformFee(uint256 newFeeBasisPoints) external onlyRole(ADMIN_ROLE) {
        require(newFeeBasisPoints <= 1000, "Fee too high"); // Max 10%
        uint256 oldFee = platformFeeBasisPoints;
        platformFeeBasisPoints = newFeeBasisPoints;
        emit PlatformFeeUpdated(oldFee, newFeeBasisPoints);
    }

    /**
     * @dev Set escrow contract
     */
    function setEscrowContract(address _escrowContract) external onlyRole(ADMIN_ROLE) {
        require(_escrowContract != address(0), "Invalid address");
        address oldEscrow = address(escrowContract);
        escrowContract = KrafteraEscrow(_escrowContract);
        emit EscrowContractUpdated(oldEscrow, _escrowContract);
    }

    /**
     * @dev Create a new category
     */
    function _createCategory(string memory name, uint256 feeBasisPoints) internal {
        categories[nextCategoryId] = Category({
            name: name,
            feeBasisPoints: feeBasisPoints,
            isActive: true
        });
        activeCategories.push(nextCategoryId);
        nextCategoryId++;
    }

    /**
     * @dev Helper function to decode referral code
     */
    function _getReferrerFromCode(bytes32 referralCode) internal pure returns (address) {
        return address(uint160(uint256(referralCode)));
    }

    /**
     * @dev Pause marketplace
     */
    function pause() external onlyRole(ADMIN_ROLE) {
        _pause();
    }

    /**
     * @dev Unpause marketplace
     */
    function unpause() external onlyRole(ADMIN_ROLE) {
        _unpause();
    }

    receive() external payable {}
}
