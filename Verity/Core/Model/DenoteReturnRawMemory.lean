import Verity.Core.Model.Denote

/-! Kernel-checked lemmas for the closed raw-slice `return(offset, size)` transport
(`Compiler.ECM.SolidityReturnRawMemory`): the exact in-bounds slice, a zero size at any offset, and
the oversized (including wrapped) failure. The argument-evaluation hypothesis is the caller's, as
in `DenoteExternalCodeCopy.executeByteReturnMemory_eq`: this file states what the transport does
with the two words, not how the importer evaluates them. -/

namespace Compiler.CompilationModel.DenoteReturnRawMemory

open Denote

theorem module_beq_self :
    (Compiler.ECM.SolidityReturnRawMemory.module ==
      Compiler.ECM.SolidityReturnRawMemory.module) = true := by
  decide

/-- A zero size reads nothing and succeeds at any offset with exactly no bytes. -/
theorem executeByteReturnRawMemory_zero (oracle : DenoteOracle) (fields : List Field)
    (state : DenoteState) (offset : Nat)
    (hargs : evalExprList oracle fields state [Expr.literal offset, Expr.literal 0] =
      some [offset, 0]) :
    executeByteReturnRawMemory oracle fields state
        Compiler.ECM.SolidityReturnRawMemory.module [.literal offset, .literal 0] =
      .ok (.stop { state with observedReturnBytes := some [], observedStop := false }) := by
  simp only [executeByteReturnRawMemory, hargs, module_beq_self, if_true]
  rfl

/-- An in-bounds slice returns exactly the physical bytes in `[offset, offset + size)`. -/
theorem executeByteReturnRawMemory_slice (oracle : DenoteOracle) (fields : List Field)
    (state : DenoteState) (offset size : Nat)
    (hargs : evalExprList oracle fields state [Expr.literal offset, Expr.literal size] =
      some [offset, size])
    (hbound : offset + size ≤ yulMemoryCallRangeLimit) :
    executeByteReturnRawMemory oracle fields state
        Compiler.ECM.SolidityReturnRawMemory.module [.literal offset, .literal size] =
      .ok (.stop { state with
        observedReturnBytes :=
          some ((List.range size).map fun index =>
            UInt8.ofNat (state.world.physicalByte (offset + index)).val)
        observedStop := false }) := by
  unfold executeByteReturnRawMemory
  simp only [hargs, module_beq_self, if_true]
  by_cases h : size = 0
  · subst h
    simp
    rfl
  · have hover : ¬ yulMemoryCallRangeLimit < offset + size := Nat.not_lt.mpr hbound
    simp [hover]
    rfl

/-- A nonempty range beyond the memory bound is an exceptional halt with no return data; it is
never allocated, truncated into a success, or turned into an empty return. -/
theorem executeByteReturnRawMemory_oversized (oracle : DenoteOracle) (fields : List Field)
    (state : DenoteState) (offset size : Nat)
    (hargs : evalExprList oracle fields state [Expr.literal offset, Expr.literal size] =
      some [offset, size])
    (hsize : size ≠ 0) (hover : yulMemoryCallRangeLimit < offset + size) :
    executeByteReturnRawMemory oracle fields state
        Compiler.ECM.SolidityReturnRawMemory.module [.literal offset, .literal size] =
      .ok (.revertWithData []) := by
  unfold executeByteReturnRawMemory
  simp only [hargs, module_beq_self, if_true]
  simp [hsize, hover]
  rfl

/-- The wrapped size of `sub(returndatasize(), 64)` below 64 is far above the bound, so a short
`returndatasize()` cannot become an empty success. -/
theorem executeByteReturnRawMemory_wrapped (oracle : DenoteOracle) (fields : List Field)
    (state : DenoteState) (offset : Nat)
    (hargs : evalExprList oracle fields state
      [Expr.literal offset, Expr.literal (2 ^ 256 - 64)] = some [offset, 2 ^ 256 - 64]) :
    executeByteReturnRawMemory oracle fields state
        Compiler.ECM.SolidityReturnRawMemory.module
        [.literal offset, .literal (2 ^ 256 - 64)] =
      .ok (.revertWithData []) := by
  have hsize : (2 ^ 256 - 64) ≠ 0 := by decide
  have hbig : yulMemoryCallRangeLimit < 2 ^ 256 - 64 := by decide
  have hle : (2 ^ 256 - 64) ≤ offset + (2 ^ 256 - 64) := by
    rw [Nat.add_comm]
    exact Nat.le_add_right _ _
  exact executeByteReturnRawMemory_oversized oracle fields state offset _ hargs hsize
    (Nat.lt_of_lt_of_le hbig hle)

end Compiler.CompilationModel.DenoteReturnRawMemory
