# Compile the Fennel sources to Lua. The generated lua/ tree is committed so
# the rock builds anywhere without needing Fennel at build time.
FENNEL ?= fennel
SRC := $(wildcard fnl/ifennel/*.fnl)
OUT := $(patsubst fnl/%.fnl,lua/%.lua,$(SRC))

all: $(OUT)

lua/%.lua: fnl/%.fnl
	@mkdir -p $(dir $@)
	$(FENNEL) --compile $< > $@.tmp && mv $@.tmp $@

clean:
	rm -f $(OUT)

.PHONY: all clean run

# `lx run` dies on Ctrl-C along with the REPL, so run plain lua with lux's paths.
run: all
	lx build
	LUA_PATH="$$(lx path lua);;" LUA_CPATH="$$(lx path c);;" exec lua bin/ifennel

