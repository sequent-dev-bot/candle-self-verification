local
  fun read_file path reader = let
    val input = TextIO.openIn path
  in
    (reader input before TextIO.closeIn input)
    handle exn => (TextIO.closeIn input; raise exn)
  end

  fun read_lines input = let
    fun loop acc = case TextIO.inputLine input of
        NONE => rev acc
      | SOME line => loop (String.substring (line, 0, size line - 1) :: acc)
  in loop [] end

  val suffix = "Theory.tr.gz"
  fun add_trace (path, traces) = let
    val file = OS.Path.file path
    val _ = if String.isSuffix suffix file then ()
            else raise Fail ("invalid trace path " ^ path)
    val theory = String.substring (file, 0, size file - size suffix)
  in
    case Symtab.lookup traces theory of
      NONE => Symtab.update (theory, path) traces
    | SOME previous =>
        raise Fail ("ambiguous trace paths: " ^ previous ^ " and " ^ path)
  end

  val traces = List.foldl add_trace Symtab.empty
    (read_file "trace-paths.txt" read_lines)
  val seen = ref (Symtab.update ("min", ()) Symtab.empty)
  val ordering = TextIO.openOut "raw-order.txt"

  fun visit theory =
    if Option.isSome (Symtab.lookup (!seen) theory) then () else let
      val trace = case Symtab.lookup traces theory of
          SOME path => path
        | NONE => raise Fail ("missing proof trace for " ^ theory)
      val data_path = String.substring (trace, 0, size trace - size ".tr.gz") ^ ".dat"
      val {name, parents, ...} = RawTheoryReader.force data_path RawTheoryReader.decode
        (read_file data_path HOLsexp.fromStream)
      val _ = if name = theory then ()
              else raise Fail ("unexpected theory " ^ name ^ " in " ^ data_path)
      val _ = seen := Symtab.update (theory, ()) (!seen)
      val _ = List.app (visit o #thy) parents
    in TextIO.output (ordering, theory ^ "\t" ^ trace ^ "\n") end
in
  val _ = visit (valOf (OS.Process.getEnv "TRACE_ROOT_THEORY"))
  val _ = TextIO.closeOut ordering
  val _ = print "SOURCE_ORDER_COMPLETE\n"
end;
