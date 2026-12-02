import Compiler.SolidityImport.Import
import Compiler.SolidityImport.Differential
import Compiler.SolidityImport.SequenceRunner
import Compiler.SolidityImport.CallResponderMocks
import Compiler.CompilationModel
import Compiler.Codegen
import Compiler.Yul.PrettyPrint

/-! Differential driver for the focused mutable flat `memory` struct slice
(`MutableFlatMemorySlice.sol`): one local flat memory struct, one internal helper, one plain `=`
member write, plus the storage-copy control and a read-only helper. -/
namespace SolidityImportSmoke.MutableFlatMemorySliceModel
open Compiler.CompilationModel
solidity_import imported from "Contracts/SolidityImportSmoke" entry "MutableFlatMemorySlice.sol"
  using { evmVersion := "osaka", viaIR := true, optimizerRuns := some 466, bytecodeHash := "none" }
  contract MutableFlatMemorySlice
  function writeDirect(uint256)
  function writeStorageCopy(uint256)
  function readOnly(uint256)
  function readBothRoot(uint256)
  function writeOneRoot(uint256)
  function writeOneTemporary(uint256)
  function storedA()
  function read()
def model : CompilationModel := imported.model
def oracle : Denote.DenoteOracle := SolidityImport.Differential.oracle
end SolidityImportSmoke.MutableFlatMemorySliceModel

def main (args : List String) : IO UInt32 := do
  match args with
  | ["compile", selectorsFile, output] =>
      let parsed ← IO.ofExcept (Lean.Json.parse (← IO.FS.readFile selectorsFile))
      let selectors ← IO.ofExcept do
        (← parsed.getArr?).toList.mapM fun j => j.getNat?
      let compiled ← IO.ofExcept (Compiler.CompilationModel.compile
        SolidityImportSmoke.MutableFlatMemorySliceModel.model selectors .osaka)
      IO.FS.writeFile output (Compiler.Yul.render (Compiler.emitYulSpilled compiled))
      return 0
  | _ =>
      -- No external calls in this fixture, so no byte-call environment is configured.
      Compiler.CompilationModel.SolidityImport.SequenceRunner.run
        SolidityImportSmoke.MutableFlatMemorySliceModel.model
        SolidityImportSmoke.MutableFlatMemorySliceModel.oracle args
