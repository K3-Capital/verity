// SPDX-License-Identifier: MIT
pragma solidity 0.8.34;
// The forms the focused slice still rejects. Each is reached from its own root so one located
// diagnostic pins one rule: a declaration alias (`P memory q = p;`), a duplicate actual
// (`f(p, p)`), a helper that writes a member and then returns the parameter, a helper that mixes
// a plain `=` with `+=`, and a helper that forwards a borrowed parameter to another writer.
contract MutableFlatMemoryRejections {
    struct P {
        uint256 a;
        uint256 b;
    }

    uint256 private total;

    function setA(P memory p) internal pure returns (uint256) {
        p.a = 5;
        return 7;
    }

    function setThenReturn(P memory p) internal pure returns (P memory) {
        p.a = 5;
        return p;
    }

    function mixWrite(P memory p) internal pure returns (uint256) {
        p.a = 5;
        p.b += 1;
        return 7;
    }

    function forwardBorrowed(P memory p) internal pure returns (uint256) {
        return setA(p);
    }

    function mixPlainTuple(P memory p) internal pure returns (uint256) {
        p.a = 5;
        (p.b, p.a) = (1, 2);
        return 7;
    }

    function two(P memory x, P memory y) internal pure returns (uint256) {
        x.a = 1;
        y.a = 2;
        return 3;
    }

    /// One writer, one reader: solc's `writeFirst(p, p)` returns 5, because both parameters are
    /// the same struct and the write through `w` is visible through `r`.
    function writeFirst(P memory w, P memory r) internal pure returns (uint256) {
        w.a = 5;
        return r.a;
    }

    function writeSecond(P memory r, P memory w) internal pure returns (uint256) {
        w.a = 5;
        return r.a;
    }

    /// A declaration alias: solc gives `q` and `p` one struct, so `setA(q)` would change `p.a`.
    function aliasDeclaration(uint256 v) external returns (uint256) {
        P memory p = P(v, 4);
        P memory q = p;
        setA(q);
        total = p.a;
        return total;
    }

    /// The same struct passed to two parameters; the second write would overwrite the first.
    function duplicateActual(uint256 v) external returns (uint256) {
        P memory p = P(v, 4);
        total = two(p, p);
        return total;
    }

    /// The helper writes the parameter and then returns it, an alias of the caller's struct.
    function writeThenReturn(uint256 v) external returns (uint256) {
        P memory p = P(v, 4);
        P memory r = setThenReturn(p);
        total = r.a;
        return total;
    }

    /// One writer, one reader, the writer first: solc returns 5.
    function duplicateWriteFirst(uint256 v) external returns (uint256) {
        P memory p = P(v, 4);
        total = writeFirst(p, p);
        return total;
    }

    /// The reversed argument order: the writer is the second parameter.
    function duplicateWriteSecond(uint256 v) external returns (uint256) {
        P memory p = P(v, 4);
        total = writeSecond(p, p);
        return total;
    }

    /// The helper mixes the admitted plain `=` with a tuple write on the same parameter.
    function mixedTupleWrite(uint256 v) external returns (uint256) {
        P memory p = P(v, 4);
        total = mixPlainTuple(p);
        return total;
    }

    /// The helper mixes the admitted plain `=` with a compound write on the same parameter.
    function mixedWrite(uint256 v) external returns (uint256) {
        P memory p = P(v, 4);
        total = mixWrite(p);
        return total;
    }

    /// The helper forwards the borrowed parameter to another writer.
    function forwardWriter(uint256 v) external returns (uint256) {
        P memory p = P(v, 4);
        total = forwardBorrowed(p);
        return total;
    }
}
