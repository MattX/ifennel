/*
 * Lua binding for isocline (https://github.com/daanx/isocline).
 *
 * Exposes just enough for a REPL: readline, history, styles, and
 * completion/highlighting callbacks implemented in Lua. Also installs an
 * optional SIGINT handler (same trick as lua.c) so Ctrl-C interrupts a
 * running evaluation instead of killing the process.
 *
 * Builds against Lua 5.1-5.5 and LuaJIT.
 */
#include <signal.h>
#include <stdbool.h>
#include <string.h>

#include "lua.h"
#include "lauxlib.h"
#include "isocline.h"

#if LUA_VERSION_NUM < 502
#ifndef luaL_newlib /* LuaJIT 2.1 has it */
#define luaL_newlib(L, l) (lua_newtable(L), luaL_register(L, NULL, l))
#endif
#define lua_rawlen lua_objlen
#endif
#ifndef LUA_OK
#define LUA_OK 0
#endif

/* Callbacks run during ic_readline, on whichever Lua thread called it. */
static lua_State *active_L = NULL;
static int completer_ref = LUA_NOREF;
static int highlighter_ref = LUA_NOREF;
static int is_complete_ref = LUA_NOREF;
static int last_error_ref = LUA_NOREF;

/* Keep the most recent callback error so it can be inspected from Lua:
 * there is no sane way to surface it while the line editor owns the screen. */
static void stash_error(lua_State *L) {
  luaL_unref(L, LUA_REGISTRYINDEX, last_error_ref);
  last_error_ref = luaL_ref(L, LUA_REGISTRYINDEX); /* pops the message */
}

static void set_callback(lua_State *L, int *ref) {
  if (!lua_isnoneornil(L, 1)) luaL_checktype(L, 1, LUA_TFUNCTION);
  luaL_unref(L, LUA_REGISTRYINDEX, *ref);
  *ref = LUA_NOREF;
  if (!lua_isnoneornil(L, 1)) {
    lua_pushvalue(L, 1);
    *ref = luaL_ref(L, LUA_REGISTRYINDEX);
  }
}

/* Lua completer: fn(input_before_cursor) -> entries, delete_before
 * where each entry is a string or {completion, display=..., help=...}. */
static void completer_cb(ic_completion_env_t *cenv, const char *prefix) {
  lua_State *L = active_L;
  if (L == NULL || completer_ref == LUA_NOREF) return;
  int top = lua_gettop(L);
  lua_rawgeti(L, LUA_REGISTRYINDEX, completer_ref);
  lua_pushstring(L, prefix);
  if (lua_pcall(L, 1, 2, 0) != LUA_OK) {
    stash_error(L);
    lua_settop(L, top);
    return;
  }
  long del = (long)lua_tointeger(L, -1);
  lua_pop(L, 1);
  if (lua_istable(L, -1)) {
    int n = (int)lua_rawlen(L, -1);
    for (int i = 1; i <= n; i++) {
      lua_rawgeti(L, -1, i);
      const char *text = NULL, *display = NULL, *help = NULL;
      if (lua_type(L, -1) == LUA_TSTRING) {
        text = lua_tostring(L, -1);
      } else if (lua_istable(L, -1)) {
        lua_rawgeti(L, -1, 1);
        lua_getfield(L, -2, "display");
        lua_getfield(L, -3, "help");
        text = lua_tostring(L, -3);
        display = lua_tostring(L, -2);
        help = lua_tostring(L, -1);
      }
      bool more = text == NULL || ic_add_completion_prim(cenv, text, display, help, del, 0);
      lua_settop(L, top + 1);
      if (!more) break;
    }
  }
  lua_settop(L, top);
}

/* Lua highlighter: fn(input) -> {pos1, len1, style1, pos2, len2, style2, ...}
 * with 1-based byte positions. */
