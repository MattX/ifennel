;; Assertions for the unit tests. Values are compared by their fennel.view,
;; which sorts table keys, so tables compare by content.

(local fennel (require :fennel))

(fn is= [expected actual ?msg]
  (let [e (fennel.view expected)
        a (fennel.view actual)]
    (when (not= e a)
      (error (.. (if ?msg (.. ?msg "\n") "") "expected: " e "\n  actual: " a)
             2))))

(fn is [x ?msg]
  (when (not x)
    (error (or ?msg "expected a truthy value") 2)))

{: is= : is}
