/-
  Formal specification and machine-checked proofs for MachSTT's integer billing,
  Budget-Capped Pre-Auth Hold (safety + liveness, zero dead branches), 180-day FIFO
  credit deduction kernel, and concurrent multi-hold timestamped WalletDO state machine
  (necessary-and-sufficient exact horizon reservation completeness, dynamic short-expiry
  hold TTL clamping, expiry-crossing settlement guarantee, and 15-second inspection fee safety).

  Mirrors production implementation 1-to-1:
    - `shared/brand.ts`: `computeTranscriptionCost`, `computeBudgetCappedHold`, `resolveOrgTierForCumulativePaid`
    - `api/src/domain/wallet-engine.ts`: `reserve`, `settle`, `release`, `revokeByExternalEvent`, `deductFifoGrants`
-/

set_option autoImplicit false

namespace MachSTTBilling

def minBillableSeconds : Nat := 15

def billableSeconds (rawCeilSeconds : Nat) : Nat :=
  max minBillableSeconds rawCeilSeconds

/-- Exact integer ceiling of `(billableSeconds * ratePerHour) / 3600` in micro_usd. -/
def costMicroUsd (ratePerHour : Nat) (rawCeilSeconds : Nat) : Nat :=
  (billableSeconds rawCeilSeconds * ratePerHour + 3599) / 3600

/--
  Budget-Capped Pre-Auth Hold (zero unreachable branches):
  Returns `some (maxAllowedSeconds, holdMicroUsd)` whenever `ratePerHour > 0` and
  `avail` covers at least `minBillableSeconds`; otherwise `none`.
-/
def computeBudgetCappedHold (ratePerHour : Nat) (avail : Nat) (tierMaxSeconds : Nat) : Option (Nat × Nat) :=
  if ratePerHour = 0 then
    none
  else
    let minCost := costMicroUsd ratePerHour minBillableSeconds
    if avail < minCost then
      none
    else
      let affordableWholeSeconds := (avail * 3600) / ratePerHour
      let clampedSeconds := min tierMaxSeconds (max minBillableSeconds affordableWholeSeconds)
      let holdCost := costMicroUsd ratePerHour clampedSeconds
      some (clampedSeconds, holdCost)

/--
  180-day FIFO grant deduction over unexpired grants sorted by `expires_at ASC`.
  Returns `(remainingGrants, actuallyCharged)`.