static void highlighter_cb(ic_highlight_env_t *henv, const char *input, void *arg) {
  (void)arg;
  lua_State *L = active_L;
  if (L == NULL || highlighter_ref == LUA_NOREF) return;
  int top = lua_gettop(L);
  lua_rawgeti(L, LUA_REGISTRYINDEX, highlighter_ref);
  lua_pushstring(L, input);
  if (lua_pcall(L, 1, 1, 0) != LUA_OK) {
    stash_error(L);
    lua_settop(L, top);
    return;
  }
  if (lua_istable(L, -1)) {
    int n = (int)lua_rawlen(L, -1);
    for (int i = 1; i + 2 <= n; i += 3) {
      lua_rawgeti(L, -1, i);
      lua_rawgeti(L, -2, i + 1);
      lua_rawgeti(L, -3, i + 2);
      const char *style = lua_tostring(L, -1);
      if (style != NULL)
        ic_highlight(henv, (long)lua_tointeger(L, -3) - 1, (long)lua_tointeger(L, -2), style);
      lua_pop(L, 3);
    }
  }
  lua_settop(L, top);
}

/* Lua completeness check: fn(input) -> truthy if Enter should submit.
 * On error we submit, so a broken check can never trap the user. */
static bool is_complete_cb(const char *input, void *arg) {
  (void)arg;
  lua_State *L = active_L;
  if (L == NULL || is_complete_ref == LUA_NOREF) return true;
  int top = lua_gettop(L);
  lua_rawgeti(L, LUA_REGISTRYINDEX, is_complete_ref);
  lua_pushstring(L, input);
  if (lua_pcall(L, 1, 1, 0) != LUA_OK) {
    stash_error(L);
    lua_settop(L, top);
    return true;
  }
  bool complete = lua_toboolean(L, -1);
  lua_settop(L, top);
  return complete;
}

/* readline([prompt]) -> string, or nil on Ctrl-D/EOF.
 * Ctrl-C returns "" (isocline clears the input). */
static int l_readline(lua_State *L) {
  const char *prompt = luaL_optstring(L, 1, NULL);
  lua_State *prev = active_L;
  active_L = L;
  char *line = ic_readline(prompt);
  active_L = prev;
  if (line == NULL) {
    lua_pushnil(L);
  } else {
    lua_pushstring(L, line);
    ic_free(line);
  }
  return 1;
}

static int l_set_completer(lua_State *L) {
  set_callback(L, &completer_ref);
  ic_set_default_completer(completer_ref == LUA_NOREF ? NULL : completer_cb, NULL);
  return 0;
}

static int l_set_highlighter(lua_State *L) {
  set_callback(L, &highlighter_ref);
  ic_set_default_highlighter(highlighter_ref == LUA_NOREF ? NULL : highlighter_cb, NULL);
  return 0;
}

static int l_set_is_complete(lua_State *L) {
  set_callback(L, &is_complete_ref);
  ic_set_default_is_complete(is_complete_ref == LUA_NOREF ? NULL : is_complete_cb, NULL);
  return 0;
}

/* set_multiline_eol([char]): line-continuation character; nil/"" disables. */
static int l_set_multiline_eol(lua_State *L) {
  const char *eol = luaL_optstring(L, 1, "");
  ic_set_multiline_eol(eol[0]);
  return 0;
}

static int l_last_error(lua_State *L) {
  if (last_error_ref == LUA_NOREF) lua_pushnil(L);
  else lua_rawgeti(L, LUA_REGISTRYINDEX, last_error_ref);
  return 1;
}

static int l_set_prompt_marker(lua_State *L) {
  ic_set_prompt_marker(luaL_optstring(L, 1, NULL), luaL_optstring(L, 2, NULL));
  return 0;
}

static int l_set_history(lua_State *L) {
  ic_set_history(luaL_optstring(L, 1, NULL), (long)luaL_optinteger(L, 2, -1));
  return 0;
}

static int l_history_add(lua_State *L) {
  ic_history_add(luaL_checkstring(L, 1));
  return 0;
}

