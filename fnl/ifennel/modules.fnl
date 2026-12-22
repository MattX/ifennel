;; Finds the modules that a `require` or `import-macros` could load, by listing
;; the directories on the search paths.

(local fennel (require :fennel))

(fn search-paths [macros?]
  (if macros? [(or (. fennel :macro-path) "")]
      [(or fennel.path "") (or package.path "") (or package.cpath "")]))

(fn starts-with? [s prefix]
  (= prefix (s:sub 1 (length prefix))))

(fn ends-with? [s suffix]
  (and (< (length suffix) (length s))
       (= suffix (s:sub (- (length suffix))))))

(fn file-exists? [path]
  (case (io.open path :rb)
    f (do
        (f:close)
        true)))

(fn add-from-template [out template parent stem list-dir]
  "Add modules found through one path entry such as ./?.fnl. parent is what
precedes the last dot of the name being typed, with that dot; stem follows it."
  ;; Entries with several ? are rare, and are ignored.
  (case (template:match "^([^?]*)%?([^?]*)$")
    (before suffix)
    (let [(root file-prefix) (before:match "^(.-)([^/]*)$")
          ;; In ./lib?.so the file prefix only applies to the first segment.
          file-prefix (if (= parent "") file-prefix "")
          dir (if (= parent "") root
                  (.. before (parent:gsub "%." "/")))]
      (each [_ entry (ipairs (or (list-dir (if (= dir "") "." dir)) []))]
        (when (and (starts-with? entry (.. file-prefix stem))
                   (not (starts-with? entry ".")))
          (let [path (.. dir entry)
                name (entry:sub (+ 1 (length file-prefix)))]
            (if (= "/" (suffix:sub 1 1))
                (when (and (not (name:find "[.%s]"))
                           (file-exists? (.. path suffix)))
                  (tset out (.. parent name) true))
                (ends-with? name suffix)
                (let [name (name:sub 1 (- (+ 1 (length suffix))))]
                  (when (not (name:find "[.%s]"))
                    (tset out (.. parent name) true)))
                ;; A directory with modules directly inside: offer to go on.
                (not (name:find "[.%s]"))
                (when (accumulate [found false
                                   _ file (ipairs (or (list-dir path) []))
                                   &until found]
                        (ends-with? file suffix))
                  (tset out (.. parent name ".") true)))))))))

(fn find [prefix macros? list-dir]
  "Sorted names of modules starting with prefix. A name ending in a dot is a
directory holding more. list-dir returns the entries of a directory, or nil."
  (if (or (starts-with? prefix ".") (prefix:find ".." 1 true))
      []
      (let [found {}
            (parent stem) (prefix:match "^(.-)([^.]*)$")]
        (when list-dir
          (each [_ path (ipairs (search-paths macros?))]
            (each [template (path:gmatch "[^;]+")]
              (add-from-template found template parent stem list-dir))))
        (when (not macros?)
          (each [_ t (ipairs [package.loaded package.preload])]
            (each [name (pairs t)]
              (when (and (= :string (type name)) (starts-with? name prefix)
                         (not= name :_G))
                (tset found name true)))))
        (let [out (icollect [name (pairs found)] name)]
          (table.sort out)
          out))))

{: find}
