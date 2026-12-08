import Contracts.SolidityImportSmoke.TerminalForwardModel
import Compiler.SolidityImport.Transactions

namespace SolidityImportSmoke.TerminalForwardChecks

open Compiler.CompilationModel

-- `callvalue()` is the frame's own value: reading it opens no interaction and leaves no
-- obligation behind.
#guard match TerminalForwardModel.model.functions.find? (·.name == "valueOf") with
  | some fn =>
      !fn.reentrancyTrusted && !fn.reentrancyAdversarial && !fn.allowPostInteractionWrites &&
        fn.localObligations.isEmpty
  | none => false

-- A `delegatecall(gas(), target, ...)` over a memory payload is an arbitrary-target interaction:
-- the function carries the trailing-call reentrancy obligation and is trusted only because no
-- storage write or log follows it.
#guard match TerminalForwardModel.model.functions.find? (·.name == "forward") with
  | some fn =>
      fn.reentrancyTrusted && !fn.allowPostInteractionWrites &&
        fn.localObligations.any (·.name == "solidity_trailing_low_level_call_reentrancy")
  | none => false

-- The self-only CEI and `multicall`-loop exceptions must see a delegate to any other account as
-- an arbitrary interaction, not as `address(this).delegatecall`.
#guard !Compiler.CompilationModel.SolidityImport.isClosedSelfDelegateCallTo
  (Compiler.ECM.YulMemoryDelegateCall.module "r")
  [.localVar "t", .literal 0, .literal 0, .literal 0, .literal 0]
#guard Compiler.CompilationModel.SolidityImport.isClosedSelfDelegateCallTo
  (Compiler.ECM.YulMemoryDelegateCall.module "r")
  [.contractAddress, .literal 0, .literal 0, .literal 0, .literal 0]
#guard !Compiler.CompilationModel.SolidityImport.isClosedSelfDelegateCallTo
  (Compiler.ECM.YulMemoryCall.module true "r")
  [.contractAddress, .literal 0, .literal 0, .literal 0, .literal 0]

private def rootNames : List String := TerminalForwardModel.model.functions.map (·.name)
#guard ["valueOf", "forward", "stored"].all rootNames.contains

/-! ## Denote execution at an explicit call value -/

private def self : Nat := 0xc0ffee
private def user : Nat := 0x1111

private def noByteCalls : Denote.ByteCallEnvironment :=
  { gas := some 30000000, adversary := none }

/-- Run a root with an explicit `msgValue`, the value the frame is entered with. -/
private def runAt (name : String) (args : List Nat) (msgValue : Nat := 0) :
    Option (Bool × List UInt8) :=
  match TerminalForwardModel.model.functions.find? (·.name == name) with
  | none => none
  | some fn =>
      let tx : Denote.DenoteTransaction :=
        { sender := user, msgValue, thisAddress := self, blockTimestamp := 100,
          functionSelector := 0x12345678, args }
      let initial := Compiler.CompilationModel.SolidityImport.Transactions.beginTransaction
        (Denote.withTransactionContext Verity.defaultState tx)
      match Denote.bindExternalParams 0 fn.bindingParams args with
      | none => some (false, [])
      | some bindings =>
          match Compiler.CompilationModel.SolidityImport.Transactions.executeBody
              SolidityImport.Differential.oracle (Denote.effectiveFields TerminalForwardModel.model)
              initial bindings fn.body TerminalForwardModel.model.errors noByteCalls with
          | .ok r => some (r.success, r.data)
          | .error _ => none

-- A nonzero call value is read as that value, not as zero and not as a constant.
#guard runAt "valueOf" [] 5 == some (true, Denote.wordBytes 5)
#guard runAt "valueOf" [] 0 == some (true, Denote.wordBytes 0)
#guard runAt "valueOf" [] (2 ^ 200) == some (true, Denote.wordBytes (2 ^ 200))

end SolidityImportSmoke.TerminalForwardChecks
