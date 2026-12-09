import Verity.Core.Model.Denote

/-! # Raw transaction dispatch

The compiler-free entry that turns a transaction's *physical* calldata bytes into one of the
contract's source entrypoints.

Selection is by bytes, not by a caller-supplied name: four or more bytes own an ordinary selector
match, anything shorter can only reach the fallback, and a contract with no fallback rejects short
or unknown input with an exact empty revert. Decoding is by physical ABI head: a scalar parameter is
bound only when its complete 32-byte word is present, so a 31-byte argument is *absent* rather than a
padded word, and a full word followed by a trailing byte is valid.

A payload the contract cannot route is an `Except`-valued setup result (no fallback), kept distinct
from a `DenoteResult` that reverts, so a harness cannot mistake a modelling gap for a Solidity
revert.
-/

namespace Compiler.CompilationModel.Denote

open Compiler.CompilationModel

/-- What a physical payload selects: an ordinary function (with the selector that matched) or the
contract's fallback. -/
inductive RawSelection where
  | ordinary (selector : Nat) (fn : FunctionSpec)
  | fallback (fn : FunctionSpec)
  deriving Repr

/-- A contract's source dispatch surface: ordinary entries keyed by their selector, plus at most one
fallback selected by declaration kind. `receive` is deliberately absent — it is unsupported and is
refused at import rather than silently folded into the fallback. -/
structure SourceDispatch where
  /-- Ordinary external functions with their four-byte selectors, in source order. -/
  entries : List (Nat × FunctionSpec)
  /-- The `fallback()` declaration, if the contract has one. -/
  fallback : Option FunctionSpec := none

namespace SourceDispatch

/-- The ordinary function owning a selector, if any. -/
def lookup (d : SourceDispatch) (selector : Nat) : Option FunctionSpec :=
  (d.entries.find? (fun entry => entry.1 == selector)).map (fun entry => entry.2)

/-- Every selector the contract exposes. -/
def selectors (d : SourceDispatch) : List Nat := d.entries.map (fun entry => entry.1)

/-- The four-byte selector word of a payload, as a number. -/
def selectorOf (bytes : List UInt8) : Nat :=
  ((bytes.take 4).foldl (fun acc b => acc * 256 + b.toNat) 0) % 2 ^ 32

/-- Physical selection. Four or more bytes name an ordinary selector; a match owns the call whether
or not its arguments decode. Anything shorter — and any unmatched selector — can only reach the
fallback, and a contract without one rejects the call. -/
def selectRaw (d : SourceDispatch) (bytes : List UInt8) : Except String RawSelection :=
  if bytes.length < 4 then
    match d.fallback with
    | some fn => .ok (.fallback fn)
    | none => .error "source calldata is shorter than four bytes and the contract has no fallback"
  else
    match d.lookup (selectorOf bytes) with
    | some fn => .ok (.ordinary (selectorOf bytes) fn)
    | none =>
        match d.fallback with
        | some fn => .ok (.fallback fn)
        | none => .error "source selector matches no function and the contract has no fallback"

theorem selectRaw_short_fallback (d : SourceDispatch) (bytes : List UInt8) (fn : FunctionSpec)
    (hlen : bytes.length < 4) (hfb : d.fallback = some fn) :
    d.selectRaw bytes = .ok (.fallback fn) := by
  simp [selectRaw, hlen, hfb]

theorem selectRaw_short_no_fallback (d : SourceDispatch) (bytes : List UInt8)
    (hlen : bytes.length < 4) (hfb : d.fallback = none) :
    ∃ msg, d.selectRaw bytes = .error msg := by
  refine ⟨"source calldata is shorter than four bytes and the contract has no fallback", ?_⟩
  simp [selectRaw, hlen, hfb]

theorem selectRaw_matched (d : SourceDispatch) (bytes : List UInt8) (fn : FunctionSpec)
    (hlen : ¬ bytes.length < 4) (hlookup : d.lookup (selectorOf bytes) = some fn) :
    d.selectRaw bytes = .ok (.ordinary (selectorOf bytes) fn) := by
  simp [selectRaw, hlen, hlookup]

theorem selectRaw_unmatched_no_fallback (d : SourceDispatch) (bytes : List UInt8)
    (hlen : ¬ bytes.length < 4) (hlookup : d.lookup (selectorOf bytes) = none)
    (hfb : d.fallback = none) :
    ∃ msg, d.selectRaw bytes = .error msg := by
  refine ⟨"source selector matches no function and the contract has no fallback", ?_⟩
  unfold selectRaw
  rw [if_neg hlen, hlookup]
  simp [hfb]

