;; Command-line handling, modelled on the `fennel` launcher so the same flags
;; and fennelrc work whether you start `fennel` or `ifennel`.

(local fennel (require :fennel))

;; Keep in step with lux.toml (a test checks).
(local version "0.1.0")

(local usage "Usage: ifennel [OPTION]...

Start an interactive Fennel REPL. These options work as they do for the fennel
command; its other options, such as those for compiling, are not supported:

  -l, --load FILE          : Load FILE before starting the REPL
  --add-package-path PATH  : Add PATH to package.path for finding Lua modules
  --add-package-cpath PATH : Add PATH to package.cpath for finding Lua modules
  --add-fennel-path PATH   : Add PATH to fennel.path for finding Fennel modules
  --add-macro-path PATH    : Add PATH to fennel.macro-path for macro modules
  --globals G1[,G2...]     : Allow these globals in addition to standard ones
  --globals-only G1[,G2]   : Same as above, but exclude standard ones
  --plugin FILE            : Activate the compiler plugin in FILE
  --keywords K1[,K2...]    : Treat these symbols as reserved Lua keywords
  --correlate              : Make Lua output line numbers try to match Fennel's
  --assert-as-repl         : Replace assert calls with assert-repl
  --lambda-as-fn           : Replace lambda function definitions with fn
  --to-be-closed           : Use to-be-closed vars in with-open (Lua 5.4+ only)
  --use-bit-lib            : Use LuaJIT's bit library instead of operators
  --metadata               : Enable function metadata (the REPL's default)
  --no-metadata            : Disable function metadata
  --no-compiler-sandbox    : Don't limit compiler environment to minimal sandbox
  --raw-errors             : Disable friendly compile error reporting
  --no-searcher            : Skip installing package.searchers entry
  --no-fennelrc            : Skip loading the init file
  --repl                   : Accepted for compatibility; has no effect

  -h, --help               : Display this text
  -v, --version            : Show version

Like fennel, ifennel loads $XDG_CONFIG_HOME/fennel/fennelrc, or else
~/.fennelrc, before the first prompt.")

;; Flags are parsed into a list of actions, which `apply` carries out in order.
;; Order matters: as with `fennel`, a --load file is compiled with only the
;; flags before it, and --globals allows the globals that exist at that point.

;; Flags that set one compiler option.
(local switches {:--correlate [:correlate true]
                 :--assert-as-repl [:assertAsRepl true]
                 :--lambda-as-fn [:lambdaAsFn true]
                 :--to-be-closed [:toBeClosed true]
                 :--use-bit-lib [:useBitLib true]
                 :--metadata [:useMetadata true]
                 :--no-metadata [:useMetadata false]
                 :--no-compiler-sandbox [:compiler-env _G]
                 :--raw-errors [:unfriendly true]})

;; Flags with an argument.
(local actions {:--add-package-path :package-path
                :--add-package-cpath :package-cpath
                :--add-fennel-path :fennel-path
                :--add-macro-path :macro-path
                :--globals :globals
                :--globals-only :globals-only
                :--keywords :keywords
                :-l :load
                :--load :load
                :--plugin :plugin})

(fn split [names]
  (icollect [name (names:gmatch "[^,]+")] name))

(fn allowed-globals [names ?standard]
  "Like the launcher's --globals: names, plus every current global unless
--globals-only. \"*\" turns the check off."
  (if (= names "*") false
      (let [out (split names)]
        (each [k (pairs (or ?standard {}))]
          (table.insert out k))
        out)))

(fn parse [args]
  "Parse command-line arguments without acting on them. Returns
{:actions :help? :version? :no-searcher? :no-fennelrc?}, or nil and an error
message."
  (let [result {:actions []}]
    (var i 1)
    (var err nil)
    (while (and (<= i (length args)) (not err))
      (let [flag (. args i)
            value (. args (+ i 1))]
        (if (. actions flag)
            (if (= nil value)
                (set err (.. flag " needs an argument"))
                (do
                  (set i (+ i 1))
                  (table.insert result.actions [(. actions flag) value])))
            (. switches flag)
            (table.insert result.actions [:option (. switches flag)])
            (or (= flag :-h) (= flag :--help)) (set result.help? true)
            (or (= flag :-v) (= flag :--version)) (set result.version? true)
            (= flag :--no-searcher) (set result.no-searcher? true)
            (= flag :--no-fennelrc) (set result.no-fennelrc? true)
            ;; Starting a REPL is all ifennel does.
            (= flag :--repl) nil
            (= "-" (flag:sub 1 1)) (set err (.. "unknown option: " flag))
            (set err (.. "unexpected argument: " flag)))
        (set i (+ i 1))))
    (if err (values nil err) result)))

(fn find-initfile [?getenv]
  "The init file the fennel launcher would load, or nil: the XDG one if it
exists, else ~/.fennelrc."
  (let [getenv (or ?getenv os.getenv)
        home (or (getenv :HOME) "/")
        config (or (getenv :XDG_CONFIG_HOME) (.. home "/.config"))]
    (accumulate [found nil _ path (ipairs [(.. config "/fennel/fennelrc")
                                           (.. home "/.fennelrc")])
                 &until found]
      (case (io.open path :rb)
        f (do
            (f:close)
            path)))))

(fn load-initfile [options]
  "Load the init file the way the launcher does: it gets the REPL options and
the fennel module as its arguments. An error is reported but does not stop
the REPL from starting."
  (case (find-initfile)
    path (case (xpcall #(fennel.dofile path options options fennel)
                       fennel.traceback)
           (false err) (io.stderr:write "Error loading " path ":\n"
                                        (tostring err) "\n"))))

(fn load-plugin [filename]
  (let [opts {:compiler-env _G :env :_COMPILER :useMetadata true}]
    (if (= ".lua" (filename:sub -4))
        (let [specials (require :fennel.specials)
              f (assert (io.open filename :rb))
              code (f:read :*a)]
          (f:close)
          ((fennel.load-code code
                             (specials.make-compiler-env nil (fennel.scope)
                                                         nil opts)
                             filename)))
        (fennel.dofile filename opts))))

(fn apply-action [options [kind value]]
  (case kind
    :option (let [[k v] value]
              (tset options k v))
    :keywords (each [_ k (ipairs (split value))]
                (tset options.keywords k true))
    :globals (set options.allowedGlobals (allowed-globals value _G))
    :globals-only (set options.allowedGlobals (allowed-globals value))
    :package-path (set package.path (.. value ";" package.path))
    :package-cpath (set package.cpath (.. value ";" package.cpath))
    :fennel-path (set fennel.path (.. value ";" fennel.path))
    :macro-path (tset fennel :macro-path (.. value ";" (. fennel :macro-path)))
    :plugin (table.insert options.plugins 1 (load-plugin value))
    :load (fennel.dofile value (collect [k v (pairs options)] k v))))

(fn apply [{: actions : no-searcher? : no-fennelrc?}]
  "Carry out parsed arguments: install the .fnl module searcher, carry out the
actions in the order given, and arrange for the init file to be loaded once
the REPL starts. Returns the options for the REPL. Errors (from a --load file,
say) are raised."
  (let [options {:keywords {} :plugins []}
        searcher-opts {}]
    (fn update-searcher []
      (each [k v (pairs options)]
        (tset searcher-opts k v))
      (set searcher-opts.useMetadata (not= false options.useMetadata)))
    (update-searcher)
    (when (not no-searcher?)
      (table.insert (or package.searchers package.loaders)
                    (fennel.make-searcher searcher-opts)))
    (each [_ action (ipairs actions)]
      (apply-action options action)
      (update-searcher))
    (when (not no-fennelrc?)
      (set options.fennelrc #(load-initfile options)))
    options))

{: version : usage : parse : apply : find-initfile}
