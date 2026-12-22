(local fennel (require :fennel))
(local complete (require :ifennel.complete))
(local {: is= : is} (require :check))

(fn with-arglist [arglist]
  ;; Lua 5.2 and 5.3 reuse closures that capture the same values, and metadata
  ;; is per function, so capture something to get a new function every time.
  (let [f (fn [] arglist)]
    (fennel.metadata:set f :fnl/arglist arglist)
    f))

(fn run [input env ?fennel-completer]
  "Completions as [completion display help] triples, and the delete count."
  (let [(entries del) (complete.complete input ?fennel-completer env)]
    (values (icollect [_ e (ipairs entries)] [(. e 1) e.display e.help])
            del)))

(fn completions [input env ?fennel-completer]
  (icollect [_ [c] (ipairs (run input env ?fennel-completer))] c))

(local disk {"." ["." ".." :.git :app.fnl :notes.txt :pkg :docs :native.so]
             "./pkg" [:init.fnl :util.fnl]
             "./pkg/" [:init.fnl :util.fnl]
             "./docs" [:a.md]})

(fn with-disk [f]
  "Call f with search paths that match the fake disk."
  (let [saved [fennel.path package.path package.cpath (. fennel :macro-path)]]
    (set fennel.path "./?.fnl")
    (set package.path "")
    (set package.cpath "./?.so")
    (tset fennel :macro-path "./?.fnl")
    (let [(ok? err) (pcall f)]
      (set fennel.path (. saved 1))
      (set package.path (. saved 2))
      (set package.cpath (. saved 3))
      (tset fennel :macro-path (. saved 4))
      (when (not ok?) (error err 0)))))

(fn module-completions [input]
  (let [list-dir #(or (. disk $) (. disk (.. $ "/")) (. disk ($:gsub "/$" "")))
        (entries del) (complete.complete input nil {} {: list-dir})]
    (values (icollect [_ [c] (ipairs entries)] c) del)))

