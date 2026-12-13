(local fennel (require :fennel))
(local cli (require :ifennel.cli))
(local {: is= : is} (require :check))

(fn getenv [vars]
  #(. vars $))

{:no-args
 #(is= {:options {:keywords {} :plugins []} :actions []} (cli.parse []))

 :switches
 #(is= {:correlate true :useMetadata false :unfriendly true :keywords {}
        :plugins []}
       (. (cli.parse [:--correlate :--no-metadata :--raw-errors]) :options))

 :actions-keep-their-order
 #(is= [[:fennel-path :a/?.fnl] [:load :x.fnl] [:plugin :p.fnl]
        [:package-path :b/?.lua] [:load :y.fnl]]
       (. (cli.parse [:--add-fennel-path :a/?.fnl :-l :x.fnl :--plugin :p.fnl
                      :--add-package-path :b/?.lua :--load :y.fnl])
          :actions))

 :keywords
 #(is= {:a true :b true}
       (. (cli.parse [:--keywords "a,b"]) :options :keywords))

 :globals
 #(let [only (cli.parse [:--globals-only "x,y"])
        extra (cli.parse [:--globals :zz])
        none (cli.parse [:--globals "*"])]
    (is= [:x :y] only.options.allowedGlobals)
    (is= :zz (. extra.options.allowedGlobals 1))
    (is (accumulate [found false _ g (ipairs extra.options.allowedGlobals)]
          (or found (= g :print)))
        "--globals keeps the standard globals")
    (is= false none.options.allowedGlobals))

 :flags
 #(let [parsed (cli.parse [:-h :--version :--no-searcher :--no-fennelrc
                           :--no-compiler-sandbox])]
    (is (and parsed.help? parsed.version? parsed.no-searcher?
             parsed.no-fennelrc?))
    (is (= _G (. parsed.options :compiler-env))))

 :errors
 #(do
    (is= [nil "--load needs an argument"] [(cli.parse [:--load])])
    (is= [nil "unknown option: --nope"] [(cli.parse [:--nope])])
    (is= [nil "unexpected argument: file.fnl"] [(cli.parse [:file.fnl])]))

 :initfile-prefers-xdg
 #(is= :test/fixtures/xdg/fennel/fennelrc
       (cli.find-initfile (getenv {:HOME :test/fixtures/home
                                   :XDG_CONFIG_HOME :test/fixtures/xdg})))

 :initfile-falls-back-to-home
 #(is= :test/fixtures/home/.fennelrc
       (cli.find-initfile (getenv {:HOME :test/fixtures/home})))

 :initfile-missing
 #(is= nil (cli.find-initfile (getenv {:HOME :test/fixtures/xdg})))

 :apply
 #(let [searchers (or package.searchers package.loaders)
        n (length searchers)
        old-path fennel.path
        parsed (cli.parse [:--add-fennel-path :X/?.fnl])
        options (cli.apply parsed)
        added (length searchers)
        new-path fennel.path]
    (set fennel.path old-path)
    (table.remove searchers)
    (is= (+ n 1) added "installs a searcher")
    (is= (.. "X/?.fnl;" old-path) new-path)
    (is= :function (type options.fennelrc)))

 :apply-without-searcher-or-fennelrc
 #(let [searchers (or package.searchers package.loaders)
        n (length searchers)
        options (cli.apply (cli.parse [:--no-searcher :--no-fennelrc]))]
    (is= n (length searchers))
    (is= nil options.fennelrc))

 :version-matches-lux-toml
 #(let [f (assert (io.open :lux.toml))
        toml (f:read :*a)]
    (f:close)
    (is= cli.version (toml:match "\nversion = \"([^\"]+)\"")))}