theorem selectRaw_unmatched_fallback (d : SourceDispatch) (bytes : List UInt8)
    (fn : FunctionSpec) (hlen : ¬ bytes.length < 4)
    (hlookup : d.lookup (selectorOf bytes) = none) (hfb : d.fallback = some fn) :
    d.selectRaw bytes = .ok (.fallback fn) := by
  simp [selectRaw, hlen, hlookup, hfb]

end SourceDispatch

/-- Static scalar types occupy exactly one ABI word. -/
def isStaticScalar : ParamType → Bool
  | .uint256 | .int256 | .uint8 | .uint16 | .uintN _ | .intN _ | .bytesN _ | .address
  | .bool | .bytes32 => true
  | .newtypeOf _ base => isStaticScalar base
  | _ => false

/-- Walk a scalar-parameter head, taking each parameter's own 32 bytes from the payload. -/
def rawArgumentWords.go : List Param → Nat → List UInt8 → Option (List Nat)
  | [], _, _ => some []
  | p :: ps, off, bytes =>
      if isStaticScalar p.ty then
        if off + 32 ≤ bytes.length then
          match rawArgumentWords.go ps (off + 32) bytes with
          | none => none
          | some rest => some (bytesToWordBigEndian ((bytes.drop off).take 32) :: rest)
        else none
      else none

/-- The physical ABI head of a scalar-parameter list. A parameter whose word is not completely
present makes the whole head absent — a 31-byte argument is not a padded word. -/
def rawArgumentWords (params : List Param) (bytes : List UInt8) : Option (List Nat) :=
  rawArgumentWords.go params 4 bytes

/-- Bind an ordinary function's parameters from the physical payload. Binding reuses the legacy
word-shaped binder, so a raw call and a word call carrying the same argument words produce the same
environment. -/
def bindRaw (selector : Nat) (fn : FunctionSpec) (bytes : List UInt8) : Option Env :=
  (rawArgumentWords fn.params bytes).bind fun words => bindExternalParams selector fn.params words

theorem rawArgumentWords_nil (bytes : List UInt8) : rawArgumentWords [] bytes = some [] := rfl

theorem rawArgumentWords_absent (p : Param) (ps : List Param) (bytes : List UInt8) (off : Nat)
    (hscalar : isStaticScalar p.ty = true) (hlen : bytes.length < off + 32) :
    rawArgumentWords.go (p :: ps) off bytes = none := by
  simp [rawArgumentWords.go, hscalar, Nat.not_le.mpr hlen]

/-- A head whose first word is not completely present yields no bindings at all: the call cannot
be decoded, so it must revert rather than read a padded word. -/
theorem bindRaw_incomplete (selector : Nat) (p : Param) (ps : List Param)
    (bytes : List UInt8) (hscalar : isStaticScalar p.ty = true)
    (hlen : bytes.length < 4 + 32) :
    bindRaw selector { name := "", params := p :: ps, returnType := none, body := [] } bytes =
      none := by
  have hgo : rawArgumentWords.go (p :: ps) 4 bytes = none :=
    rawArgumentWords_absent p ps bytes 4 hscalar hlen
  simp [bindRaw, rawArgumentWords, hgo]

/-- A parameter that is not a static scalar is refused on the raw path rather than read from the
intentionally empty word view. -/
theorem rawArgumentWords_dynamic (p : Param) (ps : List Param) (bytes : List UInt8) (off : Nat)
    (hscalar : isStaticScalar p.ty = false) :
    rawArgumentWords.go (p :: ps) off bytes = none := by
  simp [rawArgumentWords.go, hscalar]

/-- The EVM's empty revert: a call the contract rejects without a reason string. -/
def emptyRevert (oracle : DenoteOracle) (spec : CompilationModel)
    (world : Verity.ContractState) : DenoteResult :=
  { (revertedResult oracle spec world) with revertData := some [] }

