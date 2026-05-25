// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/utils/structs/EnumerableMap.sol";

/**
 * @title RoyaltyEngine
 * @dev Manages on-chain royalties for creators
 */
contract RoyaltyEngine is AccessControl {
    using EnumerableMap for EnumerableMap.AddressToUintMap;

    bytes32 public constant CURATOR_ROLE = keccak256("CURATOR_ROLE");

    struct RoyaltyInfo {
        address receiver;
        uint256 basisPoints; // 100 = 1%
        bool isEnforced;
    }

    struct CollectionRoyalty {
        address receiver;
        uint256 basisPoints;
        bool isGlobal;
    }

    mapping(address => mapping(uint256 => RoyaltyInfo)) public tokenRoyalties;
    mapping(address => CollectionRoyalty) public collectionDefaultRoyalty;

    uint256 public maxRoyaltyBasisPoints = 1000; // Max 10%
    uint256 public minRoyaltyBasisPoints = 50; // Min 0.5%

    event RoyaltySet(
        address indexed collection,
        uint256 indexed tokenId,
        address receiver,
        uint256 basisPoints
    );

    event DefaultRoyaltySet(
        address indexed collection,
        address receiver,
        uint256 basisPoints
    );

    constructor() {
        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _grantRole(CURATOR_ROLE, msg.sender);
    }

    /**
     * @dev Set royalty for specific token
     */
    function setTokenRoyalty(
        address collection,
        uint256 tokenId,
        address receiver,
        uint256 basisPoints
    ) external {
        require(msg.sender == collection || hasRole(CURATOR_ROLE, msg.sender), "Unauthorized");
        require(basisPoints <= maxRoyaltyBasisPoints, "Royalty too high");
        require(basisPoints >= minRoyaltyBasisPoints, "Royalty too low");
        require(receiver != address(0), "Invalid receiver");

        tokenRoyalties[collection][tokenId] = RoyaltyInfo({
            receiver: receiver,
            basisPoints: basisPoints,
            isEnforced: true
        });

        emit RoyaltySet(collection, tokenId, receiver, basisPoints);
    }

    /**
     * @dev Set default royalty for collection
     */
    function setDefaultRoyalty(
        address collection,
        address receiver,
        uint256 basisPoints
    ) external {
        require(msg.sender == collection || hasRole(CURATOR_ROLE, msg.sender), "Unauthorized");
        require(basisPoints <= maxRoyaltyBasisPoints, "Royalty too high");
        require(receiver != address(0), "Invalid receiver");

        collectionDefaultRoyalty[collection] = CollectionRoyalty({
            receiver: receiver,
            basisPoints: basisPoints,
            isGlobal: true
        });

        emit DefaultRoyaltySet(collection, receiver, basisPoints);
    }

    /**
     * @dev Get royalty info for a token
     */
    function getRoyaltyInfo(
        address collection,
        uint256 tokenId,
        uint256 salePrice
    ) external view returns (address receiver, uint256 amount) {
        RoyaltyInfo memory tokenRoyalty = tokenRoyalties[collection][tokenId];

        if (tokenRoyalty.isEnforced) {
            receiver = tokenRoyalty.receiver;
            amount = (salePrice * tokenRoyalty.basisPoints) / 10000;
        } else if (collectionDefaultRoyalty[collection].isGlobal) {
            CollectionRoyalty memory defaultRoyalty = collectionDefaultRoyalty[collection];
            receiver = defaultRoyalty.receiver;
            amount = (salePrice * defaultRoyalty.basisPoints) / 10000;
        } else {
            receiver = address(0);
            amount = 0;
        }
    }

    /**
     * @dev Update max royalty
     */
    function setMaxRoyalty(uint256 newMax) external onlyRole(DEFAULT_ADMIN_ROLE) {
        require(newMax <= 2000, "Max too high"); // Max 20%
        maxRoyaltyBasisPoints = newMax;
    }

    /**
     * @dev Check if royalty is enforced
     */
    function isRoyaltyEnforced(address collection, uint256 tokenId) external view returns (bool) {
        return tokenRoyalties[collection][tokenId].isEnforced ||
               collectionDefaultRoyalty[collection].isGlobal;
    }
}
