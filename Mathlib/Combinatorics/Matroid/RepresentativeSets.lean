/-
Copyright (c) 2026 The Mathlib Authors. All rights reserved.
Released under Apache 2.0 license as described in the file LICENSE.
Authors: The Mathlib Authors
-/
module

public import Mathlib.Combinatorics.Matroid.IndepAxioms
public import Mathlib.Data.Nat.Choose.Basic
public import Mathlib.LinearAlgebra.Dimension.Constructions
public import Mathlib.LinearAlgebra.Dimension.Finite
public import Mathlib.LinearAlgebra.ExteriorPower.Basis
public import Mathlib.LinearAlgebra.LinearIndependent.Lemmas

/-!
# Representative sets

This file formalizes the definition of an `r`-representative family of subsets of a matroid
and the representative sets lemma of Lovász and Marx for linear matroids.

## Main definitions

* `Matroid.IsRepresentative r S S'`: `S'` is an `r`-representative subcollection of `S`.
* `Matroid.linearMatroid v`: the linear matroid represented by a family of vectors `v`.

## Main results

* `Matroid.exists_representative_erase_of_linear`: if a family `S` of independent `s`-sets in a
  linear matroid of rank at most `r + s` has more than `Nat.choose (r + s) s` members, then some
  member can be deleted while preserving `r`-representativeness.
* `Matroid.exists_representative_subfamily_of_linear`: every such family contains an
  `r`-representative subfamily of size at most `Nat.choose (r + s) s`.

## References

* Stefan Kratsch and Magnus Wahlström, *Representative Sets and Irrelevant Vertices: New Tools
  for Kernelization*, FOCS 2012, pp. 450–459. Also available as arXiv:1111.2195.
-/

@[expose] public section

open Module Set

namespace Matroid

section IsRepresentative

variable {α : Type*} [DecidableEq α]

