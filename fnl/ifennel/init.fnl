;; ifennel: a friendlier Fennel REPL. fennel.repl does the evaluation, locals,
;; ,commands and error handling; we supply the line editor (isocline), input
;; and output highlighting, completion and IPython-style In/Out prompts.

(local fennel (require :fennel))
(local lexer (require :ifennel.lexer))
(local complete (require :ifennel.complete))

(fn history-file []
  (case (os.getenv :HOME)
    home (.. home "/.ifennel_history")))

(fn color? []
  (and (not (os.getenv :NO_COLOR)) (not= (os.getenv :TERM) :dumb)))

(fn sgr [code s]
  (if (color?) (.. "\027[" code "m" s "\027[0m") s))

(fn setup-editor [ic]
  (each [kind style (pairs lexer.theme)]
    (ic.style_def (.. :fnl- kind) style.ic))
  (ic.style_def :ic-prompt "ansi-green")
  ;; Continuation rows are padded to the prompt's width: "   ...: ".
  (ic.set_prompt_marker ": " "...: ")
  (ic.set_history (history-file) 1000)
  ;; Enter on an incomplete form inserts a newline, so the whole form stays
  ;; editable until it is submitted. Auto-closing would make every form look
  ;; complete, so Enter would submit `(fn f [x]` as `(fn f [x])`.
  (ic.set_is_complete #(not (lexer.incomplete? $)))
  ;; A trailing \ can be part of a string escape; never eat it on Enter.
  (ic.set_multiline_eol nil)
  (ic.enable :brace_insertion false)
  (ic.enable :brace_matching true)
  (ic.enable :beep false)
  (ic.set_hint_delay 250)
  (ic.set_highlighter lexer.highlight))

(fn forget-history-lines [ic lines]
  "isocline records each readline result; drop the pieces of a form read
over several calls so it can be stored as a whole. (Entries under two bytes
are never recorded.) A form edited in one buffer is already a single entry."
  (each [_ line (ipairs lines)]
    (when (< 1 (length line))
      (ic.history_remove_last))))

(fn isocline-repl [ic options]
  (let [opts (collect [k v (pairs options)] k v)
        env (or opts.env _G)]
    (var n 1)
    (var submitted? false)
    (var command? false)
    (var fennel-completer nil)
    (fn prompt [] (.. "In \\[" n "]"))
    (fn continuation []
      (.. (string.rep " " (- (length (.. "In [" n "]")) 3)) "..."))

    (fn read-chunk [{:stack-size depth}]
      ;; Fennel asks again once our previous chunk has been evaluated.
      (when (and submitted? (= depth 0))
        (set n (+ n 1)))
      (set submitted? false)
      ;; Normally one readline returns a whole form, since Enter only submits
      ;; complete input. We loop with continuation prompts when that fails:
      ;; stdin is not a terminal, or fennel's parser still wants more (depth).
      (local lines [])
      (var chunk nil)
      (var eof? false)
      (while (not (or chunk eof?))
        (case (ic.readline (if (or (< 0 depth) (next lines))
                               (continuation)
                               (prompt)))
          nil (set eof? true)
          ;; Ctrl-C (which clears the line) and Enter on an empty line both
          ;; read as "": at a continuation prompt that abandons the form.
          "" (when (next lines)
               (io.write (sgr "90" "(cancelled)") "\n")
               (forget-history-lines ic lines)
               (while (next lines) (table.remove lines)))
          line (do
                 (table.insert lines line)
                 (let [text (table.concat lines "\n")]
                   (when (or (< 0 depth) (not (lexer.incomplete? text)))
                     (set chunk (.. text "\n")))))))
      (when chunk
        (when (< 1 (length lines))
          (forget-history-lines ic lines)
          (ic.history_add (chunk:sub 1 -2)))
        (set submitted? true)
        (set command? (not= nil (chunk:find "^%s*,")))
        ;; Ctrl-C during evaluation raises "interrupted!" in the running code.
        (ic.catch_sigint))
      chunk)

    (fn on-values [xs]
      ;; ,commands report through here too, with plain text rather than values.
      ;; Like IPython with None, a lone nil prints nothing.
      (if command? (print (table.concat xs "\t"))
          (and (next xs) (not (and (= 1 (length xs)) (= "nil" (. xs 1)))))
        (let [out (table.concat xs "\t")
              out (if (color?) (lexer.colorize out) out)]
          (io.write (sgr "31" (.. "Out[" n "]:"))
                    (if (out:find "\n") "\n" " ")
                    out "\n"))))

    (fn on-error [errtype err lua-source]
      (when (and (= errtype "Lua Compile") lua-source)
        (io.stderr:write "Bad code generated - likely a compiler bug:\n"
                         lua-source "\n"))
      (io.stderr:write (sgr "91" (.. errtype " error:")) " " (tostring err)
                       "\n"))

    (setup-editor ic)
    (ic.set_completer (fn [input]
                        (complete.complete input fennel-completer env)))
    (set opts.readChunk read-chunk)
    (set opts.onValues on-values)
    (set opts.onError on-error)
    (set opts.registerCompleter #(set fennel-completer $))
    (print (.. (fennel.runtime-version)
               (sgr "90" "  (,help for commands, Ctrl-D to exit)")))
    (fennel.repl opts)))

(fn start [?opts]
  "Start the REPL with fennel.repl options. Falls back to fennel's plain REPL
(which uses GNU readline when the `readline` rock is installed) if the
isocline module is missing. Unlike `main`, this loads no init file and
installs no module searcher unless the options say so."
  (let [opts (or ?opts {})]
    (case (pcall require :ifennel.isocline)
      (true ic) (isocline-repl ic opts)
      (false err) (do
                    (when (os.getenv :IFENNEL_DEBUG)
                      (io.stderr:write err "\n"))
                    (fennel.repl opts)))))

(fn main [args]
  "Entry point for bin/ifennel: handle command-line args like the fennel
launcher does (flags, .fnl module searcher, fennelrc), then start the REPL."
  (let [cli (require :ifennel.cli)]
    (case (cli.parse (or args []))
      (nil err) (do
                  (io.stderr:write "ifennel: " err "\n"
                                   "Try 'ifennel --help' for more information.\n")
                  (os.exit 2))
      {:help? true} (print cli.usage)
      {:version? true} (print (.. "ifennel " cli.version " ("
                                  (fennel.runtime-version) ")"))
      parsed (case (xpcall #(cli.apply parsed) fennel.traceback)
               (true options) (start options)
               (_ err) (do
                         (io.stderr:write (tostring err) "\n")
                         (os.exit 1))))))

{: start : main}
