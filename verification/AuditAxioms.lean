import Lean
import BillingProofs

open Lean

def allowedAxioms : List Name := [
  ``propext,
  ``Classical.choice,
  ``Quot.sound
]

/--
  H01 Fix: Explicitly lock every publicly-advertised guarantee theorem name so an autonomous
  refactor can never delete or rename a guarantee theorem while padding helper lemma counts.
-/
def requiredPublicTheorems : List Name := [
  `MachSTTBilling.min_billable_ge_15,
  `MachSTTBilling.cost_pos_of_rate_pos,
  `MachSTTBilling.cost_monotone,
  `MachSTTBilling.hold_le_available,
  `MachSTTBilling.settled_never_exceeds_hold_or_available,
  `MachSTTBilling.budget_hold_liveness,
  `MachSTTBilling.fifo_conservation_of_funds,
  `MachSTTBilling.fifo_charge_exact_of_le_sum,
  `MachSTTBilling.fifo_strict_earliest_expiry_priority,
  `MachSTTBilling.reserveHold_exact_iff,
  `MachSTTBilling.selectHoldExpiry_sound,
  `MachSTTBilling.selectHoldExpiry_liveness_of_grant,
  `MachSTTBilling.settleHold_no_expiry_freeride_and_preserves_valid,
  `MachSTTBilling.releaseWithInspectionFee_preserves_valid,
  `MachSTTBilling.evictDeficitHolds_restores_valid,
  `MachSTTBilling.resolveTierRank_monotone,
  `MachSTTBilling.grantTier_monotonic_floor
]

def main : IO UInt32 := do
  initSearchPath (← findSysroot) ["."]
  let env ← importModules #[{ module := `BillingProofs }] {}
  let coreCtx : Core.Context := { fileName := "<audit>", fileMap := default }
  let decls : Array (Name × ConstantInfo) :=
    env.constants.fold (init := #[]) fun acc declName cinfo =>
      if (`MachSTTBilling).isPrefixOf declName then
        acc.push (declName, cinfo)
      else
        acc

  let mut thmCount : Nat := 0
  let mut foundTheorems : List Name := []
  let mut violations : List String := []

  for (declName, cinfo) in decls do
    if cinfo.isUnsafe then
      violations := s!"UNSAFE declaration forbidden: {declName}" :: violations
    match cinfo with
    | ConstantInfo.axiomInfo _ =>
        violations := s!"CUSTOM AXIOM forbidden: {declName}" :: violations
    | ConstantInfo.thmInfo _ =>
        if !declName.isInternalDetail then
          thmCount := thmCount + 1
          foundTheorems := declName :: foundTheorems
        let axs ← (collectAxioms declName : CoreM (Array Name)).toIO' coreCtx { env }
        for ax in axs do
          if !(allowedAxioms.contains ax) then
            violations := s!"DISALLOWED AXIOM '{ax}' used by theorem '{declName}'" :: violations
    | _ => pure ()

  for reqThm in requiredPublicTheorems do
    if !(foundTheorems.contains reqThm) then
      violations := s!"MISSING REQUIRED PUBLIC THEOREM: {reqThm}" :: violations

  if !violations.isEmpty then
    for v in violations.reverse do
      IO.eprintln s!"[LEAN AXIOM AUDIT FAIL] {v}"
    return 1

  if thmCount < 30 then
    IO.eprintln s!"[LEAN AXIOM AUDIT FAIL] Expected >= 30 user theorems in MachSTTBilling, found {thmCount}"
    return 1

  IO.println s!"[LEAN AXIOM AUDIT PASS] Verified {thmCount} theorems in MachSTTBilling (0 sorryAx, 0 native_decide, 0 custom axioms)."
  return 0
