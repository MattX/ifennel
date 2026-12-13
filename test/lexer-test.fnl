(local lexer (require :ifennel.lexer))
(local {: is= : is} (require :check))

(fn tokens [s]
  "[kind text] for each token of s."
  (icollect [_ tok (ipairs (lexer.tokenize s))]
    [tok.kind (s:sub tok.start tok.stop)]))

{:complete-input
 #(each [_ s (ipairs ["" "   " "x" "(+ 1 2)" "(foo) ; ("
                     "\"a\\\"b\"" "(.. \"\\\\\")" "(let [s \"a;b\"] s)"
                     "(fn f [x]\n  (* x 2))"
                     ;; Too many closers: submitted so fennel reports it.
                     "x)"])]
    (is (not (lexer.incomplete? s)) (.. "should be complete: " s)))

 :incomplete-input
 #(each [_ s (ipairs ["(fn f [x]" "#(+ $1" "{:a 1" "\"abc" "\"abc\\\""
                     "(let [s \"a;b\"]" "(foo\n  ; )\n" "(print \"(\""])]
    (is (lexer.incomplete? s) (.. "should be incomplete: " s)))

 :token-kinds
 #(is= [[:delim "("] [:special :fn] [:symbol :f] [:delim "["] [:symbol :x]
        [:delim "]"] [:keyword ":kw"] [:number :1.5] [:string "\"s;\""]
        [:constant :nil] [:global :string.format] [:comment "; c"]
        [:delim ")"]]
       (tokens "(fn f [x] :kw 1.5 \"s;\" nil string.format ; c\n)"))

 :numbers
 #(each [_ n (ipairs [:1 :-3 :1.5e3 :0x1F :1_000 :.5])]
    (is= [[:number n]] (tokens n)))

 :quote-prefixes
 #(is= [[:quote "`"] [:delim "("] [:quote ","] [:symbol :x] [:delim ")"]]
       (tokens "`(,x)"))

 :highlight-triples
 #(is= [2 2 :fnl-special 5 2 :fnl-keyword] (lexer.highlight "(fn :k x)"))

 :colorize
 #(is= "{\027[35m:a\027[0m \027[36m1\027[0m}" (lexer.colorize "{:a 1}"))}
