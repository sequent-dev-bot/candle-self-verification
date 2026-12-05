val _ = loadPath := valOf (OS.Process.getEnv "HOL_PFT_LIB_DIR") :: !loadPath;
val _ = load "PFTWriter";

local
  fun read_file path reader = let
    val input = TextIO.openIn path
  in (reader input before TextIO.closeIn input)
     handle exn => (TextIO.closeIn input; raise exn)
  end

  fun read_lines input = let
    fun read acc = case TextIO.inputLine input of
        NONE => rev acc
      | SOME line => read (String.substring (line, 0, size line - 1) :: acc)
  in read [] end

  (* Only the vocabulary is shared with the converter. Decode source terms
     from .dat with the ordinary theory data reader and HOL term operations. *)
  val candle_names = [
    ("min$bool", "bool"), ("min$fun", "fun"), ("min$ind", "ind"),
    ("min$=", "="), ("min$==>", "==>"), ("min$@", "@"),
    ("bool$T", "T"), ("bool$F", "F"), ("bool$/\\", "/\\"),
    ("bool$\\/", "\\/"), ("bool$~", "~"), ("bool$!", "!"), ("bool$?", "?"),
    ("bool$COND", "COND"), ("bool$LET", "LET"),
    ("bool$ONE_ONE", "ONE_ONE"), ("bool$ONTO", "ONTO"),
    ("num$num", "num"), ("num$0", "_0"), ("num$SUC", "SUC"), ("prim_rec$<", "<"),
    ("arithmetic$+", "+"), ("arithmetic$-", "-"), ("arithmetic$*", "*"),
    ("arithmetic$DIV", "DIV"), ("arithmetic$MOD", "MOD"),
    ("arithmetic$NUMERAL", "NUMERAL"), ("arithmetic$ZERO", "_0"),
    ("arithmetic$BIT1", "BIT1"), ("arithmetic$BIT2", "BIT2"),
    ("cv$cv", "cval"), ("cv$Num", "Cexp_num"), ("cv$Pair", "Cexp_pair"),
    ("cv$cv_add", "Cexp_add"), ("cv$cv_sub", "Cexp_sub"),
    ("cv$cv_mul", "Cexp_mul"), ("cv$cv_div", "Cexp_div"),
    ("cv$cv_mod", "Cexp_mod"), ("cv$cv_lt", "Cexp_less"),
    ("cv$cv_if", "Cexp_if"), ("cv$cv_fst", "Cexp_fst"),
    ("cv$cv_snd", "Cexp_snd"), ("cv$cv_ispair", "Cexp_ispair"),
    ("cv$cv_eq", "Cexp_eq")]

  fun candle_name thy name = let
    val key = thy ^ "$" ^ name
  in case List.find (fn (s, _) => s = key) candle_names of
       SOME (_, s) => s
     | NONE => key
  end

  val axiom_names = ["SELECT_AX", "ETA_AX", "INFINITY_AX"]
  val axioms = ref ([] : (string * Term.term) list)
  val target_name = valOf (OS.Process.getEnv "TRACE_EXPECTED_TARGET")
  val target = ref ([] : (string * (Term.term list * Term.term)) list)
  val tags = ref (Symtab.empty : int Symtab.table)

  fun tag_count name =
    case Symtab.lookup (!tags) name of
      NONE => tags := Symtab.update (name, 1) (!tags)
    | SOME n => tags := Symtab.update (name, n + 1) (!tags)

  fun register line = let
    val (thy, trace) =
      case String.fields (fn c => c = #"\t") line of
        [thy, trace] => (thy, trace)
      | _ => raise Fail ("invalid raw-order row: " ^ line)
    val path = String.substring (trace, 0, size trace - size ".tr.gz") ^ ".dat"
    val {name, tables, newsig = {types, consts}, exports, ...} =
      RawTheoryReader.force path RawTheoryReader.decode
        (read_file path HOLsexp.fromStream)
    val _ = if name <> thy then raise Fail ("unexpected theory " ^ name) else ()
    val sealed = KernelSig.is_sealed_thy thy
    val _ = if sealed orelse Theory.incorporate_types thy types then ()
            else raise Fail ("failed to register source types for " ^ thy)
    val {stringt, idt, typet, termt} = tables
    val ids = SharingTables.build_id_vector stringt idt
    val tys = SharingTables.build_type_vector ids typet
    val _ = if sealed orelse Theory.incorporate_consts thy
                  (map (fn (name, i) => (name, Vector.sub (tys, i))) consts) then ()
            else raise Fail ("failed to register source constants for " ^ thy)
    val tms = SharingTables.build_term_vector ids tys termt
    val term = Term.read_raw tms
    fun named ({name, class, concl, hyps, tags = names, ...} :
               string RawTheory_dtype.raw_thm) = (
      List.app tag_count names;
      if thy ^ "$" ^ name = target_name then (
        print ("TARGET " ^ target_name ^ " hyps " ^ Int.toString (length hyps) ^
               " tags [" ^ String.concatWith "," names ^ "]\n");
        target := (target_name, (map term hyps, term concl)) :: !target)
      else if thy = "bool" andalso List.exists (fn n => n = name) axiom_names then
        (case (class, hyps) of
           (RawTheory_dtype.Axm, []) => axioms := (name, term concl) :: !axioms
         | _ => raise Fail ("unexpected source axiom " ^ name))
      else ())
  in List.app named (#thms exports)
  end

  (* This PFT contains only term construction, LOAD and EXPECT. It
     introduces no logical symbols, proof steps, or axioms. *)
  fun write_checks path checks = let
    val out = PFTWriter.openOut {file = path, version = "0.1.0", ruleset = "candle"}
    val next_ty = ref 0
    val next_tm = ref 0
    val ty_ids = ref Typetab.empty
    val tm_ids = ref Termtab.empty
    fun fresh counter = !counter before counter := !counter + 1
    fun ty t =
      case Typetab.lookup (!ty_ids) t of
        SOME id => id
      | NONE => let
          val id = fresh next_ty
          val _ = if Type.is_vartype t then
                    PFTWriter.tyvar out id (Type.dest_vartype t)
                  else let val {Thy, Tyop, Args} = Type.dest_thy_type t
                       in PFTWriter.tyop out id (candle_name Thy Tyop) (map ty Args) end
          val _ = ty_ids := Typetab.update (t, id) (!ty_ids)
        in id end
    fun tm t =
      case Termtab.lookup (!tm_ids) t of
        SOME id => id
      | NONE => let
          val id = fresh next_tm
          val _ = if Term.is_var t then
                    let val (name, typ) = Term.dest_var t
                    in PFTWriter.var out id name (ty typ) end
                  else if Term.is_const t then
                    let val {Thy, Name, Ty} = Term.dest_thy_const t
                    in PFTWriter.const out id (candle_name Thy Name) (ty Ty) end
                  else if Term.is_comb t then
                    let val (f, x) = Term.dest_comb t
                    in PFTWriter.comb out id (tm f) (tm x) end
                  else
                    let val (v, b) = Term.dest_abs t
                    in PFTWriter.abs out id (tm v) (tm b) end
          val _ = tm_ids := Termtab.update (t, id) (!tm_ids)
        in id end
    fun expect (name, (hyps, concl)) = (
      PFTWriter.load out 0 name;
      PFTWriter.expect out 0 (map tm hyps) (tm concl))
  in
    List.app expect checks;
    PFTWriter.closeOut out {n_ty = !next_ty, n_tm = !next_tm, n_th = 1}
  end

in
  val _ = List.app register (read_file "raw-order.txt" read_lines)
  val _ = List.app (fn (name, n) => print ("TAG " ^ name ^ " " ^ Int.toString n ^ "\n"))
    (Symtab.dest (!tags))
  val _ = if length (!target) = 1 then () else raise Fail "expected exactly one target in the source"
  val _ = if length (!axioms) = 3 then () else raise Fail "canonical axiom count"
  val axiom_checks = map (fn (name, term) => ("proof-axiom:" ^ name, ([], term))) (!axioms)
  val _ = write_checks "expected-axioms.pft" axiom_checks
  val _ = write_checks "expected-target.pft" (rev (!target))
  val _ = print "TARGET_EXPECTED_COMPLETE\n"
end;
