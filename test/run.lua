-- Unit test entry point: `make test-unit`, or run from the repo root with
-- fennel.lua and the modules under lua/ on LUA_PATH. Tests run against the
-- compiled lua/ modules, which are what the rock ships.
local fennel = require("fennel")
fennel.path = "./test/?.fnl;" .. fennel.path
table.insert(package.searchers or package.loaders, fennel.searcher)
fennel.dofile("test/runner.fnl")