static int l_history_remove_last(lua_State *L) {
  (void)L;
  ic_history_remove_last();
  return 0;
}

static int l_style_def(lua_State *L) {
  ic_style_def(luaL_checkstring(L, 1), luaL_checkstring(L, 2));
  return 0;
}

static int l_print(lua_State *L) {
  ic_print(luaL_checkstring(L, 1));
  return 0;
}

static int l_println(lua_State *L) {
  ic_println(luaL_checkstring(L, 1));
  return 0;
}

static int l_set_hint_delay(lua_State *L) {
  lua_pushinteger(L, (lua_Integer)ic_set_hint_delay((long)luaL_checkinteger(L, 1)));
  return 1;
}

static int l_set_matching_braces(lua_State *L) {
  ic_set_matching_braces(luaL_optstring(L, 1, NULL));
  return 0;
}

static int l_set_insertion_braces(lua_State *L) {
  ic_set_insertion_braces(luaL_optstring(L, 1, NULL));
  return 0;
}

/* enable(option, bool) -> previous value */
static int l_enable(lua_State *L) {
  static const char *const names[] = {
      "multiline", "beep", "color", "history_duplicates", "auto_tab",
      "completion_preview", "multiline_indent", "inline_help", "hint",
      "highlight", "brace_matching", "brace_insertion", NULL};
  static bool (*const fns[])(bool) = {
      ic_enable_multiline, ic_enable_beep, ic_enable_color,
      ic_enable_history_duplicates, ic_enable_auto_tab,
      ic_enable_completion_preview, ic_enable_multiline_indent,
      ic_enable_inline_help, ic_enable_hint, ic_enable_highlight,
      ic_enable_brace_matching, ic_enable_brace_insertion};
  int opt = luaL_checkoption(L, 1, NULL, names);
  lua_pushboolean(L, fns[opt](lua_toboolean(L, 2)));
  return 1;
}

/* SIGINT handling, as in lua.c: the handler arms a hook that raises an
 * error at the next Lua instruction. A second Ctrl-C before the hook runs
 * (e.g. stuck in a C call) falls back to the default action and kills us. */
static lua_State *sigint_L = NULL;

static void sigint_hook(lua_State *L, lua_Debug *ar) {
  (void)ar;
  lua_sethook(L, NULL, 0, 0);
  lua_pushliteral(L, "interrupted!");
  lua_error(L);
}

static void sigint_handler(int sig) {
  signal(sig, SIG_DFL);
  if (sigint_L != NULL)
    lua_sethook(sigint_L, sigint_hook, LUA_MASKCALL | LUA_MASKRET | LUA_MASKCOUNT, 1);
}

/* catch_sigint() re-arms the handler; call it before each evaluation. */
static int l_catch_sigint(lua_State *L) {
  sigint_L = L;
  signal(SIGINT, sigint_handler);
  return 0;
}

static const luaL_Reg funcs[] = {
    {"readline", l_readline},
    {"set_completer", l_set_completer},
    {"set_highlighter", l_set_highlighter},
    {"set_is_complete", l_set_is_complete},
    {"set_multiline_eol", l_set_multiline_eol},
    {"last_error", l_last_error},
    {"set_prompt_marker", l_set_prompt_marker},
    {"set_history", l_set_history},
    {"history_add", l_history_add},
    {"history_remove_last", l_history_remove_last},
    {"style_def", l_style_def},
    {"print", l_print},
    {"println", l_println},
    {"set_hint_delay", l_set_hint_delay},
    {"set_matching_braces", l_set_matching_braces},
    {"set_insertion_braces", l_set_insertion_braces},
    {"enable", l_enable},
    {"catch_sigint", l_catch_sigint},
    {NULL, NULL}};

int luaopen_ifennel_isocline(lua_State *L) {
  luaL_newlib(L, funcs);
  return 1;
}
