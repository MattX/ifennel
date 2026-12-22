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
#ifndef _WIN32
#include <dirent.h>
#include <sys/ioctl.h>
#include <unistd.h>
#endif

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
static int inspector_ref = LUA_NOREF;
static int inspector_text_ref = LUA_NOREF; /* keeps its last result alive */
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

/* Lua inspector: fn(input, pos) -> bbcode text to show above the prompt, or
 * nil. pos is the number of bytes before the cursor. */
static const char *inspector_cb(const char *input, long pos, void *arg) {
  (void)arg;
  lua_State *L = active_L;
  if (L == NULL || inspector_ref == LUA_NOREF) return NULL;
  int top = lua_gettop(L);
  lua_rawgeti(L, LUA_REGISTRYINDEX, inspector_ref);
  lua_pushstring(L, input);
  lua_pushinteger(L, (lua_Integer)pos);
  if (lua_pcall(L, 2, 1, 0) != LUA_OK) {
    stash_error(L);
    lua_settop(L, top);
    return NULL;
  }
  const char *text = NULL;
  if (lua_type(L, -1) == LUA_TSTRING) {
    text = lua_tostring(L, -1);
    luaL_unref(L, LUA_REGISTRYINDEX, inspector_text_ref);
    inspector_text_ref = luaL_ref(L, LUA_REGISTRYINDEX);
  }
  lua_settop(L, top);
  return text;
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

static int l_set_inspector(lua_State *L) {
  set_callback(L, &inspector_ref);
  ic_set_default_inspector(inspector_ref == LUA_NOREF ? NULL : inspector_cb, NULL);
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
 * error at the next Lua instruction. A second Ctrl-C before the next
 * evaluation (e.g. stuck in a C call, or in code that catches the error)
 * falls back to the default action and kills us.
 *
 * In PUC Lua each coroutine has its own hook, so sigint_L must be the one that
 * is running: track_coroutines wraps coroutine.resume and coroutine.wrap to
 * keep it up to date. (LuaJIT shares one hook between all coroutines.) */
static lua_State *volatile sigint_L = NULL;
static volatile sig_atomic_t sigint_pending = 0; /* hook armed, not yet run */
static lua_State *interrupted_L = NULL; /* where the last interrupt was raised;
                                           only compared, never dereferenced */
#define INTERRUPTED "interrupted!"

static void sigint_hook(lua_State *L, lua_Debug *ar) {
  (void)ar;
  lua_sethook(L, NULL, 0, 0);
  sigint_pending = 0;
  interrupted_L = L;
  lua_pushliteral(L, INTERRUPTED);
  lua_error(L);
}

static void arm_sigint_hook(lua_State *L) {
  if (L != NULL)
    lua_sethook(L, sigint_hook, LUA_MASKCALL | LUA_MASKRET | LUA_MASKCOUNT, 1);
}

static void sigint_handler(int sig) {
  signal(sig, SIG_DFL);
  sigint_pending = 1;
  arm_sigint_hook(sigint_L);
}

/* catch_sigint() re-arms the handler; call it before each evaluation. */
static int l_catch_sigint(lua_State *L) {
  sigint_L = L;
  sigint_pending = 0;
  interrupted_L = NULL;
  signal(SIGINT, sigint_handler);
  return 0;
}

/* Call the function below the nargs arguments on top of the stack, which will
 * resume co. Returns a lua_pcall status. */
static int call_tracked(lua_State *L, lua_State *co, int nargs) {
  lua_State *prev = sigint_L;
  sigint_L = co;
  int status = lua_pcall(L, nargs, LUA_MULTRET, 0);
  sigint_L = prev;
  if (sigint_pending) { /* co stopped before its hook ran: interrupt us */
    lua_sethook(co, NULL, 0, 0);
    arm_sigint_hook(prev);
  }
  return status;
}

/* Whether the value on top of the stack is an interrupt that ended co. */
static bool was_interrupted(lua_State *L, lua_State *co) {
  return interrupted_L == co && lua_type(L, -1) == LUA_TSTRING &&
         strcmp(lua_tostring(L, -1), INTERRUPTED) == 0;
}

/* coroutine.resume; upvalue: the original. An interrupt is raised again in the
 * resumer, rather than returned like other errors: otherwise Ctrl-C would only
 * end one coroutine of a scheduler, and not the evaluation. */
static int tracked_resume(lua_State *L) {
  lua_State *co = lua_tothread(L, 1);
  int nargs = lua_gettop(L);
  lua_pushvalue(L, lua_upvalueindex(1));
  lua_insert(L, 1);
  if (co == NULL) { /* let the original complain */
    lua_call(L, nargs, LUA_MULTRET);
    return lua_gettop(L);
  }
  lua_pushvalue(L, 2); /* keep co alive during the call */
  lua_insert(L, 1);
  if (call_tracked(L, co, nargs) != LUA_OK) return lua_error(L);
  if (lua_gettop(L) == 3 && !lua_toboolean(L, 2) && was_interrupted(L, co)) {
    interrupted_L = L;
    return lua_error(L);
  }
  return lua_gettop(L) - 1;
}

/* The function returned by coroutine.wrap; upvalues: the original function and
 * its coroutine. */
static int tracked_wrap_call(lua_State *L) {
  lua_State *co = lua_tothread(L, lua_upvalueindex(2));
  int nargs = lua_gettop(L);
  lua_pushvalue(L, lua_upvalueindex(1));
  lua_insert(L, 1);
  if (call_tracked(L, co, nargs) == LUA_OK) return lua_gettop(L);
  if (was_interrupted(L, co)) {
    interrupted_L = L;
  }
#if LUA_VERSION_NUM >= 504
  /* The original prefixes the position of its caller, but that is now us. */
  else if (lua_type(L, -1) == LUA_TSTRING) {
    luaL_where(L, 1);
    lua_insert(L, -2);
    lua_concat(L, 2);
  }
#endif
  return lua_error(L);
}

/* coroutine.wrap; upvalue: the original. */
static int tracked_wrap(lua_State *L) {
  int nargs = lua_gettop(L);
  lua_pushvalue(L, lua_upvalueindex(1));
  lua_insert(L, 1);
  lua_call(L, nargs, 1);
  /* The coroutine is the first upvalue in every Lua we support. If that ever
   * changes, only Ctrl-C inside wrapped coroutines is affected. */
  if (lua_getupvalue(L, -1, 1) == NULL) return 1;
  if (!lua_isthread(L, -1)) {
    lua_pop(L, 1);
    return 1;
  }
  lua_pushcclosure(L, tracked_wrap_call, 2);
  return 1;
}

/* track_coroutines(resume, wrap) -> versions of those functions through which
 * Ctrl-C reaches the running coroutine. */
static int l_track_coroutines(lua_State *L) {
  luaL_checktype(L, 1, LUA_TFUNCTION);
  luaL_checktype(L, 2, LUA_TFUNCTION);
  lua_settop(L, 2);
  lua_pushvalue(L, 1);
  lua_pushcclosure(L, tracked_resume, 1);
  lua_pushvalue(L, 2);
  lua_pushcclosure(L, tracked_wrap, 1);
  return 2;
}

/* columns() -> width of the terminal on stdout, or nil if there is none. */
static int l_columns(lua_State *L) {
#ifndef _WIN32
  struct winsize ws;
  if (ioctl(STDOUT_FILENO, TIOCGWINSZ, &ws) == 0 && ws.ws_col > 0) {
    lua_pushinteger(L, ws.ws_col);
    return 1;
  }
#endif
  lua_pushnil(L);
  return 1;
}

/* list_dir(path) -> array of entry names, or nil if it can't be listed. */
static int l_list_dir(lua_State *L) {
  const char *path = luaL_checkstring(L, 1);
#ifndef _WIN32
  DIR *dir = opendir(path);
  if (dir != NULL) {
    struct dirent *entry;
    int n = 0;
    lua_newtable(L);
    while ((entry = readdir(dir)) != NULL) {
      lua_pushstring(L, entry->d_name);
      lua_rawseti(L, -2, ++n);
    }
    closedir(dir);
    return 1;
  }
#else
  (void)path;
#endif
  lua_pushnil(L);
  return 1;
}

static const luaL_Reg funcs[] = {
    {"readline", l_readline},
    {"set_completer", l_set_completer},
    {"set_highlighter", l_set_highlighter},
    {"set_is_complete", l_set_is_complete},
    {"set_inspector", l_set_inspector},
    {"list_dir", l_list_dir},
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
    {"track_coroutines", l_track_coroutines},
    {"columns", l_columns},
    {NULL, NULL}};

int luaopen_ifennel_isocline(lua_State *L) {
  luaL_newlib(L, funcs);
  return 1;
}
