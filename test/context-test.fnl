(local context (require :ifennel.context))
(local {: current-word} (require :ifennel.complete))
(local {: is= : is} (require :check))

(fn analyze [input]
  (context.analyze input (current-word input)))

(fn locals [input]
  (let [out (icollect [name (pairs (. (analyze input) :locals))] name)]
    (table.sort out)
    out))

{:let
 #(do
    (is= [:a :b] (locals "(let [a 1 b c] (+ "))
    ;; Earlier bindings are visible to later ones; the word being typed is not
    ;; a binding.
    (is= [:a] (locals "(let [a 1 b (+ al"))
    (is= [:f :x] (locals "(let [f #(+ $ 1) x 2] ")))

 :closed-forms-bind-nothing
 #(is= [] (locals "(let [a 1] a) (fn [b] b) "))

 :destructuring
 #(is= [:a :b :c :d :rest]
       (locals "(let [{:k a : b} t [c & rest] u (d _) (f)] "))

 :functions
 #(do
    (is= [:?y :f :x :z] (locals "(fn f [x ?y {: z} ...] "))
    (is= [:x] (locals "(fn [x] "))
    (is= [:x] (locals "(map (λ [x] ")))

 :nested
 #(is= [:a :b :f] (locals "(fn f [a] (let [b 1] (print "))

 :iterators
 #(do
    (is= [:k :v] (locals "(each [k v (pairs t)] "))
    (is= [:x] (locals "(icollect [_ x (ipairs t) &until done] "))
    (is= [:acc :x] (locals "(accumulate [acc zero _ x (ipairs t)] "))
    (is= [:i :sum] (locals "(faccumulate [sum 0 i 1 n] (+ sum "))
    (is= [:i] (locals "(for [i 1 n] "))
    (is= [] (locals "(each [x (ipairs "))
    (is= [:x] (locals "(each [x (ipairs t) &until (= ")))

 :definitions
 #(do
    (is= [:g :x :y] (locals "(do (local x 1) (var (y) 2) (fn g [z] z) (fn [q] q) "))
    ;; A definition is not visible inside its own value.
    (is= [] (locals "(local x (+ x")))

 :case-patterns
 #(do
    (is= [:x] (locals "(case v [x] "))
    (is= [:x] (locals "(case v [x] (+ "))
    ;; Still in the pattern, and after an earlier clause.
    (is= [] (locals "(case v [x "))
    (is= [] (locals "(case v [x] x "))
    (is= [] (locals "(case v [x] (+ x 1) "))
    (is= [:y] (locals "(case v [x] x (where [y] (valid? y)) (+ "))
    (is= [:y] (locals "(case v (where [y] (valid? "))
    (is= [] (locals "(match v (= existing) (+ ")))

 :case-try-patterns
 #(do
    (is= [:x] (locals "(case-try v [x] (+ "))
    ;; Names from earlier steps stay bound, except in the catch clauses.
    (is= [:x :y] (locals "(match-try v [x] (f x) [y] (+ "))
    (is= [:err] (locals "(case-try v [x] (f x) (catch [err] (print ")))

 :position
 #(do
    (is= :foo (. (analyze "(foo 1 (bar) ") :head))
    (is= :foo (. (analyze "(foo 1 (bar) ") :call-head))
    (is= :import-macros (. (analyze "(import-macros {:a") :head))
    (is= nil (. (analyze "(import-macros {:a") :call-head))
    (is= :require (. (analyze "(pcall require :a") :previous))
    (is= :string (. (analyze "(f \"ab") :inside))
    (is= :ab (. (analyze "(f \"ab") :string))
    (is= :comment (. (analyze "(f ; ab") :inside))
    (is= nil (. (analyze "(f \"ab\"") :inside))
    (is= nil (. (analyze "(f ; ab\n") :inside)))

 :unbalanced
 #(is= [] (locals ")) ] foo "))

 :symbol-at
 #(do
    (is= :foo.bar (context.symbol-at "(foo.bar x)" 4))
    (is= :foo.bar (context.symbol-at "(foo.bar x)" 8))
    (is= :foo.bar (context.symbol-at "(foo.bar x)" 1))
    (is= nil (context.symbol-at "(foo  \"x\")" 5))
    (is= nil (context.symbol-at "(foo \"xy\")" 7)))}
