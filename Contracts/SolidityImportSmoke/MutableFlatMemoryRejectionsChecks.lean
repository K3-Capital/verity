import Compiler.SolidityImport.Import

/-!
The forms the focused mutable-flat-`memory` slice still rejects (`MutableFlatMemoryRejections.sol`).

A plain `=` member write on a caller-owned local struct is admitted (`MemoryStructParamChecks.lean`
case 1); everything that would need a second alias, a second write form, or a write to a struct the
callee only borrowed stays a located rejection: a declaration alias (`P memory q = p;`), the same
struct passed to two parameters in either order, a helper that writes a member and then returns the
parameter, a helper that mixes `=` with `+=` or with a tuple write, and a helper that forwards a
borrowed parameter to another writer.
-/
namespace SolidityImportSmoke.MutableFlatMemoryRejectionsChecks

solidity_profile memoryStruct where
  evmVersion := "osaka"
  viaIR := true
  optimizerRuns := some 466
  bytecodeHash := "none"

-- A declaration alias: solc gives `q` and `p` one struct, so the flat copy would diverge.
/--
error: MutableFlatMemoryRejections.sol:62:9: VariableDeclaration: [solidity-import:unsupported] a memory struct local initialized from another struct local (an alias) is outside this slice
closure: MutableFlatMemoryRejections.aliasDeclaration
P memory q
-/
#guard_msgs in
solidity_import aliasDeclaration from "Contracts/SolidityImportSmoke" entry "MutableFlatMemoryRejections.sol"
  using memoryStruct
  contract MutableFlatMemoryRejections
  function aliasDeclaration(uint256)

-- The same struct passed to two writing parameters.
/--
error: MutableFlatMemoryRejections.sol:71:24: Identifier: [solidity-import:unsupported] the same memory struct passed to two parameters of one call (an alias) is outside this slice
closure: MutableFlatMemoryRejections.duplicateActual
p
-/
#guard_msgs in
solidity_import duplicateActual from "Contracts/SolidityImportSmoke" entry "MutableFlatMemoryRejections.sol"
  using memoryStruct
  contract MutableFlatMemoryRejections
  function duplicateActual(uint256)

-- A helper that writes a member and then returns the parameter: still an alias of the caller.
/--
error: MutableFlatMemoryRejections.sol:22:16: Identifier: [solidity-import:unsupported] returning a memory struct parameter (an alias) is outside this slice
closure: MutableFlatMemoryRejections.writeThenReturn -> MutableFlatMemoryRejections.setThenReturn
p
-/
#guard_msgs in
solidity_import writeThenReturn from "Contracts/SolidityImportSmoke" entry "MutableFlatMemoryRejections.sol"
  using memoryStruct
  contract MutableFlatMemoryRejections
  function writeThenReturn(uint256)

-- A helper that mixes the admitted plain `=` with a compound write on the same parameter.
/--
error: MutableFlatMemoryRejections.sol:27:9: MemberAccess: [solidity-import:unsupported] member write through a memory struct parameter is outside this slice (it would change the caller's struct)
closure: MutableFlatMemoryRejections.mixedWrite -> MutableFlatMemoryRejections.mixWrite
p.b
-/
#guard_msgs in
solidity_import mixedWrite from "Contracts/SolidityImportSmoke" entry "MutableFlatMemoryRejections.sol"
  using memoryStruct
  contract MutableFlatMemoryRejections
  function mixedWrite(uint256)

-- A helper that forwards a borrowed parameter to another writer.
/--
error: MutableFlatMemoryRejections.sol:16:9: MemberAccess: [solidity-import:unsupported] member write through a memory struct parameter is outside this slice (it would change the caller's struct)
closure: MutableFlatMemoryRejections.forwardWriter -> MutableFlatMemoryRejections.forwardBorrowed -> MutableFlatMemoryRejections.setA
p.a
-/
#guard_msgs in
solidity_import forwardWriter from "Contracts/SolidityImportSmoke" entry "MutableFlatMemoryRejections.sol"
  using memoryStruct
  contract MutableFlatMemoryRejections
  function forwardWriter(uint256)

-- One writer, one reader, the writer first: solc returns 5 for the same struct twice.
/--
error: MutableFlatMemoryRejections.sol:86:17: FunctionCall: [solidity-import:unsupported] the same memory struct passed to two parameters of one call (an alias) is outside this slice
closure: MutableFlatMemoryRejections.duplicateWriteFirst
writeFirst(p, p)
-/
#guard_msgs in
solidity_import duplicateWriteFirst from "Contracts/SolidityImportSmoke" entry "MutableFlatMemoryRejections.sol"
  using memoryStruct
  contract MutableFlatMemoryRejections
  function duplicateWriteFirst(uint256)

-- The reversed argument order: the writer is the second parameter.
/--
error: MutableFlatMemoryRejections.sol:93:32: Identifier: [solidity-import:unsupported] the same memory struct passed to two parameters of one call (an alias) is outside this slice
closure: MutableFlatMemoryRejections.duplicateWriteSecond
p
-/
#guard_msgs in
solidity_import duplicateWriteSecond from "Contracts/SolidityImportSmoke" entry "MutableFlatMemoryRejections.sol"
  using memoryStruct
  contract MutableFlatMemoryRejections
  function duplicateWriteSecond(uint256)

-- A helper that mixes the admitted plain `=` with a tuple write on the same parameter.
/--
error: MutableFlatMemoryRejections.sol:37:10: MemberAccess: [solidity-import:unsupported] member write through a memory struct parameter is outside this slice (it would change the caller's struct)
closure: MutableFlatMemoryRejections.mixedTupleWrite -> MutableFlatMemoryRejections.mixPlainTuple
p.b
-/
#guard_msgs in
solidity_import mixedTupleWrite from "Contracts/SolidityImportSmoke" entry "MutableFlatMemoryRejections.sol"
  using memoryStruct
  contract MutableFlatMemoryRejections
  function mixedTupleWrite(uint256)

end SolidityImportSmoke.MutableFlatMemoryRejectionsChecks
