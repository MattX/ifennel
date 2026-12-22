;; A small, forgiving Fennel tokenizer used for syntax highlighting (input and
;; output) and for deciding whether an input is a complete form.

(local fennel (require :fennel))

;; Characters that end a symbol (Fennel's own rules, roughly).
(local symbol-stop "[%s%(%)%[%]{}\"';,`@~]")

(local delim-depth {"(" 1 "[" 1 "{" 1 ")" -1 "]" -1 "}" -1})
(local prefixes {"'" true "`" true "," true})

;; One theme for both isocline styles (input) and raw ANSI (output), so the
;; two always agree. `ic` is isocline bbcode, `ansi` an SGR parameter list.
(local theme {:comment {:ic "ansi-gray" :ansi "90"}
              :string {:ic "ansi-green" :ansi "32"}
              :keyword {:ic "ansi-purple" :ansi "35"}
              :number {:ic "ansi-teal" :ansi "36"}
              :constant {:ic "ansi-teal" :ansi "36"}
              :special {:ic "b ansi-blue" :ansi "1;94"}
              :global {:ic "ansi-olive" :ansi "33"}
              :quote {:ic "ansi-purple" :ansi "35"}})

(local specials
       (collect [name info (pairs (fennel.syntax))]
         (when (or info.special? info.macro?)
           (values name true))))

(fn classify [tok]
  (if (and (= ":" (tok:sub 1 1)) (< 1 (length tok))) :keyword
      (or (= tok :true) (= tok :false) (= tok :nil)) :constant
      (and (tok:find "^[-+.%d]") (tonumber (pick-values 1 (tok:gsub "_" ""))))
      :number
      (. specials tok) :special
      (let [head (tok:match "^([^.:]+)")]
        (and head (not= nil (rawget _G head))))
      :global
      :symbol))

(fn scan-string [s i n]
  "Index of the closing quote of the string starting at i, or nil."
  (var j (+ i 1))
  (var close nil)
  (while (and (<= j n) (not close))
    (case (s:sub j j)
      "\\" (set j (+ j 2))
      "\"" (set close j)
      _ (set j (+ j 1))))
  close)

(fn tokenize [s]
  "Returns tokens ({:kind :start :stop}, inclusive byte offsets, and :open? for
an unterminated string) and whether the input is an incomplete form (open delimiters or an unterminated string)."
  (let [tokens []
        n (length s)]
    (var i 1)
    (var depth 0)
    (var open-string? false)
    (fn emit [kind start stop]
      (table.insert tokens {: kind : start : stop}))
    (while (<= i n)
      (let [c (s:sub i i)]
        (if (c:find "%s") (set i (+ i 1))
            (= c ";")
            (let [eol (or (s:find "\n" i true) (+ n 1))]
              (emit :comment i (- eol 1))
              (set i eol))
            (= c "\"")
            (case (scan-string s i n)
              close (do
                      (emit :string i close)
                      (set i (+ close 1)))
              nil (do
                    (table.insert tokens
                                  {:kind :string :start i :stop n :open? true})
                    (set open-string? true)
                    (set i (+ n 1))))
            (. delim-depth c)
            (do
              (set depth (+ depth (. delim-depth c)))
              (emit :delim i i)
              (set i (+ i 1)))
            (. prefixes c)
            (do
              (emit :quote i i)
              (set i (+ i 1)))
            (let [stop (- (or (s:find symbol-stop (+ i 1)) (+ n 1)) 1)]
              (emit (classify (s:sub i stop)) i stop)
              (set i (+ stop 1))))))
    (values tokens (or open-string? (< 0 depth)))))

(fn incomplete? [s]
  (select 2 (tokenize s)))

(fn highlight [s]
  "Flat {pos len style ...} triples, as the isocline binding expects."
  (let [out []]
    (each [_ tok (ipairs (tokenize s))]
      (when (. theme tok.kind)
        (table.insert out tok.start)
        (table.insert out (+ 1 (- tok.stop tok.start)))
        (table.insert out (.. "fnl-" tok.kind))))
    out))

(fn colorize [s]
  "Wrap the tokens of s in ANSI escape codes."
  (let [out []]
    (var pos 1)
    (each [_ tok (ipairs (tokenize s))]
      (case (. theme tok.kind)
        style (do
                (table.insert out (s:sub pos (- tok.start 1)))
                (table.insert out
                              (.. "\027[" style.ansi "m"
                                  (s:sub tok.start tok.stop) "\027[0m"))
                (set pos (+ tok.stop 1)))))
    (table.insert out (s:sub pos))
    (table.concat out)))

{: theme : tokenize : incomplete? : highlight : colorize}
