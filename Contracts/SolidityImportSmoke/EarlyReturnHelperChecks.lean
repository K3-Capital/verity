import Contracts.SolidityImportSmoke.EarlyReturnHelperModel

namespace SolidityImportSmoke.EarlyReturnHelperChecks

-- The caller keeps running after a call whose body returns on one path and reverts on the
-- other: the statement after the call is imported, and the function has no reentrancy window.
#guard match EarlyReturnHelperModel.model.functions.find? (·.name == "run") with
  | some fn => !fn.reentrancyTrusted && !fn.reentrancyAdversarial && !fn.allowPostInteractionWrites
  | none => false

-- The same two statements in a root body (`if (flag) return;` then `revert`).
#guard match EarlyReturnHelperModel.model.functions.find? (·.name == "tail") with
  | some fn => !fn.reentrancyTrusted && !fn.reentrancyAdversarial
  | none => false

private def rootNames : List String := EarlyReturnHelperModel.model.functions.map (·.name)
#guard ["run", "tail", "last"].all rootNames.contains

end SolidityImportSmoke.EarlyReturnHelperChecks
