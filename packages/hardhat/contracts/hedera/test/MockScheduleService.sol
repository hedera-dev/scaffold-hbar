// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @dev Stands in for the Hedera Schedule Service at 0x16b (set with hardhat_setCode) and records
///      the expiry of the last scheduled call.
contract MockScheduleService {
    uint256 public lastExpiry;

    function hasScheduleCapacity(uint256, uint256) external pure returns (bool) {
        return true;
    }

    function scheduleCall(
        address,
        uint256 expirySecond,
        uint256,
        uint64,
        bytes calldata
    ) external returns (int64, address) {
        lastExpiry = expirySecond;
        return (22, address(0));
    }
}
