;; Makes sense of a form that is still being typed: where the end of the input
;; sits, which call encloses it, and which names are bound there.

(local lexer (require :ifennel.lexer))

(fn names [& xs]
  (collect [_ x (ipairs xs)] x true))

;; Forms whose first vector binds names, by how that vector is laid out.
(local vector-binders {:let :pairs
                       :with-open :pairs
                       :for :first
                       :fcollect :first
                       :each :iterator
                       :collect :iterator
                       :icollect :iterator
                       :accumulate :accumulator
                       :faccumulate :faccumulator})

(local functions (names :fn :lambda "λ" :macro))
(local definitions (names :local :var :global))

;; Forms with pattern and body pairs, by the position of the first pattern.
(local matchers {:case 3 :match 3 :case-try 3 :match-try 3 :catch 2})
;; Those where names stay bound in the clauses that follow.
(local chained-matchers (names :case-try :match-try))

;; Symbols that bind nothing when they appear in a pattern.
(local not-names (names "_" ":" "&" "&as" "..." "." "=" :where :or "&until"
                        "&into"))

(local name-kinds (names :symbol :global :special))

(fn parse [input tokens]
  "Nest tokens into {:open :children :closed?} nodes and token leaves. Returns the nodes
still open at the end of the input, outermost first; the first is the root."
  (let [stack [{:open "" :children []}]]
    (each [i tok (ipairs tokens)]
      (let [text (input:sub tok.start tok.stop)
            top (. stack (length stack))
            after (. tokens (+ i 1))]
        (if (= tok.kind :delim)
            (if (text:find "[%(%[{]")
                (let [node {:open text :children []}]
                  (table.insert top.children node)
                  (table.insert stack node))
                (< 1 (length stack))
                (tset (table.remove stack) :closed? true))
            ;; Prefixes are not forms of their own. # is lexed as a symbol.
            (or (= tok.kind :comment) (= tok.kind :quote)
                (and (= text "#") after (= after.start (+ tok.stop 1))))
            nil
            (table.insert top.children {: text :kind tok.kind}))))
    stack))

(fn head [node]
  "The symbol that a list starts with, if any."
  (when (= node.open "(")
    (case (. node.children 1)
      {: text} text)))

(fn add-names [out node]
  "Add the names that a binding pattern binds to the set out."
  (if (not node) nil
      (= :where (head node)) (add-names out (. node.children 2))
      (= "=" (head node)) nil
      node.children (each [_ child (ipairs node.children)]
                      (add-names out child))
      (and (. name-kinds node.kind) (not (. not-names node.text))
           (not (node.text:find "[.:]")))
      (tset out node.text true)))

(fn add-iterator-names [out children start]
  "Names in [k v (iterator)], which end where the iterator starts."
  (var i start)
  (while (let [child (. children i)]
           (and child (not= child.open "(")))
    (add-names out (. children i))
    (set i (+ i 1))))

(fn add-vector-names [out layout {: children : closed?}]
  "Add the names bound by the first vector of a form, which may still be open."
  (if (= layout :pairs)
      (for [i 1 (length children) 2]
        ;; A name is not visible in its own value.
        (let [value (. children (+ i 1))]
          (when (or closed? (and value (or value.text value.closed?)))
            (add-names out (. children i)))))
      ;; Loop variables are visible in the body, and in &until clauses.
      (or closed? (accumulate [found false _ {: text} (ipairs children)
                               &until found]
                    (= text "&until")))
      (case layout
        :first (add-names out (. children 1))
        :iterator (add-iterator-names out children 1)
        :accumulator (do
                       (add-names out (. children 1))
                       (add-iterator-names out children 3))
        :faccumulator (do
                        (add-names out (. children 1))
                        (add-names out (. children 3))))))

(fn add-scope-names [out node]
  "Add the names that an open node binds for code at its end."
  (let [{: children} node
        name (head node)
        second (. children 2)]
    (if (. vector-binders name)
        (when (and second (= second.open "["))
          (add-vector-names out (. vector-binders name) second))
        (. functions name)
        (do
          (when (and second second.text)
            (add-names out second))
          (let [args (if (and second second.text) (. children 3) second)]
            (when (and args (= args.open "["))
              (add-names out args))))
        (= name :where)
        (when (and second (or second.text second.closed?))
          (add-names out second))
        ;; (case value pattern body ...): bind the pattern once closed, both
        ;; directly before the body and while typing inside the body form.
        (. matchers name)
        (let [first (. matchers name)
              n (length children)
              last (. children n)
              open? (and last last.children (not last.closed?))
              pattern (if open? (- n 1) n)]
          (when (and (<= first pattern) (= 0 (% (- pattern first) 2)))
            (for [i (if (. chained-matchers name) first pattern) pattern 2]
              (add-names out (. children i)))))))
  ;; Definitions earlier in the same body.
  (each [_ child (ipairs node.children)]
    (when child.closed?
      (let [name (head child)
            target (. child.children 2)]
        (when (or (. definitions name)
                  (and (. functions name) target target.text))
          (add-names out target))))))

(fn analyze [input word]
  "Describe the end of input, where word is being typed:
  :inside   :string or :comment, if the end is in one
  :string   the text of that string so far
  :head     the symbol starting the innermost enclosing list
  :call-head  the same, but only when word is directly in that list, and not
              in a table or vector inside it
  :previous the text of the form before word, if it is a symbol or literal
  :locals   set of the names bound at this point by the input itself"
  (let [tokens (lexer.tokenize input)
        last (. tokens (length tokens))
        inside (when (and last (= last.stop (length input)))
                 (if (= last.kind :comment) :comment
                     last.open? :string))
        string (when (= inside :string)
                 (input:sub (+ last.start 1)))]
    ;; What is being typed is not part of its own context.
    (when (or inside (and last (not= word "") (= last.stop (length input))))
      (table.remove tokens))
    (let [stack (parse input tokens)
          locals {}]
      (var call nil)
      (each [_ node (ipairs stack)]
        (add-scope-names locals node)
        (when (= node.open "(")
          (set call node)))
      (let [top (. stack (length stack))
            {: children} top
            previous (. children (length children))]
        {: inside
         : string
         :head (when call (head call))
         :call-head (when (= top.open "(") (head top))
         :previous (when previous previous.text)
         : locals}))))

(fn symbol-at [input pos]
  "The symbol touching the cursor, which is after the first pos bytes."
  (accumulate [found nil _ tok (ipairs (lexer.tokenize input)) &until found]
    (when (and (. name-kinds tok.kind)
               (<= tok.start (+ pos 1)) (<= pos tok.stop))
      (input:sub tok.start tok.stop))))

{: analyze : symbol-at}
