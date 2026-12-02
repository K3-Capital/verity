// SPDX-License-Identifier: MIT
pragma solidity 0.8.34;
// One local flat `memory` struct, one internal helper, one plain `=` member write. The helper
// writes `p.a`; solc passes a memory struct by reference, so the caller sees the write
// (`writeDirect(19) == 12`). A storage struct argument is copied into the parameter, so the same
// helper leaves `stored.a` at 19 (`writeStorageCopy(19) == 26`). A helper that only reads the
// struct (`sum`) keeps the read-only lowering. This fixture is the focused slice: compound
// assignment, `++`/`--`, `delete`, tuple and nested writes stay rejected.
contract MutableFlatMemorySlice {
    struct P {
        uint256 a;
        uint256 b;
    }

    uint256 private total;
    P private stored;

    function setA(P memory p) internal pure returns (uint256) {
        p.a = 5;
        return 7;
    }

    function sum(P memory p) internal pure returns (uint256) {
        return p.a + p.b;
    }

    /// A local flat memory struct passed to a writing helper: the caller observes `p.a == 5`,
    /// so `total = 5 + 7 = 12`.
    function writeDirect(uint256 x) external returns (uint256) {
        P memory p = P(x, 4);
        uint256 r = setA(p);
        total = p.a + r;
        return total;
    }

    /// A storage struct passed to the same helper: the parameter is a copy, so `stored.a` keeps
    /// its value and `total = 19 + 7 = 26`.
    function writeStorageCopy(uint256 x) external returns (uint256) {
        stored.a = x;
        uint256 r = setA(stored);
        total = stored.a + r;
        return total;
    }

    /// The same struct passed to two read-only parameters is not an alias hazard: neither
    /// formal can write, so both bindings read the caller's values.
    function readBoth(P memory x, P memory y) internal pure returns (uint256) {
        return x.a + y.b;
    }

    function readBothRoot(uint256 x) external returns (uint256) {
        P memory p = P(x, 4);
        total = readBoth(p, p);
        return total;
    }

    /// A read-only helper keeps the direct head-word lowering.
    function readOnly(uint256 x) external returns (uint256) {
        P memory p = P(x, 4);
        total = sum(p) + p.a;
        return total;
    }

    function storedA() external view returns (uint256) {
        return stored.a;
    }

    function read() external view returns (uint256) {
        return total;
    }
}
