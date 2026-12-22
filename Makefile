# Compile the Fennel sources to Lua. The generated lua/ tree is committed so
# the rock builds anywhere without needing Fennel at build time.
FENNEL ?= fennel
SRC := $(wildcard fnl/ifennel/*.fnl)
OUT := $(patsubst fnl/%.fnl,lua/%.lua,$(SRC))

all: $(OUT)

lua/%.lua: fnl/%.fnl
	@mkdir -p $(dir $@)
	$(FENNEL) --compile $< > $@.tmp && mv $@.tmp $@

# Tests run against plain `lua` builds, without lux, so CI can cover every
# Lua version. LUA picks the interpreter; LUA_CFLAGS must point at its headers.
# DEPS_LUA_PATH / DEPS_LUA_CPATH must provide fennel.lua; they default to the
# lux tree (`lx build` first).
LUA ?= lua
LUA_CFLAGS ?= $(shell pkg-config --cflags $(notdir $(LUA)) 2>/dev/null)
DEPS_LUA_PATH ?= $(shell lx path lua)
DEPS_LUA_CPATH ?= $(shell lx path c)
BUILD := build/$(notdir $(LUA))
ISOCLINE := $(BUILD)/ifennel/isocline.so
ifeq ($(shell uname -s),Darwin)
SHARED := -bundle -undefined dynamic_lookup
else
SHARED := -shared
endif
# Absolute, because the pty tests run ifennel from a temporary directory.
TEST_ENV = LUA_PATH="$(CURDIR)/lua/?.lua;$(CURDIR)/lua/?/init.lua;$(DEPS_LUA_PATH);;" \
	LUA_CPATH="$(CURDIR)/$(BUILD)/?.so;$(DEPS_LUA_CPATH);;"

# Same sources as [build.modules."ifennel.isocline"] in lux.toml;
# vendor/isocline/src/isocline.c includes the other isocline sources.
$(ISOCLINE): csrc/ifennel_isocline.c $(wildcard vendor/isocline/src/*) vendor/isocline/include/isocline.h
	@mkdir -p $(dir $@)
	$(CC) -O2 -fPIC $(SHARED) $(LUA_CFLAGS) -Ivendor/isocline/include \
		csrc/ifennel_isocline.c vendor/isocline/src/isocline.c -o $@

test: test-unit test-pty

test-unit: all
	$(TEST_ENV) $(LUA) test/run.lua

# Drives the REPL in a pseudo-terminal (keys in, screen text out).
test-pty: all $(ISOCLINE)
	$(TEST_ENV) IFENNEL_LUA="$(LUA)" python3 test/pty_test.py

# Fails if any lua/ file differs from what its fnl/ source compiles to, or has
# no source. The output depends on the Fennel version, so use the one CI pins.
check-generated:
	@status=0; \
	for src in $(SRC); do \
	  out=lua/$${src#fnl/}; out=$${out%.fnl}.lua; \
	  $(FENNEL) --compile $$src | cmp -s - $$out || \
	    { echo "$$out is out of date with $$src: run make"; status=1; }; \
	done; \
	for out in $$(find lua -name '*.lua'); do \
	  src=fnl/$${out#lua/}; src=$${src%.lua}.fnl; \
	  test -f $$src || { echo "$$out has no source $$src"; status=1; }; \
	done; \
	exit $$status

clean:
	rm -rf $(OUT) build

.PHONY: all clean run test test-unit test-pty check-generated

# `lx run` dies on Ctrl-C along with the REPL, so run plain lua with lux's paths.
run: all
	lx build
	LUA_PATH="$$(lx path lua);;" LUA_CPATH="$$(lx path c);;" exec lua bin/ifennel
