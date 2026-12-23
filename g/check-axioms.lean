/-
Check that nothing in the given libraries depends on an axiom other than Lean's three standard
ones. This includes `sorry` and `native_decide`, which use axioms too, and axioms that a declaration
only uses through others, even through private ones or other packages.

Usage, after building the libraries:

  lake env lean --run g/check-axioms.lean Mathlib Archive Counterexamples

It reads the compiled files (.olean), and runs no code from them.

g/sandbox.sh uses it like this, for code that could have tampered with Lean while it was built:

  lean --run g/check-axioms.lean --untrusted DIR CHANGED Mathlib Archive Counterexamples

DIR has the compiled files of the untrusted build, and the file CHANGED lists the modules whose
source was changed. These modules, everything that imports them, and what else is missing from the
trusted compiled files are read from DIR, and Lean's kernel checks all their proofs again. All other
modules are read from the trusted files in LEAN_PATH, even if the build changed them.
-/
import Lean
import Lean.Replay

open Lean

/-- The axioms that mathlib allows. -/
def standard : NameSet := .ofList [``propext, ``Classical.choice, ``Quot.sound]

/-- Constants that depend on a nonstandard axiom, with one such axiom for each. -/
abbrev Tainted := NameMap Name

/-- The types and bodies of a constant, or of its constructors. -/
def expressions (info : ConstantInfo) : Array Expr :=
  match info with
  | .defnInfo v => #[v.type, v.value]
  | .thmInfo v => #[v.type, v.value]
  | .opaqueInfo v => #[v.type, v.value]
  | .inductInfo v => #[v.type] ++ v.ctors.toArray.map (mkConst ·)
  | _ => #[info.type]

/-- A nonstandard axiom that the constant depends on, given the constants already known to. -/
def cause? (tainted : Tainted) (info : ConstantInfo) : Option Name :=
  if info matches .axiomInfo _ then
    if standard.contains info.name then none else some info.name
  else
    (expressions info).findSome? fun e => e.getUsedConstants.findSome? fun c =>
      (tainted.find? c).filter fun ax =>
        -- `unsafe` code may use `lcProof` in place of a proof. The kernel lets no theorem or
        -- ordinary definition refer to unsafe code.
        !(ax == ``lcProof && info.isUnsafe)

/-- Whether a module has an axiom of its own or mentions a tainted constant. -/
def needsCheck (tainted : Tainted) (constants : Array ConstantInfo) : Bool := Id.run do
  if constants.any fun i => i matches .axiomInfo _ && !standard.contains i.name then return true
  -- Search many expressions as one, so that what they share is visited only once.
  let mut i := 0
  while i < constants.size do
    let chunk := constants.extract i (i + 200)
    if (mkAppN (mkConst .anonymous) (chunk.flatMap expressions)).getUsedConstants.any
        tainted.contains then return true
    i := i + 200
  return false

/-- Find the tainted constants of a module, given those of its imports. -/
def checkModule (constants : Array ConstantInfo) (imported : Tainted) : Tainted := Id.run do
  let mut own : Tainted := {}
  let mut all := imported
  let mut again := needsCheck imported constants
  -- The constants of a module are in no particular order, so repeat until nothing new turns up.
  while again do
    again := false
    for info in constants do
      if own.contains info.name then continue
      if let some cause := cause? all info then
        own := own.insert info.name cause
        all := all.insert info.name cause
        again := true
  return own

structure CheckedModule where
  constants : Array ConstantInfo
  imports : Array Name
  /-- Read from the untrusted build. -/
  untrusted : Bool
  /-- Tainted constants of the module itself. -/
  own : Task Tainted
  /-- Tainted constants of the module and everything it imports. -/
  all : Task Tainted
  deriving Inhabited

structure Untrusted where
  dir : System.FilePath
  changed : NameSet

structure LoadState where
  modules : NameMap CheckedModule := {}
  /-- Modules read from the untrusted build, each after its imports. -/
  untrusted : Array Name := #[]

abbrev LoadM := ReaderT (Option Untrusted) <| StateRefT LoadState IO

/-- The files of a compiled module. With the module system, only the last one has all proofs. -/
def parts (olean : System.FilePath) : IO (Array System.FilePath) := do
  let private? := #["server", "private"].map olean.addExtension
  return #[olean] ++ (← private?.filterM (·.pathExists))

def readModule (name : Name) (olean : System.FilePath) : IO ModuleData := do
  unless ← olean.pathExists do
    throw <| .userError s!"{olean} does not exist; build {name} first"
  let files ← parts olean
  let some (data, _) := (← readModuleDataParts files).back?
    | throw <| .userError s!"{olean} is empty"
  if data.isModule && files.size != 3 then
    throw <| .userError s!"{olean} has no private part, so its proofs can't be checked"
  return data

