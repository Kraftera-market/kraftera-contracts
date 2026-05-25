// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "./KrafteraDisputeResolver.sol";

/**
 * @title KrafteraEscrow
 * @dev Secure escrow system for high-value transactions and dispute resolution
 */
contract KrafteraEscrow is AccessControl, ReentrancyGuard {
    bytes32 public constant RESOLVER_ROLE = keccak256("RESOLVER_ROLE");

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

    mapping(bytes32 => EscrowTransaction) public escrowTransactions;
    mapping(address => bytes32[]) public userEscrows;

    KrafteraDisputeResolver public disputeResolver;
    uint256 public escrowFeeBasisPoints = 100; // 1%
    address public feeRecipient;

    event EscrowCreated(
        bytes32 indexed escrowId,
        address indexed buyer,
        address indexed seller,
        uint256 amount
    );

    event EscrowFunded(bytes32 indexed escrowId);
    event EscrowReleased(bytes32 indexed escrowId, address indexed recipient);
    event EscrowRefunded(bytes32 indexed escrowId, address indexed buyer);
    event EscrowDisputed(bytes32 indexed escrowId, uint256 indexed disputeId);

    constructor(address _disputeResolver, address _feeRecipient) {
        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _grantRole(RESOLVER_ROLE, _disputeResolver);

        disputeResolver = KrafteraDisputeResolver(_disputeResolver);
        feeRecipient = _feeRecipient;
    }

    /**
     * @dev Create an escrow transaction
     */
    function createEscrow(
        address seller,
        address collection,
        uint256 tokenId,
        uint256 tokenType,
        uint256 amount,
        address paymentToken,
        uint256 deadline,
        bytes32 saleReference
    ) external returns (bytes32 escrowId) {
        require(amount > 0, "Invalid amount");
        require(deadline > block.timestamp + 1 hours, "Invalid deadline");

        escrowId = keccak256(
            abi.encodePacked(
                msg.sender,
                seller,
                collection,
                tokenId,
                block.timestamp
            )
        );

        escrowTransactions[escrowId] = EscrowTransaction({
            buyer: msg.sender,
            seller: seller,
            collection: collection,
            tokenId: tokenId,
            tokenType: tokenType,
            amount: amount,
            paymentToken: paymentToken,
            deadline: deadline,
            createdAt: block.timestamp,
            status: EscrowStatus.Pending,
            disputeId: 0,
            saleReference: saleReference
        });

        userEscrows[msg.sender].push(escrowId);

        emit EscrowCreated(escrowId, msg.sender, seller, amount);
    }

    /**
     * @dev Fund the escrow
     */
    function fundEscrow(bytes32 escrowId) external payable nonReentrant {
        EscrowTransaction storage escrow = escrowTransactions[escrowId];
        require(escrow.buyer == msg.sender, "Not buyer");
        require(escrow.status == EscrowStatus.Pending, "Invalid status");

        uint256 totalAmount = escrow.amount;
        uint256 fee = (totalAmount * escrowFeeBasisPoints) / 10000;
        uint256 escrowAmount = totalAmount - fee;

        if (escrow.paymentToken == address(0)) {
            require(msg.value == totalAmount, "Incorrect ETH amount");
            payable(feeRecipient).transfer(fee);
        } else {
            IERC20 token = IERC20(escrow.paymentToken);
            require(
                token.transferFrom(msg.sender, address(this), escrowAmount) &&
                token.transferFrom(msg.sender, feeRecipient, fee),
                "Transfer failed"
            );
        }

        escrow.status = EscrowStatus.Funded;

        emit EscrowFunded(escrowId);
    }

    /**
     * @dev Release funds to seller
     */
    function releaseEscrow(bytes32 escrowId) external nonReentrant {
        EscrowTransaction storage escrow = escrowTransactions[escrowId];
        require(escrow.status == EscrowStatus.Funded, "Invalid status");
        require(
            msg.sender == escrow.buyer ||
            hasRole(RESOLVER_ROLE, msg.sender),
            "Unauthorized"
        );

        uint256 amount = escrow.amount;
        uint256 fee = (amount * escrowFeeBasisPoints) / 10000;
        uint256 releaseAmount = amount - fee;

        if (escrow.paymentToken == address(0)) {
            payable(escrow.seller).transfer(releaseAmount);
        } else {
            IERC20(escrow.paymentToken).transfer(escrow.seller, releaseAmount);
        }

        escrow.status = EscrowStatus.Released;

        emit EscrowReleased(escrowId, escrow.seller);
    }

    /**
     * @dev Dispute an escrow transaction
     */
    function disputeEscrow(bytes32 escrowId, string memory reason) external {
        EscrowTransaction storage escrow = escrowTransactions[escrowId];
        require(escrow.status == EscrowStatus.Funded, "Invalid status");
        require(msg.sender == escrow.buyer || msg.sender == escrow.seller, "Not party");

        uint256 disputeId = disputeResolver.createDispute(
            escrowId,
            escrow.buyer,
            escrow.seller,
            escrow.amount,
            reason
        );

        escrow.status = EscrowStatus.Disputed;
        escrow.disputeId = disputeId;

        emit EscrowDisputed(escrowId, disputeId);
    }

    /**
     * @dev Get escrows for a user
     */
    function getUserEscrows(address user) external view returns (bytes32[] memory) {
        return userEscrows[user];
    }

    receive() external payable {}
}