/-- The frame a raw transaction runs in: transaction environment already installed, then the
payload's own bytes. -/
def rawFrame (world : Verity.ContractState) (bindings : Env) (selector : Nat)
    (bytes : List UInt8) (errors : List ErrorDef)
    (immutables : String → Verity.Core.Uint256)
    (byteCalls : ByteCallEnvironment) : DenoteState :=
  withRawFrame
    { world := world
      bindings := bindings
      selector := selector
      errors := errors
      immutable := immutables
      byteCallAdversary := byteCalls.adversary
      byteCallGas := byteCalls.gas
      selfDelegate := byteCalls.selfDelegate } bytes

/-- Execute a selected entrypoint on a frame entered through the transaction's own bytes. -/
def denoteSelected (oracle : DenoteOracle) (spec : CompilationModel) (fn : FunctionSpec)
    (bindings : Env) (selector : Nat) (bytes : List UInt8)
    (world : Verity.ContractState) (immutables : String → Verity.Core.Uint256)
    (byteCalls : ByteCallEnvironment) : DenoteResult :=
  let frame := rawFrame world bindings selector bytes spec.errors immutables byteCalls
  match execStmtList oracle (effectiveFields spec) frame fn.body with
  | .continue st => successResult oracle spec st.world none
  | .stop st => successResult oracle spec st.world none
      (returnWords := st.observedReturnWords.getD [])
      (returnData := st.observedReturnBytes)
  | .return value st => successResult oracle spec st.world (some value)
  | .revert => emptyRevert oracle spec world
  | .revertWithData data => { (revertedResult oracle spec world) with revertData := some data }

/-- The raw transaction entry: select by bytes, decode the physical head, execute. A payload that
selects nothing reverts with exactly `0x`, and so does a matched selector whose argument head is
incomplete — an ordinary selector owns the call on both success and decode failure, and never falls
back to the fallback body. -/
def denoteRaw (oracle : DenoteOracle) (spec : CompilationModel) (d : SourceDispatch)
    (bytes : List UInt8) (tx : DenoteTransaction) (initialWorld : Verity.ContractState)
    (byteCalls : ByteCallEnvironment := {})
    (immutables : String → Verity.Core.Uint256 := fun _ => 0) : DenoteResult :=
  let worldWithTx := withTransactionContext initialWorld tx
  match d.selectRaw bytes with
  | .error _ => emptyRevert oracle spec worldWithTx
  | .ok (.fallback fn) => denoteSelected oracle spec fn [] 0 bytes worldWithTx immutables byteCalls
  | .ok (.ordinary selector fn) =>
      match bindRaw selector fn bytes with
      | none => emptyRevert oracle spec worldWithTx
      | some bindings =>
          denoteSelected oracle spec fn bindings selector bytes worldWithTx immutables byteCalls

/-- A contract with no fallback rejects a payload shorter than four bytes, and rejects it as an
exact empty revert rather than a decode of a padded word. -/
theorem denoteRaw_short_no_fallback_reverts (oracle : DenoteOracle) (spec : CompilationModel)
    (d : SourceDispatch) (bytes : List UInt8) (tx : DenoteTransaction)
    (world : Verity.ContractState) (byteCalls : ByteCallEnvironment)
    (immutables : String → Verity.Core.Uint256)
    (hlen : bytes.length < 4) (hfb : d.fallback = none) :
    (denoteRaw oracle spec d bytes tx world byteCalls immutables).success = false ∧
      (denoteRaw oracle spec d bytes tx world byteCalls immutables).revertData = some [] := by
  obtain ⟨msg, hsel⟩ := d.selectRaw_short_no_fallback bytes hlen hfb
  simp [denoteRaw, hsel, emptyRevert, revertedResult]

/-- A frame entered through raw bytes reports the payload's own length. -/
theorem withRawFrame_calldataSize (state : DenoteState) (bytes : List UInt8) :
    (withRawFrame state bytes).world.calldataSize = Verity.Core.Uint256.ofNat bytes.length := rfl

/-- A raw frame carries no word-shaped calldata: the raw view is the single source of truth. -/
theorem withRawFrame_calldata (state : DenoteState) (bytes : List UInt8) :
    (withRawFrame state bytes).world.calldata = [] := rfl

/-- A raw frame's selector is absent below four bytes: `0` here means "no selector", not selector
zero. -/
theorem withRawFrame_selector_short (state : DenoteState) (bytes : List UInt8)
    (hlen : bytes.length < 4) : (withRawFrame state bytes).selector = 0 := by
  simp [withRawFrame, hlen]

end Compiler.CompilationModel.Denote
