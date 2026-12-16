// SPDX-License-Identifier: MIT
pragma solidity 0.8.34;

/// Construct-generic fixture for expression-position scalar member assignment on a
/// schema-backed root `S memory` struct parameter:
///   storageField = cache.member = expr;
/// with simple, ternary and reverting (custom error and checked-overflow) right-hand
/// sides, plus subsequent reads of the assigned member and of the stored field.
contract MemoryStructMemberAssignFixture {
    struct Cache {
        uint256 totalBorrows;
        uint256 cash;
        address asset;
    }

    error ExceedsCap(uint256 value);

    uint256 public totalBorrows;
    uint256 public cash;
    address public asset;

    function _bounded(uint256 a, uint256 b) internal pure returns (uint256 result) {
        result = a + b;
        if (result > 1000) revert ExceedsCap(result);
    }

    function increaseBorrow(Cache memory cache, uint256 amount) external returns (uint256) {
        totalBorrows = cache.totalBorrows = cache.totalBorrows + amount;
        return cache.totalBorrows;
    }

    function assignSimple(Cache memory cache, uint256 value) external returns (uint256) {
        totalBorrows = cache.totalBorrows = value;
        return totalBorrows + cache.totalBorrows;
    }

    function assignTernary(Cache memory cache, bool pick, uint256 value) external returns (uint256) {
        cash = cache.cash = pick ? value : value + 1;
        return cash + cache.cash;
    }

    function assignAsset(Cache memory cache, address who) external returns (address) {
        asset = cache.asset = who;
        return asset;
    }

    function assignRevertingRhs(Cache memory cache, uint256 amount) external returns (uint256) {
        totalBorrows = cache.totalBorrows = _bounded(cache.totalBorrows, amount);
        return cache.totalBorrows;
    }

    function assignThenRead(Cache memory cache, uint256 first, uint256 second)
        external
        returns (uint256)
    {
        totalBorrows = cache.totalBorrows = first;
        uint256 firstRead = cache.totalBorrows;
        totalBorrows = cache.totalBorrows = firstRead + second;
        cash = cache.cash = cache.totalBorrows + firstRead;
        return firstRead + cache.totalBorrows + totalBorrows + cache.cash + cash;
    }

    function readAll() external view returns (uint256, uint256, address) {
        return (totalBorrows, cash, asset);
    }
}
