// SPDX-License-Identifier: MIT
pragma solidity 0.8.34;

/// Construct-generic fixture for byte-level scratch-space `keccak256` over
/// `0x00..0x3f` with unaligned `mstore` and `mstore8` writes: the CREATE1
/// nonce-1 RLP derivation, arbitrary sub-ranges, and `mstore8`-only word fills
/// (which must complete the scratch-word written flags for `mload`).
contract FixedScratchKeccakFixture {
    function create1Digest() external view returns (bytes32 digest) {
        assembly ("memory-safe") {
            mstore(0x14, address())
            mstore(0x00, 0xd694)
            mstore8(0x34, 0x01)
            digest := keccak256(0x1e, 0x17)
        }
    }

    function create1Address() external view returns (address derived) {
        assembly ("memory-safe") {
            mstore(0x14, address())
            mstore(0x00, 0xd694)
            mstore8(0x34, 0x01)
            derived := keccak256(0x1e, 0x17)
        }
    }

    function hashSubrange(bytes32 a, bytes32 b, uint256 tail)
        external
        pure
        returns (bytes32 lower, bytes32 upper)
    {
        assembly ("memory-safe") {
            mstore(0x00, a)
            mstore(0x1f, b)
            mstore8(0x3f, tail)
            lower := keccak256(0x07, 0x2c)
            upper := keccak256(0x1e, 0x22)
        }
    }

    function byteFilledScratch(bytes32 v)
        external
        pure
        returns (uint256 word0, uint256 word32, bytes32 hash0, bytes32 hash32)
    {
        assembly ("memory-safe") {
            mstore8(0x00, byte(0, v)) mstore8(0x01, byte(1, v)) mstore8(0x02, byte(2, v)) mstore8(0x03, byte(3, v))
            mstore8(0x04, byte(4, v)) mstore8(0x05, byte(5, v)) mstore8(0x06, byte(6, v)) mstore8(0x07, byte(7, v))
            mstore8(0x08, byte(8, v)) mstore8(0x09, byte(9, v)) mstore8(0x0a, byte(10, v)) mstore8(0x0b, byte(11, v))
            mstore8(0x0c, byte(12, v)) mstore8(0x0d, byte(13, v)) mstore8(0x0e, byte(14, v)) mstore8(0x0f, byte(15, v))
            mstore8(0x10, byte(16, v)) mstore8(0x11, byte(17, v)) mstore8(0x12, byte(18, v)) mstore8(0x13, byte(19, v))
            mstore8(0x14, byte(20, v)) mstore8(0x15, byte(21, v)) mstore8(0x16, byte(22, v)) mstore8(0x17, byte(23, v))
            mstore8(0x18, byte(24, v)) mstore8(0x19, byte(25, v)) mstore8(0x1a, byte(26, v)) mstore8(0x1b, byte(27, v))
            mstore8(0x1c, byte(28, v)) mstore8(0x1d, byte(29, v)) mstore8(0x1e, byte(30, v)) mstore8(0x1f, byte(31, v))
            let flipped := not(v)
            mstore8(0x20, byte(0, flipped)) mstore8(0x21, byte(1, flipped)) mstore8(0x22, byte(2, flipped)) mstore8(0x23, byte(3, flipped))
            mstore8(0x24, byte(4, flipped)) mstore8(0x25, byte(5, flipped)) mstore8(0x26, byte(6, flipped)) mstore8(0x27, byte(7, flipped))
            mstore8(0x28, byte(8, flipped)) mstore8(0x29, byte(9, flipped)) mstore8(0x2a, byte(10, flipped)) mstore8(0x2b, byte(11, flipped))
            mstore8(0x2c, byte(12, flipped)) mstore8(0x2d, byte(13, flipped)) mstore8(0x2e, byte(14, flipped)) mstore8(0x2f, byte(15, flipped))
            mstore8(0x30, byte(16, flipped)) mstore8(0x31, byte(17, flipped)) mstore8(0x32, byte(18, flipped)) mstore8(0x33, byte(19, flipped))
            mstore8(0x34, byte(20, flipped)) mstore8(0x35, byte(21, flipped)) mstore8(0x36, byte(22, flipped)) mstore8(0x37, byte(23, flipped))
            mstore8(0x38, byte(24, flipped)) mstore8(0x39, byte(25, flipped)) mstore8(0x3a, byte(26, flipped)) mstore8(0x3b, byte(27, flipped))
            mstore8(0x3c, byte(28, flipped)) mstore8(0x3d, byte(29, flipped)) mstore8(0x3e, byte(30, flipped)) mstore8(0x3f, byte(31, flipped))
            word0 := mload(0x00)
            word32 := mload(0x20)
            hash0 := keccak256(0x00, 0x20)
            hash32 := keccak256(0x20, 0x20)
        }
    }
}
