// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import "@openzeppelin/contracts/token/ERC1155/IERC1155.sol";
import "@openzeppelin/contracts/utils/Address.sol";

/**
 * @title SafeTransferHelper
 * @dev Helper library for safe token transfers with error handling
 */
library SafeTransferHelper {
    using Address for address payable;

    // Errors
    error TransferFailed();
    error NativeTransferFailed();
    error InvalidTokenType();
    error InsufficientBalance();
    error InvalidReceiver();

    /**
     * @dev Safe ERC20 transfer
     */
    function safeTransfer(
        IERC20 token,
        address to,
        uint256 amount
    ) internal {
        require(to != address(0), InvalidReceiver());

        bool success = token.transfer(to, amount);
        if (!success) {
            revert TransferFailed();
        }
    }

    /**
     * @dev Safe ERC20 transfer from
     */
    function safeTransferFrom(
        IERC20 token,
        address from,
        address to,
        uint256 amount
    ) internal {
        require(to != address(0), InvalidReceiver());

        bool success = token.transferFrom(from, to, amount);
        if (!success) {
            revert TransferFailed();
        }
    }

    /**
     * @dev Safe native token transfer (ETH)
     */
    function safeNativeTransfer(address payable to, uint256 amount) internal {
        require(to != address(0), InvalidReceiver());

        (bool success, ) = to.call{value: amount}("");
        if (!success) {
            revert NativeTransferFailed();
        }
    }

    /**
     * @dev Safe ERC721 transfer
     */
    function safeTransfer721(
        IERC721 token,
        address from,
        address to,
        uint256 tokenId
    ) internal {
        require(to != address(0), InvalidReceiver());

        // Check ownership before transfer (gas optimization)
        if (token.ownerOf(tokenId) != from) {
            revert TransferFailed();
        }

        token.safeTransferFrom(from, to, tokenId);
    }

    /**
     * @dev Safe ERC1155 transfer
     */
    function safeTransfer1155(
        IERC1155 token,
        address from,
        address to,
        uint256 tokenId,
        uint256 amount,
        bytes memory data
    ) internal {
        require(to != address(0), InvalidReceiver());

        // Check balance before transfer
        uint256 balance = token.balanceOf(from, tokenId);
        if (balance < amount) {
            revert InsufficientBalance();
        }

        token.safeTransferFrom(from, to, tokenId, amount, data);
    }

    /**
     * @dev Batch ERC1155 transfer
     */
    function safeBatchTransfer1155(
        IERC1155 token,
        address from,
        address to,
        uint256[] memory tokenIds,
        uint256[] memory amounts,
        bytes memory data
    ) internal {
        require(to != address(0), InvalidReceiver());

        // Verify all balances
        for (uint256 i = 0; i < tokenIds.length; i++) {
            uint256 balance = token.balanceOf(from, tokenIds[i]);
            if (balance < amounts[i]) {
                revert InsufficientBalance();
            }
        }

        token.safeBatchTransferFrom(from, to, tokenIds, amounts, data);
    }

    /**
     * @dev Validate and process a payment
     */
    function processPayment(
        address paymentToken,
        address from,
        address to,
        uint256 amount
    ) internal {
        if (amount == 0) return;

        if (paymentToken == address(0)) {
            // Native token (ETH)
            require(msg.value >= amount, "Insufficient native token");
            safeNativeTransfer(payable(to), amount);
        } else {
            // ERC20 token
            safeTransferFrom(IERC20(paymentToken), from, to, amount);
        }
    }

    /**
     * @dev Process multiple payments to different recipients
     */
    function processBatchPayments(
        address paymentToken,
        address from,
        address[] memory recipients,
        uint256[] memory amounts
    ) internal {
        require(recipients.length == amounts.length, "Array length mismatch");

        for (uint256 i = 0; i < recipients.length; i++) {
            if (amounts[i] > 0) {
                processPayment(paymentToken, from, recipients[i], amounts[i]);
            }
        }
    }

    /**
     * @dev Verify sufficient allowance for ERC20
     */
    function verifyAllowance(
        IERC20 token,
        address owner,
        address spender,
        uint256 amount
    ) internal view returns (bool) {
        return token.allowance(owner, spender) >= amount;
    }

    /**
     * @dev Verify sufficient balance
     */
    function verifyBalance(
        address token,
        address account,
        uint256 amount
    ) internal view returns (bool) {
        if (token == address(0)) {
            return account.balance >= amount;
        } else {
            return IERC20(token).balanceOf(account) >= amount;
        }
    }
}

/**
 * @title SafeTransferHelperV2
 * @dev Extended version with more safety features
 */
library SafeTransferHelperV2 {
    using Address for address payable;

    // Error codes
    bytes4 private constant _ERC20_TRANSFER_FAILED_SELECTOR = bytes4(keccak256("TransferFailed()"));
    bytes4 private constant _ERC721_TRANSFER_FAILED_SELECTOR = bytes4(keccak256("ERC721TransferFailed()"));

    /**
     * @dev Safe ERC20 transfer with custom error
     */
    function safeTransferWithCustomError(
        IERC20 token,
        address to,
        uint256 amount,
        string memory errorMessage
    ) internal {
        require(to != address(0), "Invalid receiver");

        bool success = token.transfer(to, amount);
        if (!success) {
            revert(string(abi.encodePacked("Transfer failed: ", errorMessage)));
        }
    }

    /**
     * @dev Safe transfer with retry mechanism
     */
    function safeTransferWithRetry(
        IERC20 token,
        address to,
        uint256 amount,
        uint256 maxRetries
    ) internal returns (bool) {
        for (uint256 i = 0; i < maxRetries; i++) {
            try token.transfer(to, amount) returns (bool success) {
                if (success) return true;
            } catch {
                continue;
            }
        }
        return false;
    }

    /**
     * @dev Pull payment pattern (safer for recipients)
     */
    function pullPayment(
        address paymentToken,
        address from,
        address to,
        uint256 amount
    ) internal {
        if (paymentToken == address(0)) {
            // For native token, we still need push
            safeNativeTransfer(payable(to), amount);
        } else {
            // For ERC20, recipient pulls
            require(IERC20(paymentToken).transferFrom(from, to, amount), "Pull failed");
        }
    }
}

/**
 * @title SafeTokenReceiver
 * @dev Contract that safely receives tokens
 */
abstract contract SafeTokenReceiver {
    using SafeTransferHelper for IERC20;

    address private constant _ETH_ADDRESS = address(0);

    /**
     * @dev Receive native token
     */
    receive() external payable virtual {}

    /**
     * @dev Withdraw native token
     */
    function withdrawNative(address payable to, uint256 amount) internal {
        SafeTransferHelper.safeNativeTransfer(to, amount);
    }

    /**
     * @dev Withdraw ERC20 token
     */
    function withdrawERC20(address token, address to, uint256 amount) internal {
        SafeTransferHelper.safeTransfer(IERC20(token), to, amount);
    }

    /**
     * @dev Withdraw multiple tokens
     */
    function withdrawMultiple(
        address[] memory tokens,
        address[] memory recipients,
        uint256[] memory amounts
    ) internal {
        require(tokens.length == recipients.length && recipients.length == amounts.length, "Length mismatch");

        for (uint256 i = 0; i < tokens.length; i++) {
            if (tokens[i] == _ETH_ADDRESS) {
                withdrawNative(payable(recipients[i]), amounts[i]);
            } else {
                withdrawERC20(tokens[i], recipients[i], amounts[i]);
            }
        }
    }
}