/-- The hashes that Lake wrote down for a compiled module. -/
def hashes (olean : System.FilePath) : IO (Array String) := do
  (← parts olean).mapM fun f => do
    let hash := f.addExtension "hash"
    if ← hash.pathExists then IO.FS.readFile hash else return ""

/-- Read a module and everything it imports, and check each as soon as its imports are done. -/
partial def load (name : Name) : LoadM CheckedModule := do
  if let some m := (← get).modules.find? name then return m
  let trusted ← findOLean name
  let mut file := trusted
  let mut untrusted := false
  let mut other? : Option System.FilePath := none
  if let some u ← read then
    let other := modToFilePath u.dir name "olean"
    if ← other.pathExists then
      other? := some other
      -- The trusted file may also be missing or out of date, if it wasn't built since a sync.
      untrusted ← pure (u.changed.contains name) <||> (return !(← trusted.pathExists)) <||>
        (return (← hashes trusted) != (← hashes other))
      if untrusted then file := other
    else if u.changed.contains name then
      throw <| .userError s!"{name} was changed, but not built"
  let mut data ← readModule name file
  let mut imports ← data.imports.mapM fun i => load i.module
  if let some other := other? then
    if !untrusted && imports.any (·.untrusted) then
      untrusted := true
      data ← readModule name other
      imports ← data.imports.mapM fun i => load i.module
  let imported := Task.mapList (tasks := imports.toList.map (·.all)) fun sets =>
    sets.foldl (init := ({} : Tainted)) fun acc s =>
      if acc.isEmpty then s else s.foldl (init := acc) fun acc k v =>
        if acc.contains k then acc else acc.insert k v
  let constants := data.constants
  let own := imported.map (checkModule constants)
  let all := imported.bind fun i => own.map fun o => o.foldl (init := i) (·.insert · ·)
  let m := { constants, imports := data.imports.map (·.module), untrusted, own, all }
  modify fun s => { s with
    modules := s.modules.insert name m
    untrusted := if untrusted then s.untrusted.push name else s.untrusted }
  return m

/-- Let the kernel check all declarations of the untrusted modules, on top of the trusted ones. -/
def replay (s : LoadState) : IO Unit := do
  let mut imports : NameSet := {}
  for name in s.untrusted do
    for i in s.modules.get! name |>.imports do
      unless (s.modules.get! i).untrusted do imports := imports.insert i
  let env ← importModules (imports.toArray.map ({ module := · })) {} (level := .private)
  let mut kernel := env.toKernelEnv
  let mut count := 0
  for name in s.untrusted do
    let constants := (s.modules.get! name).constants
    count := count + constants.size
    try
      kernel ← kernel.replay <| .ofList <| constants.toList.map fun c => (c.name, c)
    catch e =>
      throw <| .userError s!"Lean's kernel rejects {name}: {e}"
  IO.println s!"Lean's kernel accepts the {count} declarations in {s.untrusted.size} new or \
    affected modules."

def main (args : List String) : IO UInt32 := do
  let (untrusted?, args) ← match args with
    | "--untrusted" :: dir :: changed :: args =>
      let names := (← IO.FS.lines changed).filter (!·.isEmpty) |>.map String.toName
      pure (some { dir, changed := .ofArray names }, args)
    | _ => pure (none, args)
  if args.isEmpty then
    IO.eprintln "usage: lake env lean --run g/check-axioms.lean LIBRARY..."
    return 2
  let libs := args.map String.toName
  initSearchPath (← findSysroot)
  let (_, state) ← (libs.forM (discard <| load ·)).run untrusted? |>.run {}
  if let some u := untrusted? then
    for name in u.changed do
      if libs.any (·.isPrefixOf name) && !state.modules.contains name then
        throw <| .userError s!"{name} was changed, but nothing imports it, so it wasn't checked"
  let mut count := 0
  let mut found : Array String := #[]
  for (name, m) in state.modules do
    if libs.any (·.isPrefixOf name) then
      count := count + m.constants.size
      for (c, cause) in m.own.get do
        let reason := if c == cause then "is an axiom" else s!"uses {cause}"
        found := found.push s!"  {name}: {privateToUserName c} {reason}"
  if found.isEmpty then
    IO.println s!"None of the {count} declarations uses a nonstandard axiom."
    unless state.untrusted.isEmpty do replay state
    return 0
  IO.println s!"{found.size} of {count} declarations use nonstandard axioms:"
  found.qsort (· < ·) |>.forM (IO.println ·)
  return 1