/-- A subcollection `S'` of `S` is `r`-representative for `S` if every independent extension of
a member of `S` by a set of at most `r` elements is also witnessed by a member of `S'`. This is
Definition 1 of Kratsch and Wahlström, *Representative Sets and Irrelevant Vertices*. -/
def IsRepresentative (M : Matroid α) (r : ℕ) (S S' : Finset (Finset α)) : Prop :=
  S' ⊆ S ∧
    ∀ Y : Finset α, Y.card ≤ r →
      (∃ X ∈ S, Disjoint (X : Set α) (Y : Set α) ∧
        M.Indep ((X ∪ Y : Finset α) : Set α)) →
      ∃ X' ∈ S', Disjoint (X' : Set α) (Y : Set α) ∧
        M.Indep ((X' ∪ Y : Finset α) : Set α)

theorem IsRepresentative.refl (M : Matroid α) (r : ℕ) (S : Finset (Finset α)) :
    M.IsRepresentative r S S :=
  ⟨subset_rfl, fun _ _ h => h⟩

theorem IsRepresentative.trans {M : Matroid α} {r : ℕ} {S₀ S₁ S₂ : Finset (Finset α)}
    (h₁ : M.IsRepresentative r S₀ S₁) (h₂ : M.IsRepresentative r S₁ S₂) :
    M.IsRepresentative r S₀ S₂ := by
  refine ⟨h₂.1.trans h₁.1, ?_⟩
  intro Y hY h
  obtain ⟨X, hX, hdisj, hind⟩ := h₁.2 Y hY h
  exact h₂.2 Y hY ⟨X, hX, hdisj, hind⟩

end IsRepresentative

/-- The linear matroid represented by a family of vectors `v : α → V`. -/
noncomputable def linearMatroid {α K V : Type*} [Field K] [AddCommGroup V] [Module K V]
    [FiniteDimensional K V] (v : α → V) : Matroid α :=
  (IndepMatroid.ofBddAugment (E := Set.univ)
    (Indep := fun I : Set α => LinearIndependent K (fun x : I => v x))
    (indep_empty := by exact linearIndependent_empty_type)
    (indep_subset := by
      intro I J hJ hIJ
      let f : I → J := fun x => ⟨x, hIJ x.property⟩
      have hf : Function.Injective f := fun x y h =>
        Subtype.ext (congrArg (fun z : J => (z : α)) h)
      simpa [Function.comp_def] using hJ.comp f hf)
    (indep_aug := by
      intro I J hI hJ hIJ
      have hIfin : I.Finite := hI.finite
      have hJfin : J.Finite := hJ.finite
      have hcard : I.ncard < J.ncard := by
        rw [← Nat.cast_lt (α := ℕ∞), hIfin.cast_ncard_eq, hJfin.cast_ncard_eq]
        exact hIJ
      by_contra h
      have hno : ∀ e ∈ J, e ∉ I →
          ¬LinearIndependent K (fun x : (insert e I : Set α) => v x) := by
        intro e heJ heI hli
        exact h ⟨e, heJ, heI, hli⟩
      have hmem : ∀ e ∈ J, v e ∈ Submodule.span K (v '' (I : Set α)) := by
        intro e heJ
        by_cases heI : e ∈ I
        · exact Submodule.subset_span ⟨e, heI, rfl⟩
        · by_contra hnot
          have hli : LinearIndependent K (fun x : (insert e I : Set α) => v x) :=
            (linearIndepOn_insert (f := v) heI).mpr ⟨hI, hnot⟩
          exact hno e heJ heI hli
      have hspan : Submodule.span K (v '' (J : Set α)) ≤
          Submodule.span K (v '' (I : Set α)) := by
        rw [Submodule.span_le]
        rintro _ ⟨e, heJ, rfl⟩
        exact hmem e heJ
      have hle := Submodule.finrank_mono hspan
      have hJ' : LinearIndepOn K v (J : Set α) := linearIndependent_set_coe_iff.mp hJ
      have hI' : LinearIndepOn K v (I : Set α) := linearIndependent_set_coe_iff.mp hI
      have hJspan : finrank K (Submodule.span K (v '' (J : Set α))) = J.ncard := by
        rw [finrank_span_set_eq_ncard hJ'.id_image, hJ'.injOn.ncard_image]
      have hIspan : finrank K (Submodule.span K (v '' (I : Set α))) = I.ncard := by
        rw [finrank_span_set_eq_ncard hI'.id_image, hI'.injOn.ncard_image]
      have hle' : J.ncard ≤ I.ncard := by
        simpa [hJspan, hIspan] using hle
      omega)
    (indep_bdd := by
      refine ⟨finrank K V, fun I hI => ?_⟩
      let : Fintype I := Set.Finite.fintype hI.finite
      have hcard : Nat.card I ≤ finrank K V := by
        simpa [Nat.card_eq_fintype_card] using hI.fintype_card_le_finrank
      change ENat.card I ≤ (finrank K V : ℕ∞)
      rw [ENat.card_eq_coe_natCard]
      exact_mod_cast hcard)
    (subset_ground := by intro I _; exact Set.subset_univ I)).matroid

@[simp]
theorem linearMatroid_indep_iff {α K V : Type*} [Field K] [AddCommGroup V] [Module K V]
    [FiniteDimensional K V] (v : α → V) (I : Set α) :
    (linearMatroid (K := K) v).Indep I ↔ LinearIndependent K (fun x : I => v x) := by
  simp [linearMatroid]

section ExteriorPower

variable {K V α : Type*} [Field K] [AddCommGroup V] [Module K V] [DecidableEq α] [LinearOrder α]

lemma exteriorPower_ιMulti_eq_zero_of_not_linearIndependent {n : ℕ} {f : Fin n → V}
    (hf : ¬LinearIndependent K f) :
    exteriorPower.ιMulti K n f = 0 :=
  (exteriorPower.ιMulti K n).map_linearDependent f hf

lemma exteriorPower_ιMulti_ne_zero_of_linearIndependent {n : ℕ} {f : Fin n → V}
    (hf : LinearIndependent K f) :
    exteriorPower.ιMulti K n f ≠ 0 := by
  classical
  let s : Set.powersetCard (Fin n) n := ⟨Finset.univ, by simp⟩
  have h := exteriorPower.ιMulti_family_linearIndependent_field (K := K) (n := n) hf
  have hne : exteriorPower.ιMulti_family K n f s ≠ 0 := h.ne_zero s
  have hord : Set.powersetCard.ofFinEmbEquiv.symm s = RelEmbedding.refl (· ≤ ·) := by
    rw [Set.powersetCard.ofFinEmbEquiv_symm_apply]
    exact (Finset.orderEmbOfFin_unique' (s := Finset.univ) (h := by simp)
      (f := RelEmbedding.refl (· ≤ ·)) (fun x => by simp)).symm
  have heq : exteriorPower.ιMulti_family K n f s = exteriorPower.ιMulti K n f := by
    simp [exteriorPower.ιMulti_family, hord]
  rwa [heq] at hne

lemma exteriorPower_ιMulti_ne_zero_iff {n : ℕ} (f : Fin n → V) :
    exteriorPower.ιMulti K n f ≠ 0 ↔ LinearIndependent K f := by
  refine ⟨?_, ?_⟩
  · intro hne
    by_contra hdep
    exact hne (exteriorPower_ιMulti_eq_zero_of_not_linearIndependent hdep)
  · exact exteriorPower_ιMulti_ne_zero_of_linearIndependent

lemma ExteriorAlgebra_ιMulti_ne_zero_iff {n : ℕ} (f : Fin n → V) :
    ExteriorAlgebra.ιMulti K n f ≠ 0 ↔ LinearIndependent K f := by
  constructor
  · intro h
    by_contra hdep
    apply h
    have hz : exteriorPower.ιMulti K n f = 0 := by
      by_contra hne
      exact hdep ((exteriorPower_ιMulti_ne_zero_iff (K := K) (V := V) f).mp hne)
    rw [← exteriorPower.ιMulti_apply_coe (R := K) (n := n) (M := V) (a := f)]
    rw [hz]
    rfl
  · intro h h0
    have hcoe : ((exteriorPower.ιMulti K n f : ⋀[K]^n V) : ExteriorAlgebra K V) = 0 := by
      rw [exteriorPower.ιMulti_apply_coe]
      exact h0
    have hz : exteriorPower.ιMulti K n f = 0 := Submodule.coe_eq_zero.mp hcoe
    exact (exteriorPower_ιMulti_ne_zero_iff (K := K) (V := V) f).mpr h hz

omit [DecidableEq α] in
lemma ExteriorAlgebra_ιMulti_family_ne_zero_iff {n : ℕ} (v : α → V)
    (s : Set.powersetCard α n) :
    ExteriorAlgebra.ιMulti_family K n v s ≠ 0 ↔
      LinearIndependent K (fun x : (s.val : Set α) => v x) := by
  let e : Fin n ≃ (s.val : Set α) := (Set.powersetCard.orderIsoOfFin s).toEquiv
  have hcomp : (v ∘ Set.powersetCard.ofFinEmbEquiv.symm s) =
      (fun x : (s.val : Set α) => v x) ∘ e := by
    ext i
    rfl
  change ExteriorAlgebra.ιMulti K n (v ∘ Set.powersetCard.ofFinEmbEquiv.symm s) ≠ 0 ↔
    LinearIndependent K (fun x : (s.val : Set α) => v x)
  rw [ExteriorAlgebra_ιMulti_ne_zero_iff (K := K) (V := V), hcomp]
  exact linearIndependent_equiv e

/-- The exterior product of the vectors indexed by `X`, as an element of `⋀[K]^s V`. -/
noncomputable def wedgeSet (v : α → V) {s : ℕ} (X : Finset α) (hX : X.card = s) :
    ⋀[K]^s V :=
  exteriorPower.ιMulti_family K s v ⟨X, hX⟩

/-- The exterior product of the vectors indexed by a finite set `Y`, in the exterior algebra. -/
noncomputable def wedgeFinset (v : α → V) (Y : Finset α) : ExteriorAlgebra K V :=
  ExteriorAlgebra.ιMulti_family K Y.card v ⟨Y, rfl⟩

omit [DecidableEq α] in
lemma wedgeSet_coe (v : α → V) {s : ℕ} (X : Finset α) (hX : X.card = s) :
    ((wedgeSet (K := K) v X hX : ⋀[K]^s V) : ExteriorAlgebra K V) =
      ExteriorAlgebra.ιMulti_family K s v ⟨X, hX⟩ :=
  exteriorPower.ιMulti_family_apply_coe K s v ⟨X, hX⟩

lemma wedge_mul_wedge_ne_zero_iff (v : α → V) {s : ℕ} (X : Finset α) (hX : X.card = s)
    (Y : Finset α) :
    ((wedgeSet (K := K) v X hX : ⋀[K]^s V) : ExteriorAlgebra K V) *
        wedgeFinset (K := K) v Y ≠ 0 ↔
      Disjoint (X : Set α) (Y : Set α) ∧
        LinearIndependent K (fun x : ((X ∪ Y : Finset α) : Set α) => v x) := by
  let sX : Set.powersetCard α s := ⟨X, hX⟩
  let sY : Set.powersetCard α Y.card := ⟨Y, rfl⟩
  rw [wedgeSet_coe, wedgeFinset]
  by_cases hdisj : Disjoint sX.val sY.val
  · have hdisj' : Disjoint (X : Set α) (Y : Set α) := by
      simpa [sX, sY] using Finset.disjoint_coe.mpr hdisj
    rw [ExteriorAlgebra.ιMulti_family_mul_of_disjoint (R := K) v sX sY hdisj]
    rw [smul_ne_zero_iff_ne, ExteriorAlgebra_ιMulti_family_ne_zero_iff]
    have hunion : (Set.powersetCard.disjUnion hdisj).val = X ∪ Y := by
      rw [Set.powersetCard.coe_disjUnion, Finset.disjUnion_eq_union]
    rw [hunion]
    simp [hdisj']
  · have hdisj' : ¬Disjoint (X : Set α) (Y : Set α) := by
      simpa [sX, sY, Finset.disjoint_coe] using hdisj
    rw [ExteriorAlgebra.ιMulti_family_mul_of_not_disjoint (R := K) v sX sY hdisj]
    simp [hdisj']

end ExteriorPower

section RepresentativeSets

variable {K V α : Type*} [Field K] [AddCommGroup V] [Module K V] [FiniteDimensional K V]
  [DecidableEq α] [LinearOrder α]

omit [FiniteDimensional K V] in
private lemma exists_nonzero_other_of_sum_eq_zero {ι : Type*} [Fintype ι]
    {z : ι → ExteriorAlgebra K V} {g : ι → K} {i₀ : ι}
    (hsum : ∑ i, g i • z i = 0) (hg₀ : g i₀ ≠ 0) (hz₀ : z i₀ ≠ 0) :
    ∃ i ≠ i₀, z i ≠ 0 := by
  classical
  by_contra h
  have hzero : ∀ i, i ≠ i₀ → z i = 0 := by
    intro i hi
    by_contra hzi
    exact h ⟨i, hi, hzi⟩
  have hsingle : ∑ i, g i • z i = g i₀ • z i₀ := by
    refine Finset.sum_eq_single i₀ ?_ ?_
    · intro i _ hi
      simp [hzero i hi]
    · intro hi
      exact (hi (Finset.mem_univ i₀)).elim
  rw [hsingle] at hsum
  exact (smul_ne_zero_iff.mpr ⟨hg₀, hz₀⟩) hsum

/-- **Representative sets lemma (deletion form), after Lovász and Marx.** This is Lemma 1 of
Kratsch and Wahlström, *Representative Sets and Irrelevant Vertices*. If `S` is a family of
independent `s`-element sets in a linear matroid of rank at most `r + s` and `S` has more than
`Nat.choose (r + s) s` members, then some member `X₀ ∈ S` can be deleted while keeping `S.erase X₀`
`r`-representative for `S`. -/
theorem exists_representative_erase_of_linear (v : α → V) (r s : ℕ)
    (hV : finrank K V ≤ r + s) (S : Finset (Finset α))
    (hS_card : ∀ X ∈ S, X.card = s)
    (_hS_ind : ∀ X ∈ S, LinearIndependent K (fun x : (X : Set α) => v x))
    (hS_big : Nat.choose (r + s) s < S.card) :
    ∃ X₀ ∈ S, (linearMatroid (K := K) v).IsRepresentative r S (S.erase X₀) := by
  let w : {X // X ∈ S} → ⋀[K]^s V :=
    fun X => wedgeSet (K := K) v X.val (hS_card X.val X.property)
  have hfinrank_le : finrank K (⋀[K]^s V) ≤ Nat.choose (r + s) s := by
    rw [exteriorPower.finrank_eq]
    exact Nat.choose_le_choose s hV
  have hdep : ¬LinearIndependent K w := by
    intro hli
    have hcard := hli.fintype_card_le_finrank
    have hcardS : Fintype.card {X // X ∈ S} = S.card := by simp
    omega
  obtain ⟨g, hrel, i₀, hg₀⟩ := Fintype.not_linearIndependent_iff.mp hdep
  let X₀ : Finset α := i₀.val
  have hX₀ : X₀ ∈ S := i₀.property
  refine ⟨X₀, hX₀, ?_, ?_⟩
  · -- membership of the erased family
    intro X hX
    exact Finset.mem_of_mem_erase hX
  · intro Y hY hwit
    obtain ⟨X, hX, hdisj, hind⟩ := hwit
    by_cases hXX₀ : X = X₀
    · subst hXX₀
      -- The witness is the deleted member; use the linear relation among the wedge vectors.
      have hz₀ : ((w i₀ : ⋀[K]^s V) : ExteriorAlgebra K V) * wedgeFinset (K := K) v Y ≠ 0 := by
        rw [wedge_mul_wedge_ne_zero_iff]
        refine ⟨hdisj, ?_⟩
        exact (linearMatroid_indep_iff v _).mp hind
      have hrel_alg : ∑ i : {X // X ∈ S}, g i • ((w i : ⋀[K]^s V) : ExteriorAlgebra K V) = 0 := by
        have := congrArg (fun z : ⋀[K]^s V => (z : ExteriorAlgebra K V)) hrel
        simpa [Finset.sum_apply] using this
      have hmul : ∑ i : {X // X ∈ S},
          g i • (((w i : ⋀[K]^s V) : ExteriorAlgebra K V) * wedgeFinset (K := K) v Y) = 0 := by
        have := congrArg (fun z : ExteriorAlgebra K V => z * wedgeFinset (K := K) v Y) hrel_alg
        simpa [Finset.sum_mul, smul_mul_assoc] using this
      obtain ⟨i, hi_ne, hzi⟩ :=
        exists_nonzero_other_of_sum_eq_zero (K := K) (V := V) hmul hg₀ hz₀
      have hiX_ne : i.val ≠ X₀ := by
        intro h
        exact hi_ne (Subtype.ext h)
      have hwedge := (wedge_mul_wedge_ne_zero_iff (K := K) (V := V) v i.val
        (hS_card i.val i.property) Y).mp hzi
      refine ⟨i.val, Finset.mem_erase.mpr ⟨hiX_ne, i.property⟩, hwedge.1, ?_⟩
      exact (linearMatroid_indep_iff v _).mpr hwedge.2
    · -- A surviving witness already works.
      exact ⟨X, Finset.mem_erase.mpr ⟨hXX₀, hX⟩, hdisj, hind⟩

/-- Every family of independent `s`-element sets in a linear matroid of rank at most `r + s`
contains an `r`-representative subfamily of size at most `Nat.choose (r + s) s`. -/
theorem exists_representative_subfamily_of_linear (v : α → V) (r s : ℕ)
    (hV : finrank K V ≤ r + s) (S : Finset (Finset α))
    (hS_card : ∀ X ∈ S, X.card = s)
    (hS_ind : ∀ X ∈ S, LinearIndependent K (fun x : (X : Set α) => v x)) :
    ∃ S' ⊆ S, S'.card ≤ Nat.choose (r + s) s ∧
      (linearMatroid (K := K) v).IsRepresentative r S S' := by
  let B := Nat.choose (r + s) s
  have main : ∀ n : ℕ, ∀ S : Finset (Finset α), S.card = n →
      (∀ X ∈ S, X.card = s) →
      (∀ X ∈ S, LinearIndependent K (fun x : (X : Set α) => v x)) →
      ∃ S' ⊆ S, S'.card ≤ B ∧ (linearMatroid (K := K) v).IsRepresentative r S S' := by
    intro n
    induction n with
    | zero =>
      intro S hS _ _
      have hSempty : S = ∅ := Finset.card_eq_zero.mp hS
      subst hSempty
      exact ⟨∅, by simp, by simp [B],
        IsRepresentative.refl (linearMatroid (K := K) v) r ∅⟩
    | succ n ih =>
      intro S hScard hcardS hindS
      by_cases hle : S.card ≤ B
      · exact ⟨S, subset_rfl, hle,
          IsRepresentative.refl (linearMatroid (K := K) v) r S⟩
      · have hgt : B < S.card := lt_of_not_ge hle
        obtain ⟨X₀, hX₀, hrep⟩ :=
          exists_representative_erase_of_linear v r s hV S hcardS hindS (by simpa [B] using hgt)
        let S₀ := S.erase X₀
        have hS₀card : S₀.card = n := by
          rw [Finset.card_erase_of_mem hX₀, hScard]
          omega
        have hcardS₀ : ∀ X ∈ S₀, X.card = s := fun X hX =>
          hcardS X (Finset.mem_of_mem_erase hX)
        have hindS₀ : ∀ X ∈ S₀,
            LinearIndependent K (fun x : (X : Set α) => v x) := fun X hX =>
          hindS X (Finset.mem_of_mem_erase hX)
        obtain ⟨S', hS'sub, hS'card, hrep'⟩ := ih S₀ hS₀card hcardS₀ hindS₀
        exact ⟨S', hS'sub.trans (Finset.erase_subset _ _), hS'card, hrep.trans hrep'⟩
  exact main S.card S rfl hS_card hS_ind

end RepresentativeSets

end Matroid
