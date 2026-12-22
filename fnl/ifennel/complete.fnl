;; Tab completion, and docs for the symbol at the cursor. Plain symbols go to the completer fennel.repl hands us
;; (globals, REPL locals, specials, macros). Dotted and method paths
;; (a.b.c, s:upper) are walked here, because fennel's completer does not look
;; inside locals and ignores __index metatables.

(local fennel (require :fennel))
(local context (require :ifennel.context))
(local modules (require :ifennel.modules))

;; Calls whose arguments name modules; true if they load macro modules.
(local module-loaders {:require false
                       :include false
                       :import-macros true
                       :require-macros true})

(fn current-word [input]
  "The symbol being typed at the end of input."
  (input:match "[^%s%(%)%[%]{}\"';,`@~]*$"))

(fn lookup [t k]
  (when (= :table (type t)) (rawget t k)))

(fn index-table [v]
  "The table that v's __index points to, if any (string methods included)."
  (let [mt (getmetatable v)
        idx (and (= :table (type mt)) (rawget mt :__index))]
    (when (= :table (type idx)) idx)))

(fn field [v k]
  "Field k of v, following __index tables like method lookup does."
  (var t v)
  (var found nil)
  (for [_ 1 10 &until (or (not= nil found) (= nil t))]
    (set found (lookup t k))
    (set t (index-table t)))
  found)

(fn resolve [env path]
  "Look up a path like string.format or s:upper. The first segment is one of
the REPL's saved locals, which shadow globals, or else is looked up in env."
  (var v nil)
  (var first? true)
  (each [part (path:gmatch "[^.:]+")]
    (set v (if first?
               (let [locals (rawget env :___replLocals___)]
                 (case (lookup locals part)
                   nil (case (lookup locals (fennel.mangle part))
                         nil (lookup env part)
                         found found)
                   found found))
               (field v part)))
    (set first? false))
  v)

(fn lookup-syntax [scope name]
  "The special form or macro called name, if any. Macros may be in a table."
  (or (. scope.specials name)
      (let [found (accumulate [t scope.macros part (name:gmatch "[^.]+")
                               &until (= nil t)]
                    (when (= :table (type t))
                      (. t part)))]
        (when (not= found scope.macros)
          found))))

(fn escape [s]
  "Keep isocline from treating brackets as style markup."
  (pick-values 1 (s:gsub "[%[\\]" "\\%0")))

(fn shorten [s max]
  "Cut s to at most max bytes, without splitting a UTF-8 character."
  (if (<= (length s) max) s
      (.. (: (s:sub 1 (- max 3)) :gsub "[\192-\255]?[\128-\191]*$" "") "...")))

(fn describe [value]
  "A line on value for the completion menu: its arguments and the start of its
docstring if it has them, else its type."
  (when (not= nil value)
    (let [arglist (fennel.metadata:get value :fnl/arglist)
          docstring (fennel.metadata:get value :fnl/docstring)
          parts []]
      (when arglist
        (table.insert parts
                      (.. "("
                          (table.concat (icollect [_ arg (ipairs arglist)]
                                          (tostring arg))
                                        " ")
                          ")")))
      (case (and docstring (docstring:match "[^\r\n]+"))
        line (table.insert parts line))
      (if (next parts) (escape (shorten (table.concat parts "  ") 60))
          (type value)))))

(fn symbol-part? [k]
  "Whether k can be typed as one segment of a path like a.b.c."
  (and (= :string (type k)) (not= k "") (= k (current-word k))
       (not (k:find "[.:]"))))

(fn field-candidates [env word]
  "Candidates for a dotted or method path, as [completion value] pairs."
  (case (word:match "^(.+)([.:])([^.:]*)$")
    (base sep stem)
    (let [out []
          seen {}]
      (var t (resolve env base))
      (when (not= :table (type t)) (set t (index-table t)))
      (for [_ 1 10 &until (= nil t)]
        (each [k v (pairs t)]
          (when (and (symbol-part? k) (not (. seen k))
                     (= stem (k:sub 1 (length stem)))
                     (or (= sep ".") (= :function (type v))))
            (tset seen k true)
            (table.insert out [(.. base sep k) v])))
        (set t (index-table t)))
      out)
    _ []))

(fn module-candidates [{: inside : string : call-head : previous} word list-dir]
  "Candidates when a module name is being typed, as a :keyword or in a string,
and the text they replace. Returns nil in any other place."
  (let [loader (when call-head
                 (if (= previous :require) previous call-head))
        macros? (. module-loaders (or loader ""))
        (sigil stem) (if (= inside :string) (values "" string)
                         (= ":" (word:sub 1 1)) (values ":" (word:sub 2)))]
    (when (and (not= nil macros?) stem (not (stem:find "[%s\"]")))
      (values (icollect [_ name (ipairs (modules.find stem macros? list-dir))]
                {1 (.. sigil name) :display (escape name)})
              (.. sigil stem)))))

(fn symbol-candidates [word fennel-completer env scope locals]
  "Candidates for a plain symbol: names bound in the input, then the rest."
  (let [out (icollect [name (pairs locals)]
              (when (= word (name:sub 1 (length word)))
                [name nil :local]))]
    (each [_ name (ipairs (if fennel-completer (fennel-completer word) []))]
      (when (not (. locals name))
        (table.insert out [name (or (lookup-syntax scope name)
                                    (resolve env name))])))
    out))

(fn complete [input fennel-completer env ?opts]
  "Called by isocline with the text before the cursor. Returns completion
entries and how many bytes before the cursor they replace. Options are :scope,
the REPL's compiler scope, and :list-dir, needed to find modules on disk."
  (let [{: scope : list-dir} (or ?opts {})
        word (current-word input)
        ctx (context.analyze input word)]
    (case (module-candidates ctx word list-dir)
      (entries replaced) (values entries (length replaced))
      _ (let [base (word:match "^([^.:]+)[.:]")
              candidates (if (or ctx.inside (= word "") (= ":" (word:sub 1 1)))
                             []
                             ;; We don't know what a name in the input holds.
                             (and base (. ctx.locals base)) []
                             base (field-candidates env word)
                             (symbol-candidates word fennel-completer env
                                                (or scope (fennel.scope))
                                                ctx.locals))]
          (table.sort candidates #(< (. $1 1) (. $2 1)))
          (values (icollect [_ [c value help] (ipairs candidates)]
                    {1 c
                     :display (escape (case (c:match "[.:]([^.:]+)$")
                                        last last
                                        _ c))
                     :help (or help (describe value))})
                  (length word))))))

(fn doc-for [name env scope]
  "Documentation for a name, as ,doc shows it if it has any, or nil if it is not defined."
  (case (or (lookup-syntax scope name) (resolve env name))
    nil nil
    value (if (or (fennel.metadata:get value :fnl/arglist)
                  (fennel.metadata:get value :fnl/docstring))
              (fennel.doc value name)
              ;; Such as Lua's own functions.
              (.. name ": " (type value) ", undocumented"))))

(fn doc-at [input pos env ?scope]
  "Documentation for the symbol at the cursor or, failing that, for the function
of the call around it. pos is the number of bytes before the cursor."
  (let [scope (or ?scope (fennel.scope))
        before (input:sub 1 pos)
        {: head : locals : inside} (context.analyze before (current-word before))
        name (when (not inside) (context.symbol-at input pos))]
    (fn doc [name]
      (if (not name) nil
          ;; What the input itself binds has no value yet.
          (. locals (name:match "^[^.:]*")) (.. name ": local")
          (doc-for name env scope)))
    (or (doc name) (doc head))))

{: complete : current-word : doc-at : escape}