-/
def fifoDeduct : List Nat → Nat → List Nat × Nat
  | [], _ => ([], 0)
  | g :: gs, remToCharge =>
      let take := min g remToCharge
      let g' := g - take
      let (gs', restCharged) := fifoDeduct gs (remToCharge - take)
      (g' :: gs', take + restCharged)

def sumList : List Nat → Nat
  | [] => 0
  | x :: xs => x + sumList xs

/-! ## Theorem 1: Minimum 15-second billing floor & non-zero positivity -/

theorem min_billable_ge_15 (d : Nat) : minBillableSeconds ≤ billableSeconds d := by
  unfold billableSeconds minBillableSeconds
  omega

theorem cost_pos_of_rate_pos (rate d : Nat) (hr : 0 < rate) : 0 < costMicroUsd rate d := by
  unfold costMicroUsd
  have hb : 15 ≤ billableSeconds d := min_billable_ge_15 d
  have hmul : 15 ≤ billableSeconds d * rate := by
    have h1 : 15 * 1 ≤ billableSeconds d * rate := Nat.mul_le_mul hb hr
    omega
  omega

/-! ## Theorem 2: Monotonicity of cost with respect to duration -/

theorem billable_monotone {d1 d2 : Nat} (h : d1 ≤ d2) : billableSeconds d1 ≤ billableSeconds d2 := by
  unfold billableSeconds minBillableSeconds
  omega

theorem div_le_div_right {a b c : Nat} (h : a ≤ b) : a / c ≤ b / c := by
  by_cases hc : c = 0
  · subst hc; simp
  · exact Nat.div_le_div_right h

theorem cost_monotone (rate : Nat) {d1 d2 : Nat} (h : d1 ≤ d2) :
    costMicroUsd rate d1 ≤ costMicroUsd rate d2 := by
  unfold costMicroUsd
  have hb : billableSeconds d1 ≤ billableSeconds d2 := billable_monotone h
  have hmul : billableSeconds d1 * rate ≤ billableSeconds d2 * rate :=
    Nat.mul_le_mul_right rate hb
  have hadd : billableSeconds d1 * rate + 3599 ≤ billableSeconds d2 * rate + 3599 := by
    omega
  exact div_le_div_right hadd

/-! ## Theorem 3: Budget-Capped Hold No-Overdraft Safety & Liveness (No False Rejection) -/

theorem clamped_cost_le_avail
    (rate avail tierMax : Nat)
    (_hr : 0 < rate)
    (hmin : costMicroUsd rate minBillableSeconds ≤ avail) :
    costMicroUsd rate (min tierMax (max minBillableSeconds ((avail * 3600) / rate))) ≤ avail := by
  have hclamp_le :
      min tierMax (max minBillableSeconds ((avail * 3600) / rate)) ≤
        max minBillableSeconds ((avail * 3600) / rate) := by
    omega
  have hmono :
      costMicroUsd rate (min tierMax (max minBillableSeconds ((avail * 3600) / rate))) ≤
        costMicroUsd rate (max minBillableSeconds ((avail * 3600) / rate)) :=
    cost_monotone rate hclamp_le
  by_cases hlt : (avail * 3600) / rate < minBillableSeconds
  · have hmax_eq : max minBillableSeconds ((avail * 3600) / rate) = minBillableSeconds := by
      unfold minBillableSeconds at hlt ⊢
      omega
    have hstep : costMicroUsd rate (max minBillableSeconds ((avail * 3600) / rate)) ≤ avail := by
      rw [hmax_eq]
      exact hmin
    exact Nat.le_trans hmono hstep
  · have hge : minBillableSeconds ≤ (avail * 3600) / rate := by omega
    have hmax_eq : max minBillableSeconds ((avail * 3600) / rate) = (avail * 3600) / rate := by
      omega
    have hbill_eq : billableSeconds ((avail * 3600) / rate) = (avail * 3600) / rate := by
      unfold billableSeconds
      omega
    have hmul_le : ((avail * 3600) / rate) * rate ≤ avail * 3600 :=
      Nat.div_mul_le_self (avail * 3600) rate
    have haff_cost : costMicroUsd rate ((avail * 3600) / rate) ≤ avail := by
      unfold costMicroUsd
      rw [hbill_eq]
      have hadd : ((avail * 3600) / rate) * rate + 3599 ≤ avail * 3600 + 3599 := by omega
      have hdiv : (((avail * 3600) / rate) * rate + 3599) / 3600 ≤ (avail * 3600 + 3599) / 3600 :=
        div_le_div_right hadd
      have hceil : (avail * 3600 + 3599) / 3600 = avail := by omega
      omega
    have hstep : costMicroUsd rate (max minBillableSeconds ((avail * 3600) / rate)) ≤ avail := by
      rw [hmax_eq]
      exact haff_cost
    exact Nat.le_trans hmono hstep

theorem hold_le_available
    {rate avail tierMax maxS hold : Nat}
    (h : computeBudgetCappedHold rate avail tierMax = some (maxS, hold)) :
    hold ≤ avail := by
  unfold computeBudgetCappedHold at h
  simp only at h
  split at h
  · contradiction
  · rename_i hr0
    split at h
    · contradiction
    · rename_i hnotlt
      injection h with hpair
      injection hpair with hmax hhold
      have hr : 0 < rate := by omega
      have hmin : costMicroUsd rate minBillableSeconds ≤ avail := by omega
      rw [← hhold]
      exact clamped_cost_le_avail rate avail tierMax hr hmin

/--
  Liveness Guarantee (Zero False Rejection):
  Every non-zero-rate request whose available balance covers the 15-second minimum
  is guaranteed to succeed (`isSome = true`) without rounding-error rejection.
-/
theorem budget_hold_liveness
    (rate avail tierMax : Nat)
    (hr : 0 < rate)
    (hmin : costMicroUsd rate minBillableSeconds ≤ avail) :
    (computeBudgetCappedHold rate avail tierMax).isSome = true := by
  unfold computeBudgetCappedHold
  have hr0 : ¬ (rate = 0) := by omega
  have hnotlt : ¬ (avail < costMicroUsd rate minBillableSeconds) := by omega
  simp [hr0, hnotlt]

theorem settled_never_exceeds_hold_or_available
    {rate avail tierMax maxS hold d : Nat}
    (h : computeBudgetCappedHold rate avail tierMax = some (maxS, hold))
    (hd : d ≤ maxS) :
    costMicroUsd rate d ≤ hold ∧ costMicroUsd rate d ≤ avail := by
  have hhold_le_avail : hold ≤ avail := hold_le_available h
  have hhold_eq : hold = costMicroUsd rate maxS := by
    unfold computeBudgetCappedHold at h
    simp only at h
    split at h
    · contradiction
    · split at h
      · contradiction
      · injection h with hpair
        injection hpair with hmax hhold
        rw [← hhold, hmax]
  have hcost_le_max : costMicroUsd rate d ≤ costMicroUsd rate maxS :=
    cost_monotone rate hd
  have hcost_le_hold : costMicroUsd rate d ≤ hold := by
    rw [hhold_eq]
    exact hcost_le_max
  exact ⟨hcost_le_hold, Nat.le_trans hcost_le_hold hhold_le_avail⟩

/-! ## Theorem 4: 180-Day FIFO Conservation, Exact Charge Collection, and Strict Priority -/

theorem fifo_conservation_of_funds (grants : List Nat) (charge : Nat) :
    sumList (fifoDeduct grants charge).1 + (fifoDeduct grants charge).2 = sumList grants := by
  induction grants generalizing charge with
  | nil =>
      simp [fifoDeduct, sumList]
  | cons g gs ih =>
      simp only [fifoDeduct, sumList]
      have hsub := ih (charge - min g charge)
      omega

theorem fifo_charge_bounded (grants : List Nat) (charge : Nat) :
    (fifoDeduct grants charge).2 ≤ charge ∧ (fifoDeduct grants charge).2 ≤ sumList grants := by
  induction grants generalizing charge with
  | nil =>
      simp [fifoDeduct, sumList]
  | cons g gs ih =>
      simp only [fifoDeduct, sumList]
      have ⟨ih1, ih2⟩ := ih (charge - min g charge)
      omega

/--
  Exact Charge Collection Theorem:
  Whenever `charge ≤ sumList grants`, `fifoDeduct` collects `charged = charge`
  (strict equality, ruling out partial or $0 under-collection).
-/
theorem fifo_charge_exact_of_le_sum (grants : List Nat) (charge : Nat)
    (hcov : charge ≤ sumList grants) :
    (fifoDeduct grants charge).2 = charge := by
  induction grants generalizing charge with
  | nil =>
      simp [fifoDeduct, sumList] at hcov ⊢
      omega
  | cons g gs ih =>
      simp only [fifoDeduct, sumList] at hcov ⊢
      have hrem : charge - min g charge ≤ sumList gs := by omega
      have ih_eq := ih (charge - min g charge) hrem
      omega

theorem fifo_zero_charge_identity (grants : List Nat) :
    fifoDeduct grants 0 = (grants, 0) := by
  induction grants with
  | nil => rfl
  | cons g gs ih =>
      have hmin : min g 0 = 0 := by omega
      simp [fifoDeduct, hmin, ih]

theorem fifo_strict_earliest_expiry_priority (g : Nat) (gs : List Nat) (charge : Nat)
    (hrem : 0 < g - min g charge) :
    (fifoDeduct (g :: gs) charge).1 = (g - charge) :: gs := by
  simp only [fifoDeduct]
  have hle : charge < g := by omega
  have hmin : min g charge = charge := by omega
  have hzero : charge - min g charge = 0 := by omega
  rw [hzero, fifo_zero_charge_identity, hmin]

/-!
  ## Theorem 5: Concurrent Multi-Hold Timestamped WalletDO State Machine
  Models:
    - Multiple credit lots with distinct `expiresAt` timestamps (`ORDER BY expires_at_ms ASC`)
    - Up to 32+ concurrent in-flight holds (`do_holds`) with per-mode TTL (`expires_at_ms`)
    - Clock advancement across grant expiration boundaries while async jobs are in flight
    - Settlement (`settle`) proving 100% exact charge collection (zero expiry-crossing free-ride)
    - Fault release (`release`) with capped 15-second Economic-DoS inspection fee
-/

structure TimedGrant where
  remaining : Nat
  expiresAt : Nat
  deriving Repr, DecidableEq

structure TimedHold where
  holdId : Nat
  held : Nat
  expiresAt : Nat
  deriving Repr, DecidableEq

/-- Grants are ordered by `expiresAt ASC`, matching SQLite `ORDER BY expires_at_ms ASC`. -/
def SortedFrom : Nat → List TimedGrant → Prop
  | _, [] => True
  | lb, g :: gs => lb ≤ g.expiresAt ∧ SortedFrom g.expiresAt gs

/-- Sum of grant balances strictly unexpired after timestamp `t` (`expires_at_ms > t`). -/
def grantsAfter : List TimedGrant → Nat → Nat
  | [], _ => 0
  | g :: gs, t => (if t < g.expiresAt then g.remaining else 0) + grantsAfter gs t

/-- Sum of active holds strictly unexpired after timestamp `t` (`expires_at_ms > t`). -/
def holdsAfter : List TimedHold → Nat → Nat
  | [], _ => 0
  | h :: hs, t => (if t < h.expiresAt then h.held else 0) + holdsAfter hs t

/--
  Timestamped FIFO deduction over `do_grants`: skips lots with `expiresAt ≤ now`
  and deducts from unexpired lots (`now < expiresAt`) in earliest-expiry order.
-/
def timedFifoDeduct : List TimedGrant → Nat → Nat → List TimedGrant × Nat
  | [], _, _ => ([], 0)
  | g :: gs, now, remToCharge =>
      if now < g.expiresAt then
        let take := min g.remaining remToCharge
        let g' : TimedGrant := { remaining := g.remaining - take, expiresAt := g.expiresAt }
        let (gs', restCharged) := timedFifoDeduct gs now (remToCharge - take)
        (g' :: gs', take + restCharged)
      else
        let (gs', restCharged) := timedFifoDeduct gs now remToCharge
        (g :: gs', restCharged)

/--
  Universal Horizon Backing Invariant (`ValidWallet`):
  1. Grants are sorted in ascending expiration order (`SortedFrom 0 gs`).
  2. At EVERY future horizon `E ≥ now`, grants surviving past `E` cover all holds surviving past `E`.
-/
def ValidWallet (gs : List TimedGrant) (hs : List TimedHold) (now : Nat) : Prop :=
  SortedFrom 0 gs ∧ ∀ E : Nat, now ≤ E → holdsAfter hs E ≤ grantsAfter gs E

theorem grantsAfter_anti (gs : List TimedGrant) {t1 t2 : Nat} (h : t1 ≤ t2) :
    grantsAfter gs t2 ≤ grantsAfter gs t1 := by
  induction gs with
  | nil => simp [grantsAfter]
  | cons g gs ih =>
      simp only [grantsAfter]
      split <;> split <;> omega

theorem holdsAfter_anti (hs : List TimedHold) {t1 t2 : Nat} (h : t1 ≤ t2) :
    holdsAfter hs t2 ≤ holdsAfter hs t1 := by
  induction hs with
  | nil => simp [holdsAfter]
  | cons hd tl ih =>
      simp only [holdsAfter]
      split <;> split <;> omega

theorem holdsAfter_append (hs1 hs2 : List TimedHold) (t : Nat) :
    holdsAfter (hs1 ++ hs2) t = holdsAfter hs1 t + holdsAfter hs2 t := by
  induction hs1 with
  | nil => simp [holdsAfter]
  | cons h hs ih =>
      simp only [List.cons_append, holdsAfter, ih]
      omega

theorem grantsAfter_eq_of_sorted_gt (gs : List TimedGrant) {lb t1 t2 : Nat}
    (hsort : SortedFrom lb gs) (ht1 : t1 < lb) (ht2 : t2 < lb) :
    grantsAfter gs t1 = grantsAfter gs t2 := by
  induction gs generalizing lb with
  | nil => rfl
  | cons g gs ih =>
      obtain ⟨hlb, hrest⟩ := hsort
      have hg1 : t1 < g.expiresAt := by omega
      have hg2 : t2 < g.expiresAt := by omega
      have tail_eq := ih hrest hg1 hg2
      simp [grantsAfter, hg1, hg2, tail_eq]

theorem timedFifo_preserves_sorted (gs : List TimedGrant) (lb now charge : Nat)
    (hsort : SortedFrom lb gs) :
    SortedFrom lb (timedFifoDeduct gs now charge).1 := by
  induction gs generalizing lb charge with
  | nil => simp [timedFifoDeduct, SortedFrom]
  | cons g gs ih =>
      obtain ⟨hlb, hrest⟩ := hsort
      by_cases hact : now < g.expiresAt
      · simp only [timedFifoDeduct, hact, ↓reduceIte, SortedFrom]
        exact ⟨hlb, ih g.expiresAt (charge - min g.remaining charge) hrest⟩
      · simp only [timedFifoDeduct, hact, ↓reduceIte, SortedFrom]
        exact ⟨hlb, ih g.expiresAt charge hrest⟩

/-- Expired grant lots (`expiresAt ≤ now`) are never modified by `timedFifoDeduct`. -/
theorem timedFifo_never_touches_expired (gs : List TimedGrant) (now charge : Nat) :
    (timedFifoDeduct gs now charge).1.filter (fun g => decide (g.expiresAt ≤ now)) =
      gs.filter (fun g => decide (g.expiresAt ≤ now)) := by
  induction gs generalizing charge with
  | nil => rfl
  | cons g gs ih =>
      by_cases hact : now < g.expiresAt
      · have hexp : decide (g.expiresAt ≤ now) = false := by
          rw [decide_eq_false_iff_not]; omega
        simp [timedFifoDeduct, hact, hexp, ih]
      · have hexp : decide (g.expiresAt ≤ now) = true := by
          rw [decide_eq_true_eq]; omega
        simp [timedFifoDeduct, hact, hexp, ih]

theorem timedFifo_active_conservation (gs : List TimedGrant) (now charge : Nat) :
    grantsAfter (timedFifoDeduct gs now charge).1 now + (timedFifoDeduct gs now charge).2 =
      grantsAfter gs now := by
  induction gs generalizing charge with
  | nil => simp [timedFifoDeduct, grantsAfter]
  | cons g gs ih =>
      by_cases hact : now < g.expiresAt
      · simp only [timedFifoDeduct, hact, ↓reduceIte, grantsAfter]
        have hsub := ih (charge - min g.remaining charge)
        omega
      · simp only [timedFifoDeduct, hact, ↓reduceIte, grantsAfter, Nat.zero_add]
        exact ih charge

theorem timedFifo_exact_charge (gs : List TimedGrant) (now charge : Nat)
    (hcov : charge ≤ grantsAfter gs now) :
    (timedFifoDeduct gs now charge).2 = charge := by
  induction gs generalizing charge with
  | nil =>
      simp [grantsAfter] at hcov
      simp [timedFifoDeduct, hcov]
  | cons g gs ih =>
      by_cases hact : now < g.expiresAt
      · simp only [grantsAfter, hact, ↓reduceIte] at hcov
        simp only [timedFifoDeduct, hact, ↓reduceIte]
        have hrem : charge - min g.remaining charge ≤ grantsAfter gs now := by omega
        have ih_eq := ih (charge - min g.remaining charge) hrem
        omega
      · simp only [grantsAfter, hact, ↓reduceIte, Nat.zero_add] at hcov
        simp only [timedFifoDeduct, hact, ↓reduceIte]
        exact ih charge hcov

/--
  Horizon Suffix Exactness Lemma:
  Because `timedFifoDeduct` consumes earliest-expiring active lots first,
  for every horizon `E ≥ now`, post-deduction funds surviving past `E` equal
  `min (grantsAfter gs E) (grantsAfter gs now - charge)`.
-/
theorem timedFifo_grantsAfter_horizon
    (gs : List TimedGrant) (lb now E charge : Nat)
    (hsort : SortedFrom lb gs)
    (hE : now ≤ E) :
    grantsAfter (timedFifoDeduct gs now charge).1 E =
      min (grantsAfter gs E) (grantsAfter gs now - charge) := by
  induction gs generalizing lb charge with
  | nil => simp [timedFifoDeduct, grantsAfter]
  | cons g gs ih =>
      obtain ⟨_, hrest⟩ := hsort
      by_cases hact : now < g.expiresAt
      · by_cases hE_lt : E < g.expiresAt
        · -- Every lot in `g :: gs` survives past both `now` and `E`
          have htail_eq : grantsAfter gs E = grantsAfter gs now :=
            grantsAfter_eq_of_sorted_gt gs hrest hE_lt hact
          have hsort' : SortedFrom g.expiresAt (timedFifoDeduct gs now (charge - min g.remaining charge)).1 :=
            timedFifo_preserves_sorted gs g.expiresAt now (charge - min g.remaining charge) hrest
          have htail'_eq :
              grantsAfter (timedFifoDeduct gs now (charge - min g.remaining charge)).1 E =
                grantsAfter (timedFifoDeduct gs now (charge - min g.remaining charge)).1 now :=
            grantsAfter_eq_of_sorted_gt _ hsort' hE_lt hact
          have ih_E := ih g.expiresAt (charge - min g.remaining charge) hrest
          simp only [timedFifoDeduct, hact, ↓reduceIte, grantsAfter, hE_lt]
          rw [ih_E, htail_eq]
          omega
        · -- `now < g.expiresAt ≤ E`: `g` absorbs `charge` first before any post-`E` lot is touched
          have ih_E := ih g.expiresAt (charge - min g.remaining charge) hrest
          have hanti : grantsAfter gs E ≤ grantsAfter gs now := grantsAfter_anti gs hE
          simp only [timedFifoDeduct, hact, ↓reduceIte, grantsAfter, hE_lt]
          rw [ih_E]
          omega
      · have hnotE : ¬ (E < g.expiresAt) := by omega
        have ih_E := ih g.expiresAt charge hrest
        simp only [timedFifoDeduct, hact, ↓reduceIte, grantsAfter, hnotE, Nat.zero_add]
        exact ih_E

/-- Net unencumbered balance surviving strictly past timestamp `t`. -/
def netAvailAt (gs : List TimedGrant) (hs : List TimedHold) (t : Nat) : Nat :=
  grantsAfter gs t - holdsAfter hs t

/-- Minimum of `netAvailAt gs hs` across `now` and a list of interior horizon timestamps. -/
def minOverHorizons (gs : List TimedGrant) (hs : List TimedHold) (now : Nat) : List Nat → Nat
  | [] => netAvailAt gs hs now
  | t :: ts => min (netAvailAt gs hs t) (minOverHorizons gs hs now ts)

/-- Critical grant-expiration timestamps inside `(now, hExp)` where `grantsAfter` can drop. -/
def interiorGrantExpiries : List TimedGrant → Nat → Nat → List Nat
  | [], _, _ => []
  | g :: gs, now, hExp =>
      if now < g.expiresAt ∧ g.expiresAt < hExp then
        g.expiresAt :: interiorGrantExpiries gs now hExp
      else
        interiorGrantExpiries gs now hExp

/--
  Exact Necessary-and-Sufficient Horizon Available Balance (`exactHorizonAvail`):
  Evaluates `min_{E ∈ {now} ∪ {g.expiresAt | now < g.expiresAt < hExp}} (grantsAfter gs E - holdsAfter hs E)`.
  Mirrors `WalletEngine.computeExactHorizonAvailable(nowMs, expiresAtMs)` 1-to-1.
-/
def exactHorizonAvail (gs : List TimedGrant) (hs : List TimedHold) (now hExp : Nat) : Nat :=
  minOverHorizons gs hs now (interiorGrantExpiries gs now hExp)

theorem minOverHorizons_le_now (gs : List TimedGrant) (hs : List TimedHold) (now : Nat) (ts : List Nat) :
    minOverHorizons gs hs now ts ≤ netAvailAt gs hs now := by
  induction ts with
  | nil => simp [minOverHorizons]
  | cons t ts ih =>
      simp only [minOverHorizons]
      omega

theorem minOverHorizons_le_of_mem (gs : List TimedGrant) (hs : List TimedHold) (now : Nat)
    {t : Nat} {ts : List Nat} (hmem : t ∈ ts) :
    minOverHorizons gs hs now ts ≤ netAvailAt gs hs t := by
  induction ts with
  | nil => contradiction
  | cons hd tl ih =>
      simp only [minOverHorizons]
      rcases List.mem_cons.mp hmem with rfl | htl
      · omega
      · have hsub := ih htl
        omega

theorem le_minOverHorizons_of_forall (gs : List TimedGrant) (hs : List TimedHold) (now B : Nat) (ts : List Nat)
    (hnow : B ≤ netAvailAt gs hs now)
    (hall : ∀ t ∈ ts, B ≤ netAvailAt gs hs t) :
    B ≤ minOverHorizons gs hs now ts := by
  induction ts with
  | nil => exact hnow
  | cons hd tl ih =>
      simp only [minOverHorizons]
      have hhd : B ≤ netAvailAt gs hs hd := hall hd (List.mem_cons_self ..)
      have htl : B ≤ minOverHorizons gs hs now tl :=
        ih (fun t ht => hall t (List.mem_cons_of_mem hd ht))
      omega

theorem interiorGrantExpiries_bounds {gs : List TimedGrant} {now hExp t : Nat}
    (hmem : t ∈ interiorGrantExpiries gs now hExp) :
    now < t ∧ t < hExp := by
  induction gs with
  | nil => simp [interiorGrantExpiries] at hmem
  | cons g gs ih =>
      simp only [interiorGrantExpiries] at hmem
      split at hmem
      · rename_i hcond
        rcases List.mem_cons.mp hmem with rfl | htl
        · exact hcond
        · exact ih htl
      · exact ih hmem

/-- Greatest critical timestamp `∈ {now} ∪ {g.expiresAt | g ∈ gs ∧ now < g.expiresAt ≤ E}`. -/
def maxCritBelow : List TimedGrant → Nat → Nat → Nat
  | [], now, _ => now
  | g :: gs, now, E =>
      let rest := maxCritBelow gs now E
      if now < g.expiresAt ∧ g.expiresAt ≤ E then
        max g.expiresAt rest
      else
        rest

theorem maxCritBelow_bounds (gs : List TimedGrant) {now E : Nat} (hE : now ≤ E) :
    now ≤ maxCritBelow gs now E ∧ maxCritBelow gs now E ≤ E := by
  induction gs with
  | nil =>
      simp [maxCritBelow]
      exact hE
  | cons g gs ih =>
      simp only [maxCritBelow]
      split <;> omega

theorem maxCritBelow_ge_of_mem {gs : List TimedGrant} {g : TimedGrant} {now E : Nat}
    (hmem : g ∈ gs) (hgt : now < g.expiresAt) (hle : g.expiresAt ≤ E) :
    g.expiresAt ≤ maxCritBelow gs now E := by
  induction gs with
  | nil => contradiction
  | cons hd tl ih =>
      simp only [maxCritBelow]
      rcases List.mem_cons.mp hmem with rfl | htl
      · simp only [hgt, hle, and_self, ↓reduceIte]
        omega
      · have hsub := ih htl
        split <;> omega

theorem grantsAfter_eq_of_no_expiry_between (gs : List TimedGrant) (c E : Nat)
    (hcE : c ≤ E)
    (hnone : ∀ g ∈ gs, g.expiresAt ≤ E → g.expiresAt ≤ c) :
    grantsAfter gs c = grantsAfter gs E := by
  induction gs with
  | nil => rfl
  | cons g gs ih =>
      have hg : g.expiresAt ≤ E → g.expiresAt ≤ c := hnone g (List.mem_cons_self ..)
      have htail : grantsAfter gs c = grantsAfter gs E :=
        ih (fun g' hg' => hnone g' (List.mem_cons_of_mem g hg'))
      simp only [grantsAfter, htail]
      split <;> split <;> omega

theorem maxCritBelow_mem_or_now (gs : List TimedGrant) {now E hExp : Nat}
    (hElt : E < hExp) :
    maxCritBelow gs now E = now ∨ maxCritBelow gs now E ∈ interiorGrantExpiries gs now hExp := by
  induction gs with
  | nil => exact Or.inl rfl
  | cons g gs ih =>
      simp only [maxCritBelow]
      by_cases hcond : now < g.expiresAt ∧ g.expiresAt ≤ E
      · have hin : now < g.expiresAt ∧ g.expiresAt < hExp := ⟨hcond.1, by omega⟩
        simp only [hcond, interiorGrantExpiries, hin.2, and_self, ↓reduceIte]
        by_cases hmax : max g.expiresAt (maxCritBelow gs now E) = g.expiresAt
        · rw [hmax]
          exact Or.inr (List.mem_cons_self ..)
        · have heq : max g.expiresAt (maxCritBelow gs now E) = maxCritBelow gs now E := by omega
          rw [heq]
          rcases ih with hnow | hmem
          · exact Or.inl hnow
          · exact Or.inr (List.mem_cons_of_mem g.expiresAt hmem)
      · simp only [hcond, ↓reduceIte, interiorGrantExpiries]
        rcases ih with hnow | hmem
        · exact Or.inl hnow
        · split
          · exact Or.inr (List.mem_cons_of_mem g.expiresAt hmem)
          · exact Or.inr hmem

theorem exactHorizonAvail_le_netAvailAt
    (gs : List TimedGrant) (hs : List TimedHold) {now E hExp : Nat}
    (hnow : now ≤ E) (hElt : E < hExp) :
    exactHorizonAvail gs hs now hExp ≤ netAvailAt gs hs E := by
  let c := maxCritBelow gs now E
  have ⟨hnow_c, hc_E⟩ := maxCritBelow_bounds gs hnow
  have hex_le_c : exactHorizonAvail gs hs now hExp ≤ netAvailAt gs hs c := by
    unfold exactHorizonAvail
    rcases maxCritBelow_mem_or_now gs (now := now) hElt with h_eq_now | h_mem
    · change minOverHorizons gs hs now (interiorGrantExpiries gs now hExp) ≤ netAvailAt gs hs (maxCritBelow gs now E)
      rw [h_eq_now]
      exact minOverHorizons_le_now gs hs now _
    · exact minOverHorizons_le_of_mem gs hs now h_mem
  have hgrants_eq : grantsAfter gs c = grantsAfter gs E := by
    apply grantsAfter_eq_of_no_expiry_between gs c E hc_E
    intro g hg hgle
    by_cases hgt : now < g.expiresAt
    · exact maxCritBelow_ge_of_mem hg hgt hgle
    · omega
  have hholds_mono : holdsAfter hs E ≤ holdsAfter hs c := holdsAfter_anti hs hc_E
  unfold netAvailAt at hex_le_c ⊢
  omega

/--
  Theorem 5A-1 (Exact Necessary-and-Sufficient Multi-Hold Reservation Theorem — Soundness & Completeness):
  Under `ValidWallet gs hs now` and `now < hNew.expiresAt`, reserving `hNew` preserves `ValidWallet`
  at EVERY future timestamp `E ≥ now` IF AND ONLY IF `hNew.held ≤ exactHorizonAvail gs hs now hNew.expiresAt`.
  Proves both zero overdraft (Safety) and zero false multi-lot rejections (Completeness).
-/
theorem reserveHold_exact_iff
    (gs : List TimedGrant) (hs : List TimedHold) (hNew : TimedHold) (now : Nat)
    (hvalid : ValidWallet gs hs now)
    (httl : now < hNew.expiresAt) :
    ValidWallet gs (hNew :: hs) now ↔ hNew.held ≤ exactHorizonAvail gs hs now hNew.expiresAt := by
  obtain ⟨hsort, hinv⟩ := hvalid
  constructor
  · intro hvalid'
    unfold exactHorizonAvail
    apply le_minOverHorizons_of_forall
    · have hnow := hvalid'.2 now (Nat.le_refl now)
      simp only [holdsAfter, httl, ↓reduceIte] at hnow
      unfold netAvailAt
      omega
    · intro t ht
      have ⟨hnow_t, ht_exp⟩ := interiorGrantExpiries_bounds ht
      have ht_inv := hvalid'.2 t (by omega)
      simp only [holdsAfter, ht_exp, ↓reduceIte] at ht_inv
      unfold netAvailAt
      omega
  · intro hbacked
    refine ⟨hsort, ?_⟩
    intro E hE
    by_cases hElt : E < hNew.expiresAt
    · simp only [holdsAfter, hElt, ↓reduceIte]
      have hnet : exactHorizonAvail gs hs now hNew.expiresAt ≤ netAvailAt gs hs E :=
        exactHorizonAvail_le_netAvailAt gs hs hE hElt
      have hbase : holdsAfter hs E ≤ grantsAfter gs E := hinv E hE
      unfold netAvailAt at hnet
      omega
    · simp only [holdsAfter, hElt, ↓reduceIte, Nat.zero_add]
      exact hinv E hE

theorem reserveHold_preserves_valid
    (gs : List TimedGrant) (hs : List TimedHold) (hNew : TimedHold) (now : Nat)
    (hvalid : ValidWallet gs hs now)
    (httl : now < hNew.expiresAt)
    (hbacked : hNew.held ≤ exactHorizonAvail gs hs now hNew.expiresAt) :
    ValidWallet gs (hNew :: hs) now ∧
      hNew.held + holdsAfter hs now ≤ grantsAfter gs now ∧
      holdsAfter (hNew :: hs) now ≤ grantsAfter gs now := by
  have hvalid' : ValidWallet gs (hNew :: hs) now :=
    (reserveHold_exact_iff gs hs hNew now hvalid httl).mpr hbacked
  have hle_now : holdsAfter (hNew :: hs) now ≤ grantsAfter gs now :=
    hvalid'.2 now (Nat.le_refl now)
  have hsum_now : holdsAfter (hNew :: hs) now = hNew.held + holdsAfter hs now := by
    simp [holdsAfter, httl]
  exact ⟨hvalid', by omega, hle_now⟩

/--
  Finds the latest grant expiration `e` in `[now + minViableTtl, defaultExp)`
  whose `exactHorizonAvail allGs hs now e` covers `minCost`.
-/
def bestClampedExpiry : List TimedGrant → List TimedGrant → List TimedHold → Nat → Nat → Nat → Nat → Option Nat
  | [], _, _, _, _, _, _ => none
  | g :: rest, allGs, hs, now, minViableTtl, defaultExp, minCost =>
      let tailBest := bestClampedExpiry rest allGs hs now minViableTtl defaultExp minCost
      if now + minViableTtl ≤ g.expiresAt ∧ g.expiresAt < defaultExp ∧
          minCost ≤ exactHorizonAvail allGs hs now g.expiresAt then
        match tailBest with
        | none => some g.expiresAt
        | some prev => some (max g.expiresAt prev)
      else
        tailBest

/--
  Dynamic Short-Expiry Hold Horizon Selector (`selectHoldExpiry`):
  Mirrors `WalletEngine.selectHoldExpiry`: uses `now + defaultTtl` when affordable across the full
  default TTL, or clamps down to the latest viable grant expiry `≥ now + minViableTtl` so credits
  in their final 2 hours can still run async queue jobs without false `402` rejections.
-/
def selectHoldExpiry
    (gs : List TimedGrant) (hs : List TimedHold)
    (now defaultTtl minViableTtl minCost : Nat) : Option Nat :=
  let defaultExp := now + defaultTtl
  if minCost ≤ exactHorizonAvail gs hs now defaultExp then
    some defaultExp
  else
    bestClampedExpiry gs gs hs now minViableTtl defaultExp minCost

theorem bestClampedExpiry_sound
    (scan allGs : List TimedGrant) (hs : List TimedHold)
    {now minViableTtl defaultExp minCost hExp : Nat}
    (hsel : bestClampedExpiry scan allGs hs now minViableTtl defaultExp minCost = some hExp) :
    now + minViableTtl ≤ hExp ∧ hExp < defaultExp ∧ minCost ≤ exactHorizonAvail allGs hs now hExp := by
  induction scan generalizing hExp with
  | nil => simp [bestClampedExpiry] at hsel
  | cons g rest ih =>
      simp only [bestClampedExpiry] at hsel
      split at hsel
      · rename_i hcond
        rcases hcond with ⟨hlo, hhi, hcov⟩
        cases htail : bestClampedExpiry rest allGs hs now minViableTtl defaultExp minCost with
        | none =>
            simp only [htail] at hsel
            injection hsel with heq
            subst heq
            exact ⟨hlo, hhi, hcov⟩
        | some prev =>
            simp only [htail] at hsel
            injection hsel with heq
            have ⟨hlo_p, hhi_p, hcov_p⟩ := ih htail
            by_cases hge : prev ≤ g.expiresAt
            · have hm : max g.expiresAt prev = g.expiresAt := by omega
              rw [hm] at heq
              subst heq
              exact ⟨hlo, hhi, hcov⟩
            · have hm : max g.expiresAt prev = prev := by omega
              rw [hm] at heq
              subst heq
              exact ⟨hlo_p, hhi_p, hcov_p⟩
      · exact ih hsel

theorem bestClampedExpiry_complete_of_mem
    {scan allGs : List TimedGrant} {hs : List TimedHold} {g : TimedGrant}
    {now minViableTtl defaultExp minCost : Nat}
    (hmem : g ∈ scan)
    (hlo : now + minViableTtl ≤ g.expiresAt)
    (hhi : g.expiresAt < defaultExp)
    (hcov : minCost ≤ exactHorizonAvail allGs hs now g.expiresAt) :
    (bestClampedExpiry scan allGs hs now minViableTtl defaultExp minCost).isSome = true := by
  induction scan with
  | nil => contradiction
  | cons hd tl ih =>
      simp only [bestClampedExpiry]
      rcases List.mem_cons.mp hmem with rfl | htl
      · simp only [hlo, hhi, hcov, and_self, ↓reduceIte]
        cases bestClampedExpiry tl allGs hs now minViableTtl defaultExp minCost <;> rfl
      · have ih_some := ih htl
        split
        · cases bestClampedExpiry tl allGs hs now minViableTtl defaultExp minCost <;> rfl
        · exact ih_some

/--
  Theorem 5A-2 (Dynamic Short-Expiry Hold TTL Clamping Soundness & Liveness):
  1. Every selected hold expiry `hExp` satisfies `now < hExp ≤ now + defaultTtl` and guarantees
     `minCost ≤ exactHorizonAvail gs hs now hExp`.
  2. Any grant lot `g ∈ gs` with `now + minViableTtl ≤ g.expiresAt` whose clamped horizon
     `min (now + defaultTtl) g.expiresAt` covers `minCost` is guaranteed to succeed (`isSome = true`).
-/
theorem selectHoldExpiry_sound
    (gs : List TimedGrant) (hs : List TimedHold)
    {now defaultTtl minViableTtl minCost hExp : Nat}
    (hminTtl : 0 < minViableTtl)
    (hleTtl : minViableTtl ≤ defaultTtl)
    (hsel : selectHoldExpiry gs hs now defaultTtl minViableTtl minCost = some hExp) :
    now < hExp ∧
      now + minViableTtl ≤ hExp ∧
      hExp ≤ now + defaultTtl ∧
      minCost ≤ exactHorizonAvail gs hs now hExp := by
  unfold selectHoldExpiry at hsel
  simp only at hsel
  split at hsel
  · rename_i hcov
    injection hsel with heq
    subst heq
    exact ⟨by omega, by omega, Nat.le_refl _, hcov⟩
  · have ⟨hlo, hhi, hcov⟩ := bestClampedExpiry_sound gs gs hs hsel
    exact ⟨by omega, hlo, by omega, hcov⟩

theorem selectHoldExpiry_liveness_of_grant
    (gs : List TimedGrant) (hs : List TimedHold) (g : TimedGrant)
    (now defaultTtl minViableTtl minCost : Nat)
    (hmem : g ∈ gs)
    (hviable : now + minViableTtl ≤ g.expiresAt)
    (hcov : minCost ≤ exactHorizonAvail gs hs now (min (now + defaultTtl) g.expiresAt)) :
    (selectHoldExpiry gs hs now defaultTtl minViableTtl minCost).isSome = true := by
  unfold selectHoldExpiry
  simp only
  by_cases hdef : minCost ≤ exactHorizonAvail gs hs now (now + defaultTtl)
  · simp [hdef]
  · simp only [hdef, ↓reduceIte]
    have hlt : g.expiresAt < now + defaultTtl := by
      by_cases hge : now + defaultTtl ≤ g.expiresAt
      · have hm : min (now + defaultTtl) g.expiresAt = now + defaultTtl := by omega
        rw [hm] at hcov
        exact absurd hcov hdef
      · omega
    have hm : min (now + defaultTtl) g.expiresAt = g.expiresAt := by omega
    rw [hm] at hcov
    exact bestClampedExpiry_complete_of_mem hmem hviable hlt hcov

/--
  Theorem 5B (Clock Advancement Across Grant Expiration Boundaries):
  Advancing `now` to `now' ≥ now` (even when short-lived grants expire while an async job runs)
  preserves `ValidWallet` for all surviving holds.
-/
theorem advanceClock_preserves_valid
    (gs : List TimedGrant) (hs : List TimedHold) {now now' : Nat}
    (hvalid : ValidWallet gs hs now)
    (hadv : now ≤ now') :
    ValidWallet gs hs now' := by
  obtain ⟨hsort, hinv⟩ := hvalid
  exact ⟨hsort, fun E hE => hinv E (Nat.le_trans hadv hE)⟩

/--
  Theorem 5C (Expiry-Crossing Settlement Exactness & Zero Free-Ride Theorem):
  When an active hold `h` (`now < h.expiresAt`) settles for any `charge ≤ h.held`
  (even after time advanced past the expiration of earlier unreserved grants!):
    1. Still-unexpired grants strictly cover `charge` plus all other active holds.
    2. `timedFifoDeduct` collects `charged = charge` (exact payment; $0 expiry free-ride is impossible).
    3. `ValidWallet` is preserved for all remaining concurrent in-flight holds.
-/
theorem settleHold_no_expiry_freeride_and_preserves_valid
    (gs : List TimedGrant) (hsLeft hsRight : List TimedHold) (h : TimedHold) (now charge : Nat)
    (hvalid : ValidWallet gs (hsLeft ++ h :: hsRight) now)
    (hactive : now < h.expiresAt)
    (hcharge : charge ≤ h.held) :
    charge + holdsAfter (hsLeft ++ hsRight) now ≤ grantsAfter gs now ∧
      (timedFifoDeduct gs now charge).2 = charge ∧
      ValidWallet (timedFifoDeduct gs now charge).1 (hsLeft ++ hsRight) now := by
  obtain ⟨hsort, hinv⟩ := hvalid
  have hnow := hinv now (Nat.le_refl now)
  rw [holdsAfter_append, holdsAfter] at hnow
  simp only [hactive, ↓reduceIte] at hnow
  have hrest_eq : holdsAfter (hsLeft ++ hsRight) now = holdsAfter hsLeft now + holdsAfter hsRight now :=
    holdsAfter_append hsLeft hsRight now
  have hcov_all : charge + holdsAfter (hsLeft ++ hsRight) now ≤ grantsAfter gs now := by omega
  have hexact : (timedFifoDeduct gs now charge).2 = charge :=
    timedFifo_exact_charge gs now charge (by omega)
  refine ⟨hcov_all, hexact, ⟨timedFifo_preserves_sorted gs 0 now charge hsort, ?_⟩⟩
  intro E hE
  rw [timedFifo_grantsAfter_horizon gs 0 now E charge hsort hE]
  have hE_bound := hinv E hE
  rw [holdsAfter_append, holdsAfter] at hE_bound
  have hrem_E : holdsAfter (hsLeft ++ hsRight) E ≤ grantsAfter gs E := by
    rw [holdsAfter_append]
    split at hE_bound <;> omega
  have hrem_mono : holdsAfter (hsLeft ++ hsRight) E ≤ holdsAfter (hsLeft ++ hsRight) now :=
    holdsAfter_anti (hsLeft ++ hsRight) hE
  omega

/--
  Theorem 5D (15-Second Economic-DoS Inspection Fee Release Safety):
  Matches `WalletEngine.release` on `402`/`422` media decode faults: deducting
  `fee = min minFee (grantsAfter gs now - holdsAfter otherHolds now)` never overdrafts,
  collects exact `fee ≤ minFee`, and preserves `ValidWallet` for all concurrent holds.
-/
theorem releaseWithInspectionFee_preserves_valid
    (gs : List TimedGrant) (hsLeft hsRight : List TimedHold) (h : TimedHold) (now minFee : Nat)
    (hvalid : ValidWallet gs (hsLeft ++ h :: hsRight) now) :
    let otherHolds := hsLeft ++ hsRight
    let fee := min minFee (grantsAfter gs now - holdsAfter otherHolds now)
    (timedFifoDeduct gs now fee).2 = fee ∧
      fee ≤ minFee ∧
      ValidWallet (timedFifoDeduct gs now fee).1 otherHolds now := by
  intro otherHolds fee
  obtain ⟨hsort, hinv⟩ := hvalid
  have hnow := hinv now (Nat.le_refl now)
  rw [holdsAfter_append, holdsAfter] at hnow
  have hother_le : holdsAfter otherHolds now ≤ grantsAfter gs now := by
    have heq : holdsAfter otherHolds now = holdsAfter hsLeft now + holdsAfter hsRight now :=
      holdsAfter_append hsLeft hsRight now
    split at hnow <;> omega
  have hfee_le : fee ≤ grantsAfter gs now := by omega
  have hexact : (timedFifoDeduct gs now fee).2 = fee :=
    timedFifo_exact_charge gs now fee hfee_le
  refine ⟨hexact, Nat.min_le_left _ _, ⟨timedFifo_preserves_sorted gs 0 now fee hsort, ?_⟩⟩
  intro E hE
  rw [timedFifo_grantsAfter_horizon gs 0 now E fee hsort hE]
  have hE_bound := hinv E hE
  rw [holdsAfter_append, holdsAfter] at hE_bound
  have hrem_E : holdsAfter otherHolds E ≤ grantsAfter gs E := by
    have heq : holdsAfter otherHolds E = holdsAfter hsLeft E + holdsAfter hsRight E :=
      holdsAfter_append hsLeft hsRight E
    split at hE_bound <;> omega
  have hrem_mono : holdsAfter otherHolds E ≤ holdsAfter otherHolds now :=
    holdsAfter_anti otherHolds hE
  omega

/-!
  ## 6. Mid-Flight Refund Deficit Hold Eviction (`WalletEngine.revokeByExternalEvent`)
  Proves that scanning critical horizons `now :: futureGrantExpiries gs now` and evicting
  newest in-flight holds whose expiry exceeds the deficit horizon terminates in at most
  `hs.length` steps and restores `ValidWallet` across all future timestamps `E ≥ now`.
-/

def futureGrantExpiries : List TimedGrant → Nat → List Nat
  | [], _ => []
  | g :: gs, now =>
      if now < g.expiresAt then
        g.expiresAt :: futureGrantExpiries gs now
      else
        futureGrantExpiries gs now

theorem maxCritBelow_mem_future (gs : List TimedGrant) (now E : Nat) :
    maxCritBelow gs now E = now ∨ maxCritBelow gs now E ∈ futureGrantExpiries gs now := by
  induction gs with
  | nil => exact Or.inl rfl
  | cons g gs ih =>
      simp only [maxCritBelow, futureGrantExpiries]
      by_cases hcond : now < g.expiresAt ∧ g.expiresAt ≤ E
      · simp only [hcond, and_self, ↓reduceIte]
        by_cases hmax : max g.expiresAt (maxCritBelow gs now E) = g.expiresAt
        · rw [hmax]
          exact Or.inr (List.mem_cons_self ..)
        · have heq : max g.expiresAt (maxCritBelow gs now E) = maxCritBelow gs now E := by omega
          rw [heq]
          rcases ih with hnow | hmem
          · exact Or.inl hnow
          · exact Or.inr (List.mem_cons_of_mem g.expiresAt hmem)
      · simp only [hcond, ↓reduceIte]
        rcases ih with hnow | hmem
        · exact Or.inl hnow
        · split
          · exact Or.inr (List.mem_cons_of_mem g.expiresAt hmem)
          · exact Or.inr hmem

def findFirstDeficit (gs : List TimedGrant) (hs : List TimedHold) : List Nat → Option Nat
  | [] => none
  | t :: ts =>
      if grantsAfter gs t < holdsAfter hs t then
        some t
      else
        findFirstDeficit gs hs ts

def findDeficitHorizon (gs : List TimedGrant) (hs : List TimedHold) (now : Nat) : Option Nat :=
  findFirstDeficit gs hs (now :: futureGrantExpiries gs now)

theorem findFirstDeficit_none_le (gs : List TimedGrant) (hs : List TimedHold) (ts : List Nat)
    (hnone : findFirstDeficit gs hs ts = none) :
    ∀ t ∈ ts, holdsAfter hs t ≤ grantsAfter gs t := by
  induction ts with
  | nil =>
      intro t ht
      simp at ht
  | cons hd tl ih =>
      simp only [findFirstDeficit] at hnone
      split at hnone
      · contradiction
      · rename_i hle
        intro t ht
        rcases List.mem_cons.mp ht with rfl | htl
        · omega
        · exact ih hnone t htl

theorem findFirstDeficit_some_gt (gs : List TimedGrant) (hs : List TimedHold) (ts : List Nat) {t : Nat}
    (hsome : findFirstDeficit gs hs ts = some t) :
    grantsAfter gs t < holdsAfter hs t := by
  induction ts with
  | nil => simp [findFirstDeficit] at hsome
  | cons hd tl ih =>
      simp only [findFirstDeficit] at hsome
      split at hsome
      · rename_i hgt
        injection hsome with heq
        subst heq
        exact hgt
      · exact ih hsome

theorem findDeficitHorizon_none_implies_all_horizons
    (gs : List TimedGrant) (hs : List TimedHold) (now : Nat)
    (hnone : findDeficitHorizon gs hs now = none) :
    ∀ E, now ≤ E → holdsAfter hs E ≤ grantsAfter gs E := by
  have hall := findFirstDeficit_none_le gs hs (now :: futureGrantExpiries gs now) hnone
  intro E hE
  let c := maxCritBelow gs now E
  have ⟨hnow_c, hc_E⟩ := maxCritBelow_bounds gs hE
  have hc_ok : holdsAfter hs c ≤ grantsAfter gs c := by
    rcases maxCritBelow_mem_future gs now E with h_eq | h_mem
    · change holdsAfter hs (maxCritBelow gs now E) ≤ grantsAfter gs (maxCritBelow gs now E)
      rw [h_eq]
      exact hall now (List.mem_cons_self ..)
    · exact hall c (List.mem_cons_of_mem now h_mem)
  have hgrants_eq : grantsAfter gs c = grantsAfter gs E := by
    apply grantsAfter_eq_of_no_expiry_between gs c E hc_E
    intro g hg hgle
    by_cases hgt : now < g.expiresAt
    · exact maxCritBelow_ge_of_mem hg hgt hgle
    · omega
  have hholds_mono : holdsAfter hs E ≤ holdsAfter hs c := holdsAfter_anti hs hc_E
  omega

def evictFirstHoldAfter : List TimedHold → Nat → Option (List TimedHold)
  | [], _ => none
  | h :: hs, deficitTs =>
      if deficitTs < h.expiresAt then
        some hs
      else
        match evictFirstHoldAfter hs deficitTs with
        | none => none
        | some hs' => some (h :: hs')

theorem evictFirstHoldAfter_of_holdsAfter_pos (hs : List TimedHold) (t : Nat)
    (hpos : 0 < holdsAfter hs t) :
    ∃ hs', evictFirstHoldAfter hs t = some hs' ∧ hs'.length + 1 = hs.length := by
  induction hs with
  | nil => simp [holdsAfter] at hpos
  | cons h tl ih =>
      simp only [evictFirstHoldAfter]
      by_cases hlt : t < h.expiresAt
      · simp only [hlt, ↓reduceIte]
        exact ⟨tl, rfl, rfl⟩
      · simp only [hlt, ↓reduceIte]
        simp only [holdsAfter, hlt, ↓reduceIte, Nat.zero_add] at hpos
        obtain ⟨tl', hsome, hlen⟩ := ih hpos
        simp only [hsome]
        exact ⟨h :: tl', rfl, by simp [hlen]⟩

theorem evictFirstHoldAfter_holdsAfter_le (hs : List TimedHold) (t : Nat) {hs' : List TimedHold}
    (hev : evictFirstHoldAfter hs t = some hs') (E : Nat) :
    holdsAfter hs' E ≤ holdsAfter hs E := by
  induction hs generalizing hs' with
  | nil => simp [evictFirstHoldAfter] at hev
  | cons h tl ih =>
      simp only [evictFirstHoldAfter] at hev
      by_cases hlt : t < h.expiresAt
      · simp only [hlt, ↓reduceIte] at hev
        injection hev with heq
        subst heq
        simp only [holdsAfter]
        split <;> omega
      · simp only [hlt, ↓reduceIte] at hev
        cases hsub : evictFirstHoldAfter tl t with
        | none => simp [hsub] at hev
        | some tl' =>
            simp only [hsub] at hev
            injection hev with heq
            subst heq
            have hle := ih hsub
            simp only [holdsAfter]
            split <;> omega

def evictDeficitLoop (gs : List TimedGrant) (now : Nat) : Nat → List TimedHold → List TimedHold
  | 0, hs => hs
  | fuel + 1, hs =>
      match findDeficitHorizon gs hs now with
      | none => hs
      | some deficitTs =>
          match evictFirstHoldAfter hs deficitTs with
          | none => hs
          | some hs' => evictDeficitLoop gs now fuel hs'

def evictDeficitHolds (gs : List TimedGrant) (hs : List TimedHold) (now : Nat) : List TimedHold :=
  evictDeficitLoop gs now hs.length hs

theorem evictDeficitLoop_restores_valid
    (gs : List TimedGrant) (now : Nat) (fuel : Nat) (hs : List TimedHold)
    (hsort : SortedFrom 0 gs)
    (hfuel : hs.length ≤ fuel) :
    ValidWallet gs (evictDeficitLoop gs now fuel hs) now ∧
      (∀ E, holdsAfter (evictDeficitLoop gs now fuel hs) E ≤ holdsAfter hs E) := by
  induction fuel generalizing hs with
  | zero =>
      cases hs with
      | nil =>
          simp only [evictDeficitLoop]
          refine ⟨⟨hsort, ?_⟩, fun _ => Nat.le_refl _⟩
          intro E _
          simp [holdsAfter]
      | cons h tl =>
          simp at hfuel
  | succ fuel ih =>
      simp only [evictDeficitLoop]
      cases hdef : findDeficitHorizon gs hs now with
      | none =>
          refine ⟨⟨hsort, findDeficitHorizon_none_implies_all_horizons gs hs now hdef⟩, fun _ => Nat.le_refl _⟩
      | some deficitTs =>
          have hgt : grantsAfter gs deficitTs < holdsAfter hs deficitTs :=
            findFirstDeficit_some_gt gs hs (now :: futureGrantExpiries gs now) hdef
          have hpos : 0 < holdsAfter hs deficitTs := by omega
          obtain ⟨hs', hev, hlen⟩ := evictFirstHoldAfter_of_holdsAfter_pos hs deficitTs hpos
          simp only [hev]
          have hfuel' : hs'.length ≤ fuel := by omega
          obtain ⟨hvalid', hle'⟩ := ih hs' hfuel'
          refine ⟨hvalid', fun E => ?_⟩
          have hstep := evictFirstHoldAfter_holdsAfter_le hs deficitTs hev E
          exact Nat.le_trans (hle' E) hstep

/--
  Theorem 5E (Mid-Flight Refund Deficit Hold Eviction Restores `ValidWallet`):
  Matches `WalletEngine.revokeByExternalEvent` when an unspent credit lot is refunded while
  concurrent holds are active: `evictDeficitHolds` terminates in `≤ hs.length` steps, never
  increases held obligations at any timestamp, and restores `ValidWallet` across all `E ≥ now`.
-/
theorem evictDeficitHolds_restores_valid
    (gs : List TimedGrant) (hs : List TimedHold) (now : Nat)
    (hsort : SortedFrom 0 gs) :
    ValidWallet gs (evictDeficitHolds gs hs now) now ∧
      (∀ E, holdsAfter (evictDeficitHolds gs hs now) E ≤ holdsAfter hs E) :=
  evictDeficitLoop_restores_valid gs now hs.length hs hsort (Nat.le_refl hs.length)

/-!
  ## 7. 6-Level Usage Tier Monotonicity (`free`..`tier_5`)
  Matches `shared/spec.json` (`limits.tiers`) and `resolveOrgTierForCumulativePaid` in `shared/brand.ts`.
-/

def resolveTierRank (cumulativePaidMicroUsd : Nat) : Nat :=
  if 1000000000 ≤ cumulativePaidMicroUsd then 5
  else if 250000000 ≤ cumulativePaidMicroUsd then 4
  else if 100000000 ≤ cumulativePaidMicroUsd then 3
  else if 50000000 ≤ cumulativePaidMicroUsd then 2
  else if 5000000 ≤ cumulativePaidMicroUsd then 1
  else 0

theorem resolveTierRank_le_five (paid : Nat) :
    resolveTierRank paid ≤ 5 := by
  unfold resolveTierRank
  repeat (first | split | omega)

theorem resolveTierRank_monotone {paid1 paid2 : Nat} (hle : paid1 ≤ paid2) :
    resolveTierRank paid1 ≤ resolveTierRank paid2 := by
  unfold resolveTierRank
  repeat (first | split | omega)

/--
  Theorem 6 (`WalletEngine.grant` Monotonic Usage Tier Promotion):
  Adding a paid grant `delta` and taking `max currentRank (resolveTierRank (cumulative + delta))`
  never downgrades an organization's tier and reaches at least `resolveTierRank (cumulative + delta)`.
-/
theorem grantTier_monotonic_floor (currentRank cumulative delta : Nat) :
    currentRank ≤ max currentRank (resolveTierRank (cumulative + delta)) ∧
      resolveTierRank cumulative ≤ max currentRank (resolveTierRank (cumulative + delta)) ∧
      resolveTierRank (cumulative + delta) ≤ max currentRank (resolveTierRank (cumulative + delta)) := by
  have hmono : resolveTierRank cumulative ≤ resolveTierRank (cumulative + delta) :=
    resolveTierRank_monotone (Nat.le_add_right cumulative delta)
  omega

end MachSTTBilling
