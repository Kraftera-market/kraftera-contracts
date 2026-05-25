// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/security/ReentrancyGuard.sol";

/**
 * @title LoyaltyPoints
 * @dev On-chain loyalty points system for Kraftera
 * Note: Badges and detailed profiles are off-chain
 */
contract LoyaltyPoints is AccessControl, ReentrancyGuard {
    bytes32 public constant MINTER_ROLE = keccak256("MINTER_ROLE");

    struct UserPoints {
        uint256 points;
        uint256 lastUpdated;
        uint256 lifetimePoints;
        uint256 dailyRewardClaimed;
        uint256 streakDays;
    }

    mapping(address => UserPoints) public userPoints;

    uint256 public dailyRewardAmount = 10; // Base daily points
    uint256 public purchaseMultiplier = 100; // 1 point per 0.01 ETH equivalent
    uint256 public referralBonusPoints = 50;

    event PointsEarned(address indexed user, uint256 amount, string reason);
    event PointsRedeemed(address indexed user, uint256 amount, uint256 value);
    event DailyRewardClaimed(address indexed user, uint256 points, uint256 streak);

    constructor() {
        _grantRole(DEFAULT_ADMIN_ROLE, msg.sender);
        _grantRole(MINTER_ROLE, msg.sender);
    }

    /**
     * @dev Claim daily reward
     */
    function claimDailyReward() external nonReentrant {
        UserPoints storage user = userPoints[msg.sender];

        uint256 today = block.timestamp / 1 days;
        require(user.dailyRewardClaimed != today, "Already claimed today");

        // Check streak
        if (user.lastUpdated > 0) {
            uint256 daysSinceLast = (block.timestamp - user.lastUpdated) / 1 days;
            if (daysSinceLast == 1) {
                user.streakDays++;
            } else if (daysSinceLast > 1) {
                user.streakDays = 1;
            }
        } else {
            user.streakDays = 1;
        }

        // Bonus for streak
        uint256 reward = dailyRewardAmount;
        if (user.streakDays >= 7) {
            reward += 20; // Weekly bonus
        } else if (user.streakDays >= 30) {
            reward += 100; // Monthly bonus
        }

        user.points += reward;
        user.lifetimePoints += reward;
        user.dailyRewardClaimed = today;
        user.lastUpdated = block.timestamp;

        emit DailyRewardClaimed(msg.sender, reward, user.streakDays);
        emit PointsEarned(msg.sender, reward, "daily_reward");
    }

    /**
     * @dev Add points for purchase (called by marketplace)
     */
    function addPurchasePoints(
        address user,
        uint256 purchaseAmount,
        address paymentToken
    ) external onlyRole(MINTER_ROLE) {
        // Calculate points based on purchase value
        uint256 points = purchaseAmount / (10 ** 16); // Approximate conversion
        points = points * purchaseMultiplier / 100;

        UserPoints storage userPoint = userPoints[user];
        userPoint.points += points;
        userPoint.lifetimePoints += points;
        userPoint.lastUpdated = block.timestamp;

        emit PointsEarned(user, points, "purchase");
    }

    /**
     * @dev Add referral points
     */
    function addReferralPoints(address referrer, address referred) external onlyRole(MINTER_ROLE) {
        UserPoints storage user = userPoints[referrer];
        user.points += referralBonusPoints;
        user.lifetimePoints += referralBonusPoints;

        emit PointsEarned(referrer, referralBonusPoints, "referral");
    }

    /**
     * @dev Get user points
     */
    function getUserPoints(address user) external view returns (uint256 points, uint256 lifetime, uint256 streak) {
        return (
            userPoints[user].points,
            userPoints[user].lifetimePoints,
            userPoints[user].streakDays
        );
    }

    /**
     * @dev Check if user can claim daily reward
     */
    function canClaimDaily(address user) external view returns (bool) {
        uint256 today = block.timestamp / 1 days;
        return userPoints[user].dailyRewardClaimed != today;
    }
}