{:current-word
 #(do
    (is= :ba (complete.current-word "(foo ba"))
    (is= :string.fo (complete.current-word "(string.fo"))
    (is= :s:up (complete.current-word "[s:up"))
    (is= "" (complete.current-word "(foo ")))

 :dotted-path
 #(let [env {:lib {:alpha (with-arglist [:a :b]) :also 1 :beta 2}}
        (entries del) (run "(lib.al" env)]
    (is= [[:lib.alpha :alpha "(a b)"] [:lib.also :also :number]] entries)
    (is= 6 del))

 :only-keys-that-are-symbols
 #(is= [:t.a-b?] (completions "(t." {:t {:a-b? 1 "a[b]" 2 "a b" 3 :a.b 4 "" 5
                                         1 6}}))

 :nested-path
 #(is= [:a.b.c] (completions "(a.b.c" {:a {:b {:c 1 :d 2}}}))

 :method-path-only-functions
 #(is= [:t:f] (completions "(t:" {:t {:f (fn []) :n 1}}))

 :follows-__index
 #(let [obj (setmetatable {:own 1} {:__index {:inherited (fn [])}})]
    (is= [:obj.inherited :obj.own] (completions "(obj." {: obj})))

 :string-methods-on-repl-local
 #(let [env {:___replLocals___ {:s "hi"}}]
    (is= [:s:upper] (completions "(s:upp" env)))

 :dashed-repl-local
 ;; fennel.repl keys saved locals by their Fennel name, not the mangled one.
 #(let [env {:___replLocals___ {:my-var {:k 1}}}]
    (is= [:my-var.k] (completions "(my-var.k" env)))

 :local-shadows-global
 #(let [env {:s {:global 1} :___replLocals___ {:s {:local 1}}}]
    (is= [:s.local] (completions "(s." env)))

 :keywords-not-completed
 #(let [(entries del) (run "(foo :ab" {} #(error "not called"))]
    (is= [] entries)
    (is= 3 del))

 :plain-symbols-use-fennel-completer
 #(let [env {:wordaa (with-arglist [:x])}
        completer (fn [word] [(.. word :zz) (.. word :aa)])]
    (is= [[:wordaa :wordaa "(x)"] [:wordzz :wordzz nil]]
         (run "(word" env completer)))

 :no-fennel-completer
 #(is= [] (completions "(wor" {:word 1}))

 :modules
 #(with-disk
    #(do
       (is= [":app"] (module-completions "(require :ap"))
       (is= [:app] (module-completions "(require \"ap"))
       (is= 2 (select 2 (module-completions "(require \"ap")))
       (is= [":pkg."] (module-completions "(require :pk"))
       (is= [":pkg.init" ":pkg.util"] (module-completions "(require :pkg."))
       (is= [":native"] (module-completions "(pcall require :nat"))
       ;; Nothing for directories without modules, or C modules for macros.
       (is= [] (module-completions "(require :doc"))
       (is= [] (module-completions "(import-macros m :nat"))
       (is= [":app"] (module-completions "(import-macros {: x} :ap"))
       (is= [] (module-completions "(import-macros {:a"))
       (is= [] (module-completions "(require [:ap"))
       (is= [] (module-completions "(require :."))
       (is= [] (module-completions "(require :.."))
       (is= [] (module-completions "(print :ap"))))

 :loaded-modules
 #(is= [":ifennel.lexer"] (module-completions "(require :ifennel.lex"))

 :nothing-in-strings-and-comments
 #(do
    (is= [] (completions "(print \"lib.a" {:lib {:a 1}}))
    (is= [] (completions "(print) ; lib.a" {:lib {:a 1}})))

 :names-bound-in-input
 #(do
    (is= [[:my-long-name :my-long-name :local] [:my-max :my-max :number]]
         (run "(let [my-long-name 3] (+ my-" {:my-max 1} #[:my-max]))
    ;; They hide the global of the same name, whose fields are irrelevant.
    (is= [[:lib :lib :local]] (run "(fn [lib] (li" {:lib {:a 1}} #[:lib]))
    (is= [] (completions "(fn [lib] lib." {:lib {:a 1}}))
    ;; Not before the local's own value is finished.
    (is= [:lib.a] (completions "(local lib (lib." {:lib {:a 1}})))

 :help-has-docstring
 #(let [f (with-arglist ["[a]" :b])]
    (fennel.metadata:set f :fnl/docstring "Do it.\r\nAnd more.")
    (is= [[:lib.f :f "(\\[a] b)  Do it."]] (run "(lib.f" {:lib {: f}}))
    (fennel.metadata:set f :fnl/docstring (string.rep "é" 80))
    (let [[[_ _ help]] (run "(lib.f" {:lib {: f}})]
      (is (<= (length help) 61))
      (is (help:find "é%.%.%.$") help)))

 :help-for-specials-and-macros
 #(let [[[_ _ let-help]] (run "(le" {} #[:let])
        [[_ _ when-help]] (run "(whe" {} #[:when])]
    (is (let-help:find "new scope" 1 true) let-help)
    (is (when-help:find "condition" 1 true) when-help))

 :doc-at
 #(let [f (with-arglist [:x])
        env {:lib {: f :n 1}}]
    (fennel.metadata:set f :fnl/docstring "Do it.")
    (is= "(lib.f x)\n  Do it." (complete.doc-at "(lib.f 1)" 3 env))
    ;; Away from a symbol, or on an unknown one: the enclosing call.
    (is= "(lib.f x)\n  Do it." (complete.doc-at "(lib.f 1 " 9 env))
    (is= "(lib.f x)\n  Do it." (complete.doc-at "(lib.f \"a b" 11 env))
    (is= "lib.n: number, undocumented" (complete.doc-at "lib.n" 5 env))
    (is= nil (complete.doc-at "nope" 4 env))
    (is= nil (complete.doc-at "..." 3 env))
    (is= nil (complete.doc-at "when.nonsense" 13 env))
    (is= nil (complete.doc-at "" 0 env))
    (is= "lib: local" (complete.doc-at "(let [lib 1] lib" 16 env)))}
