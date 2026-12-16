// SPDX-License-Identifier: MIT
pragma solidity 0.8.34;

/// Construct-generic fixture for expression-position scalar member assignment on a
/// schema-backed root `S memory` struct parameter:
///   storageField = box.member = expr;
/// with simple, ternary and reverting (custom error and checked-overflow) right-hand
/// sides, plus subsequent reads of the assigned member and of the stored field.
contract MemoryStructMemberAssignFixture {
    struct Box {
        uint256 total;
        uint256 count;
        address owner;
    }

    error ExceedsCap(uint256 value);

    uint256 public total;
    uint256 public count;
    address public owner;

    function _bounded(uint256 a, uint256 b) internal pure returns (uint256 result) {
        result = a + b;
        if (result > 1000) revert ExceedsCap(result);
    }

    function assignSum(Box memory box, uint256 amount) external returns (uint256) {
        total = box.total = box.total + amount;
        return box.total;
    }

    function assignSimple(Box memory box, uint256 value) external returns (uint256) {
        total = box.total = value;
        return total + box.total;
    }

    function assignTernary(Box memory box, bool pick, uint256 value) external returns (uint256) {
        count = box.count = pick ? value : value + 1;
        return count + box.count;
    }

    function assignAddress(Box memory box, address who) external returns (address) {
        owner = box.owner = who;
        return owner;
    }

    function assignRevertingRhs(Box memory box, uint256 amount) external returns (uint256) {
        total = box.total = _bounded(box.total, amount);
        return box.total;
    }

    function assignThenRead(Box memory box, uint256 first, uint256 second)
        external
        returns (uint256)
    {
        total = box.total = first;
        uint256 firstRead = box.total;
        total = box.total = firstRead + second;
        count = box.count = box.total + firstRead;
        return firstRead + box.total + total + box.count + count;
    }

    function readAll() external view returns (uint256, uint256, address) {
        return (total, count, owner);
    }
}
