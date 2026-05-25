// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/utils/structs/EnumerableSet.sol";

/**
 * @title KrafteraDisputeResolver
 * @dev Handles dispute resolution between buyers and sellers
 * Note: Off-chain moderation system for detailed evidence
 */
contract KrafteraDisputeResolver is AccessControl {
    using EnumerableSet for EnumerableSet.UintSet;

    bytes32 public constant MODERATOR_ROLE = keccak256("MODERATOR_ROLE");
    bytes32 public constant ARBITRATOR_ROLE = keccak256("ARBITRATOR_ROLE");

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
        string evidenceHash; // IPFS hash for off-chain evidence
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

    mapping(uint256 => Dispute) public disputes;
    EnumerableSet.UintSet private activeDisputes;
    uint256 public nextDisputeId = 1;

    uint256 public reviewPeriod = 7 days;
    uint256 public appealPeriod = 3 days;

    event DisputeCreated(
        uint256 indexed disputeId,
        bytes32 indexed escrowId,
        address buyer,
        address seller,
        string reason
    );

    event DisputeResolved(
        uint256 indexed disputeId,
        Resolution resolution,
        address indexed resolver
    );

    constructor() {
        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _grantRole(MODERATOR_ROLE, msg.sender);
    }

    /**
     * @dev Create a new dispute
     */
    function createDispute(
        bytes32 escrowId,
        address buyer,
        address seller,
        uint256 amount,
        string memory reason
    ) external returns (uint256 disputeId) {
        require(hasRole(MODERATOR_ROLE, msg.sender) || msg.sender == buyer, "Unauthorized");

        disputeId = nextDisputeId++;

        disputes[disputeId] = Dispute({
            escrowId: escrowId,
            buyer: buyer,
            seller: seller,
            amount: amount,
            createdAt: block.timestamp,
            resolvedAt: 0,
            status: DisputeStatus.Open,
            resolution: Resolution.None,
            reason: reason,
            evidenceHash: "",
            resolver: address(0)
        });

        activeDisputes.add(disputeId);

        emit DisputeCreated(disputeId, escrowId, buyer, seller, reason);

        return disputeId;
    }

    /**
     * @dev Submit evidence (off-chain storage, on-chain hash)
     */
    function submitEvidence(uint256 disputeId, string memory evidenceIPFSHash) external {
        Dispute storage dispute = disputes[disputeId];
        require(
            msg.sender == dispute.buyer ||
            msg.sender == dispute.seller ||
            hasRole(MODERATOR_ROLE, msg.sender),
            "Unauthorized"
        );
        require(dispute.status == DisputeStatus.Open, "Invalid status");

        dispute.evidenceHash = evidenceIPFSHash;
        dispute.status = DisputeStatus.UnderReview;
    }

    /**
     * @dev Resolve dispute (moderator/arbitrator only)
     */
    function resolveDispute(
        uint256 disputeId,
        Resolution resolution,
        uint256 splitPercentage
    ) external onlyRole(ARBITRATOR_ROLE) {
        Dispute storage dispute = disputes[disputeId];
        require(dispute.status != DisputeStatus.Resolved, "Already resolved");

        dispute.resolution = resolution;
        dispute.resolver = msg.sender;
        dispute.resolvedAt = block.timestamp;
        dispute.status = DisputeStatus.Resolved;

        activeDisputes.remove(disputeId);

        emit DisputeResolved(disputeId, resolution, msg.sender);

        // Note: Actual fund distribution handled by escrow contract
    }

    /**
     * @dev Appeal a resolution
     */
    function appealDispute(uint256 disputeId) external {
        Dispute storage dispute = disputes[disputeId];
        require(dispute.status == DisputeStatus.Resolved, "Not resolved");
        require(block.timestamp <= dispute.resolvedAt + appealPeriod, "Appeal period expired");
        require(msg.sender == dispute.buyer || msg.sender == dispute.seller, "Not party");

        dispute.status = DisputeStatus.Appealed;
        activeDisputes.add(disputeId);
    }

    /**
     * @dev Get active disputes
     */
    function getActiveDisputes() external view returns (uint256[] memory) {
        uint256 length = activeDisputes.length();
        uint256[] memory active = new uint256[](length);

        for (uint256 i = 0; i < length; i++) {
            active[i] = activeDisputes.at(i);
        }

        return active;
    }

    /**
     * @dev Update review period
     */
    function setReviewPeriod(uint256 newPeriod) external onlyRole(DEFAULT_ADMIN_ROLE) {
        require(newPeriod >= 1 days && newPeriod <= 30 days, "Invalid period");
        reviewPeriod = newPeriod;
    }
}
