;; Tab completion. Plain symbols go to the completer fennel.repl hands us
;; (globals, REPL locals, specials, macros). Dotted and method paths
;; (a.b.c, s:upper) are walked here, because fennel's completer does not look
;; inside locals and ignores __index metatables.

(local fennel (require :fennel))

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

(fn describe [value]
  (case (type value)
    :function (case (fennel.metadata:get value :fnl/arglist)
                arglist (.. "(" (table.concat arglist " ") ")")
                _ "function")
    :nil nil
    t t))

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
          (when (and (= :string (type k)) (not (. seen k))
                     (= stem (k:sub 1 (length stem)))
                     (or (= sep ".") (= :function (type v))))
            (tset seen k true)
            (table.insert out [(.. base sep k) v])))
        (set t (index-table t)))
      out)
    _ []))

(fn complete [input fennel-completer env]
  "Called by isocline with the text before the cursor. Returns completion
entries and how many bytes before the cursor they replace."
  (let [word (current-word input)
        candidates (if (or (= word "") (= ":" (word:sub 1 1))) []
                       (word:find "[.:]") (field-candidates env word)
                       fennel-completer
                       (icollect [_ c (ipairs (fennel-completer word))]
                         [c (resolve env c)])
                       [])]
    (table.sort candidates #(< (. $1 1) (. $2 1)))
    (values (icollect [_ [c value] (ipairs candidates)]
              {1 c
               :display (case (c:match "[.:]([^.:]+)$") last last _ c)
               :help (describe value)})
            (length word))))

{: complete : current-word}
