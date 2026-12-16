import Compiler.SolidityImport.Import
import Compiler.SolidityImport.SequenceRunner
import Compiler.SolidityImport.Differential
import Compiler.CompilationModel
import Compiler.Codegen
import Compiler.Yul.PrettyPrint

namespace SolidityImportSmoke.MemoryStructMemberAssignModel
open Compiler.CompilationModel
solidity_import imported from "Contracts/SolidityImportSmoke" entry "MemoryStructMemberAssign.sol"
  using { evmVersion := "osaka", viaIR := true, optimizerRuns := some 466, bytecodeHash := "none" }
  contract MemoryStructMemberAssignFixture
  function increaseBorrow(Cache,uint256)
  function assignSimple(Cache,uint256)
  function assignTernary(Cache,bool,uint256)
  function assignAsset(Cache,address)
  function assignRevertingRhs(Cache,uint256)
  function assignThenRead(Cache,uint256,uint256)
  function readAll()
def model : CompilationModel := imported.model
def oracle : Denote.DenoteOracle := SolidityImport.Differential.oracle
end SolidityImportSmoke.MemoryStructMemberAssignModel

def main (args : List String) : IO UInt32 := do
  match args with
  | ["compile", selectorsFile, output] =>
      let parsed ← IO.ofExcept (Lean.Json.parse (← IO.FS.readFile selectorsFile))
      let selectors ← IO.ofExcept do
        (← parsed.getArr?).toList.mapM fun j => j.getNat?
      let compiled ← IO.ofExcept (Compiler.CompilationModel.compile
        SolidityImportSmoke.MemoryStructMemberAssignModel.model selectors .osaka)
      IO.FS.writeFile output (Compiler.Yul.render (Compiler.emitYulSpilled compiled))
      return 0
  | _ =>
      Compiler.CompilationModel.SolidityImport.SequenceRunner.run
        SolidityImportSmoke.MemoryStructMemberAssignModel.model
        SolidityImportSmoke.MemoryStructMemberAssignModel.oracle args
