import Contracts.SolidityImportSmoke.TerminalForwardModel

namespace SolidityImportSmoke.TerminalForwardChecks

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

private def rootNames : List String := TerminalForwardModel.model.functions.map (·.name)
#guard ["valueOf", "forward", "stored"].all rootNames.contains

end SolidityImportSmoke.TerminalForwardChecks
