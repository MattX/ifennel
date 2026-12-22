(local fennel (require :fennel))
(local complete (require :ifennel.complete))
(local {: is= : is} (require :check))

(fn with-arglist [arglist]
  (let [f (fn [])]
    (fennel.metadata:set f :fnl/arglist arglist)
    f))

(fn run [input env ?fennel-completer]
  "Completions as [completion display help] triples, and the delete count."
  (let [(entries del) (complete.complete input ?fennel-completer env)]
    (values (icollect [_ e (ipairs entries)] [(. e 1) e.display e.help])
            del)))

(fn completions [input env ?fennel-completer]
  (icollect [_ [c] (ipairs (run input env ?fennel-completer))] c))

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
 #(is= [] (completions "(wor" {:word 1}))}
