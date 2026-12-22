;; Runs each suite's tests (a table of name -> function) in name order and
;; exits non-zero if any fail.

(local suites [:lexer-test :context-test :complete-test :cli-test])

(var passed 0)
(local failed [])

(each [_ suite (ipairs suites)]
  (let [tests (require suite)
        names (icollect [name (pairs tests)] name)]
    (table.sort names)
    (each [_ name (ipairs names)]
      (case (xpcall (. tests name) #(tostring $))
        true (set passed (+ passed 1))
        (_ err) (table.insert failed (.. suite " " name ":\n  " err))))))

(each [_ failure (ipairs failed)]
  (print (.. "FAIL " failure)))
(print (: "%d passed, %d failed (%s)" :format passed (length failed)
         (case (. _G :jit) jit jit.version _ _VERSION)))
(os.exit (if (next failed) 1 0))
