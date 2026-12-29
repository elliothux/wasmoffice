#include "erl_nif.h"
#include "wasmoffice.h"

#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#  ifndef WIN32_LEAN_AND_MEAN
#    define WIN32_LEAN_AND_MEAN
#  endif
#  include <windows.h>
typedef HMODULE wo_dl_handle_t;
static wo_dl_handle_t wo_dl_open(const char *path) { return LoadLibraryA(path); }
static void *wo_dl_sym(wo_dl_handle_t h, const char *sym) { return (void *)GetProcAddress(h, sym); }
#else
#  include <dlfcn.h>
typedef void *wo_dl_handle_t;
static wo_dl_handle_t wo_dl_open(const char *path) { return dlopen(path, RTLD_NOW | RTLD_LOCAL); }
static void *wo_dl_sym(wo_dl_handle_t h, const char *sym) { return dlsym(h, sym); }
#endif

typedef int32_t (*fn_abi_version_t)(void);
typedef const char *(*fn_sdk_version_t)(void);
typedef wasmoffice_status_t (*fn_init_t)(void);
typedef wasmoffice_status_t (*fn_context_new_t)(wasmoffice_format_t, wasmoffice_context_t **);
typedef wasmoffice_status_t (*fn_context_close_t)(wasmoffice_context_t *);
typedef void (*fn_context_free_t)(wasmoffice_context_t *);
typedef int32_t (*fn_context_is_closed_t)(const wasmoffice_context_t *);
typedef wasmoffice_status_t (*fn_add_font_t)(
    wasmoffice_context_t *, const uint8_t *, size_t, const uint8_t *, size_t, wasmoffice_owned_bytes_t *);
typedef wasmoffice_status_t (*fn_call_t)(
    wasmoffice_context_t *, const uint8_t *, size_t, const wasmoffice_slice_t *, size_t, wasmoffice_owned_bytes_t *);
typedef wasmoffice_status_t (*fn_take_output_t)(
    wasmoffice_context_t *, int32_t, wasmoffice_owned_bytes_t *, int32_t *);
typedef wasmoffice_status_t (*fn_last_error_t)(
    const wasmoffice_context_t *, const uint8_t **, size_t *);
typedef void (*fn_bytes_free_t)(wasmoffice_owned_bytes_t *);

typedef struct {
  wo_dl_handle_t handle;
  fn_abi_version_t abi_version;
  fn_sdk_version_t sdk_version;
  fn_init_t init;
  fn_context_new_t context_new;
  fn_context_close_t context_close;
  fn_context_free_t context_free;
  fn_context_is_closed_t context_is_closed;
  fn_add_font_t add_font;
  fn_call_t call;
  fn_take_output_t take_output;
  fn_last_error_t last_error;
  fn_bytes_free_t bytes_free;
} wo_api_t;

typedef struct {
  ErlNifMutex *mutex;
  wasmoffice_context_t *ctx;
} wo_ctx_resource_t;

static wo_api_t g_api;
static ErlNifResourceType *g_ctx_type = NULL;

static ERL_NIF_TERM make_atom(ErlNifEnv *env, const char *name) {
  return enif_make_atom(env, name);
}

static ERL_NIF_TERM make_binary_copy(ErlNifEnv *env, const uint8_t *ptr, size_t len) {
  ErlNifBinary bin;
  if (!enif_alloc_binary(len, &bin)) {
    return enif_make_tuple2(env, make_atom(env, "error"), make_atom(env, "enomem"));
  }
  if (len > 0 && ptr != NULL) {
    memcpy(bin.data, ptr, len);
  }
  return enif_make_binary(env, &bin);
}

static const char *status_atom(wasmoffice_status_t st) {
  switch (st) {
    case WASMOFFICE_ERR_INVALID_ARG: return "invalid_arg";
    case WASMOFFICE_ERR_INVALID_UTF8: return "invalid_utf8";
    case WASMOFFICE_ERR_BUDGET_EXCEEDED: return "budget_exceeded";
    case WASMOFFICE_ERR_CLOSED_CONTEXT: return "closed_session";
    case WASMOFFICE_ERR_NOT_FOUND: return "not_found";
    case WASMOFFICE_ERR_NOT_INITIALIZED: return "not_initialized";
    default: return "internal";
  }
}

/* Caller must hold res->mutex when ctx != NULL so last_error stays paired with the failing call. */
static ERL_NIF_TERM make_ctx_error_locked(ErlNifEnv *env, wasmoffice_context_t *ctx, wasmoffice_status_t st, const char *fallback) {
  const uint8_t *ptr = NULL;
  size_t len = 0;
  if (ctx != NULL && g_api.last_error(ctx, &ptr, &len) == WASMOFFICE_OK && ptr != NULL && len > 0) {
    return enif_make_tuple3(env, make_atom(env, "error"), make_atom(env, status_atom(st)), make_binary_copy(env, ptr, len));
  }
  return enif_make_tuple3(env, make_atom(env, "error"), make_atom(env, status_atom(st)),
      make_binary_copy(env, (const uint8_t *)fallback, strlen(fallback)));
}

static ERL_NIF_TERM make_closed_error(ErlNifEnv *env) {
  return enif_make_tuple3(env, make_atom(env, "error"), make_atom(env, "closed_session"),
      make_binary_copy(env, (const uint8_t *)"Context is closed", 17));
}

static void ctx_destructor(ErlNifEnv *env, void *obj) {
  (void)env;
  wo_ctx_resource_t *res = (wo_ctx_resource_t *)obj;
  ErlNifMutex *mu = res->mutex;
  wasmoffice_context_t *ctx = NULL;
  if (mu != NULL) {
    enif_mutex_lock(mu);
    ctx = res->ctx;
    res->ctx = NULL;
    enif_mutex_unlock(mu);
  } else {
    ctx = res->ctx;
    res->ctx = NULL;
  }
  if (ctx != NULL && g_api.context_free != NULL) {
    g_api.context_free(ctx);
  }
  if (mu != NULL) {
    res->mutex = NULL;
    enif_mutex_destroy(mu);
  }
}

static int load_api_symbols(wo_dl_handle_t h) {
  g_api.handle = h;
#define LOAD_SYM(field, sym) \
  g_api.field = (fn_##field##_t)wo_dl_sym(h, sym); \
  if (g_api.field == NULL) return -1;
  LOAD_SYM(abi_version, "wasmoffice_abi_version");
  LOAD_SYM(sdk_version, "wasmoffice_sdk_version");
  LOAD_SYM(init, "wasmoffice_init");
  LOAD_SYM(context_new, "wasmoffice_context_new");
  LOAD_SYM(context_close, "wasmoffice_context_close");
  LOAD_SYM(context_free, "wasmoffice_context_free");
  LOAD_SYM(context_is_closed, "wasmoffice_context_is_closed");
  LOAD_SYM(add_font, "wasmoffice_add_font");
  LOAD_SYM(call, "wasmoffice_call");
  LOAD_SYM(take_output, "wasmoffice_take_output");
  LOAD_SYM(last_error, "wasmoffice_last_error");
  LOAD_SYM(bytes_free, "wasmoffice_bytes_free");
#undef LOAD_SYM
  return 0;
}

static int on_load(ErlNifEnv *env, void **priv_data, ERL_NIF_TERM load_info) {
  (void)priv_data;
  g_ctx_type = enif_open_resource_type(
      env, NULL, "wasmoffice_context", ctx_destructor, ERL_NIF_RT_CREATE | ERL_NIF_RT_TAKEOVER, NULL);
  if (g_ctx_type == NULL) return -1;

  char path_buf[4096];
  size_t path_len = sizeof(path_buf);
  const char *env_lib = getenv("WASMOFFICE_NATIVE_LIB");
  wo_dl_handle_t h = NULL;
  if (env_lib != NULL && env_lib[0] != '\0') {
    h = wo_dl_open(env_lib);
  }
  if (h == NULL && enif_get_string(env, load_info, path_buf, (unsigned)path_len, ERL_NIF_LATIN1) > 0) {
    h = wo_dl_open(path_buf);
  }
  if (h == NULL) return -2;
  if (load_api_symbols(h) != 0) return -3;
  if (g_api.init() != WASMOFFICE_OK) return -4;
  return 0;
}

static ERL_NIF_TERM nif_abi_version(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[]) {
  (void)argc;
  (void)argv;
  return enif_make_int(env, g_api.abi_version());
}

static ERL_NIF_TERM nif_sdk_version(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[]) {
  (void)argc;
  (void)argv;
  const char *ver = g_api.sdk_version();
  if (ver == NULL) return make_atom(env, "undefined");
  return make_binary_copy(env, (const uint8_t *)ver, strlen(ver));
}

static ERL_NIF_TERM nif_context_new(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[]) {
  (void)argc;
  int32_t fmt = 0;
  if (!enif_get_int(env, argv[0], &fmt)) return enif_make_badarg(env);
  wasmoffice_context_t *ctx = NULL;
  wasmoffice_status_t st = g_api.context_new((wasmoffice_format_t)fmt, &ctx);
  if (st != WASMOFFICE_OK || ctx == NULL) {
    return make_ctx_error_locked(env, NULL, st, "wasmoffice_context_new failed");
  }
  wo_ctx_resource_t *res = enif_alloc_resource(g_ctx_type, sizeof(wo_ctx_resource_t));
  if (res == NULL) {
    g_api.context_free(ctx);
    return enif_make_tuple3(env, make_atom(env, "error"), make_atom(env, "internal"),
        make_binary_copy(env, (const uint8_t *)"Out of memory", 13));
  }
  res->ctx = NULL;
  res->mutex = enif_mutex_create("wasmoffice_ctx");
  if (res->mutex == NULL) {
    enif_release_resource(res);
    g_api.context_free(ctx);
    return enif_make_tuple3(env, make_atom(env, "error"), make_atom(env, "internal"),
        make_binary_copy(env, (const uint8_t *)"Failed to create context mutex", 30));
  }
  res->ctx = ctx;
  ERL_NIF_TERM term = enif_make_resource(env, res);
  enif_release_resource(res);
  return enif_make_tuple2(env, make_atom(env, "ok"), term);
}

static ERL_NIF_TERM nif_context_close(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[]) {
  (void)argc;
  wo_ctx_resource_t *res = NULL;
  if (!enif_get_resource(env, argv[0], g_ctx_type, (void **)&res)) return enif_make_badarg(env);
  if (res->mutex == NULL) return make_atom(env, "ok");
  enif_mutex_lock(res->mutex);
  if (res->ctx == NULL) {
    enif_mutex_unlock(res->mutex);
    return make_atom(env, "ok");
  }
  wasmoffice_status_t st = g_api.context_close(res->ctx);
  if (st != WASMOFFICE_OK) {
    ERL_NIF_TERM err = make_ctx_error_locked(env, res->ctx, st, "wasmoffice_context_close failed");
    enif_mutex_unlock(res->mutex);
    return err;
  }
  enif_mutex_unlock(res->mutex);
  return make_atom(env, "ok");
}

static ERL_NIF_TERM nif_context_is_closed(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[]) {
  (void)argc;
  wo_ctx_resource_t *res = NULL;
  if (!enif_get_resource(env, argv[0], g_ctx_type, (void **)&res)) return enif_make_badarg(env);
  if (res->mutex == NULL) return make_atom(env, "true");
  enif_mutex_lock(res->mutex);
  int closed = (res->ctx == NULL || g_api.context_is_closed(res->ctx) != 0);
  enif_mutex_unlock(res->mutex);
  return make_atom(env, closed ? "true" : "false");
}

static ERL_NIF_TERM nif_add_font(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[]) {
  (void)argc;
  wo_ctx_resource_t *res = NULL;
  ErlNifBinary font_bin, id_bin;
  if (!enif_get_resource(env, argv[0], g_ctx_type, (void **)&res) ||
      !enif_inspect_iolist_as_binary(env, argv[1], &font_bin) ||
      !enif_inspect_iolist_as_binary(env, argv[2], &id_bin)) {
    return enif_make_badarg(env);
  }
  if (res->mutex == NULL) return make_closed_error(env);
  wasmoffice_owned_bytes_t owned = {NULL, 0};
  enif_mutex_lock(res->mutex);
  if (res->ctx == NULL) {
    enif_mutex_unlock(res->mutex);
    return make_closed_error(env);
  }
  wasmoffice_status_t st = g_api.add_font(
      res->ctx,
      font_bin.size > 0 ? font_bin.data : NULL,
      font_bin.size,
      id_bin.size > 0 ? id_bin.data : NULL,
      id_bin.size,
      &owned);
  if (st != WASMOFFICE_OK) {
    ERL_NIF_TERM err = make_ctx_error_locked(env, res->ctx, st, "wasmoffice_add_font failed");
    enif_mutex_unlock(res->mutex);
    g_api.bytes_free(&owned);
    return err;
  }
  enif_mutex_unlock(res->mutex);
  ERL_NIF_TERM out = make_binary_copy(env, owned.data, owned.len);
  g_api.bytes_free(&owned);
  return enif_make_tuple2(env, make_atom(env, "ok"), out);
}

static ERL_NIF_TERM nif_call(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[]) {
  (void)argc;
  wo_ctx_resource_t *res = NULL;
  ErlNifBinary req_bin;
  unsigned att_count = 0;
  if (!enif_get_resource(env, argv[0], g_ctx_type, (void **)&res) ||
      !enif_inspect_iolist_as_binary(env, argv[1], &req_bin) ||
      !enif_get_list_length(env, argv[2], &att_count)) {
    return enif_make_badarg(env);
  }
  wasmoffice_slice_t *slices = NULL;
  ErlNifBinary *att_bins = NULL;
  if (att_count > 0) {
    slices = (wasmoffice_slice_t *)calloc(att_count, sizeof(wasmoffice_slice_t));
    att_bins = (ErlNifBinary *)calloc(att_count, sizeof(ErlNifBinary));
    if (slices == NULL || att_bins == NULL) {
      free(slices);
      free(att_bins);
      return enif_make_tuple3(env, make_atom(env, "error"), make_atom(env, "internal"),
          make_binary_copy(env, (const uint8_t *)"Out of memory", 13));
    }
    ERL_NIF_TERM list = argv[2];
    ERL_NIF_TERM head, tail;
    for (unsigned i = 0; i < att_count; ++i) {
      if (!enif_get_list_cell(env, list, &head, &tail) ||
          !enif_inspect_iolist_as_binary(env, head, &att_bins[i])) {
        free(slices);
        free(att_bins);
        return enif_make_badarg(env);
      }
      slices[i].ptr = att_bins[i].size > 0 ? att_bins[i].data : NULL;
      slices[i].len = att_bins[i].size;
      list = tail;
    }
  }
  if (res->mutex == NULL) {
    free(slices);
    free(att_bins);
    return make_closed_error(env);
  }
  wasmoffice_owned_bytes_t owned = {NULL, 0};
  enif_mutex_lock(res->mutex);
  if (res->ctx == NULL) {
    enif_mutex_unlock(res->mutex);
    free(slices);
    free(att_bins);
    return make_closed_error(env);
  }
  wasmoffice_status_t st = g_api.call(
      res->ctx, req_bin.size > 0 ? req_bin.data : NULL, req_bin.size, slices, att_count, &owned);
  if (st != WASMOFFICE_OK) {
    ERL_NIF_TERM err = make_ctx_error_locked(env, res->ctx, st, "wasmoffice_call failed");
    enif_mutex_unlock(res->mutex);
    free(slices);
    free(att_bins);
    g_api.bytes_free(&owned);
    return err;
  }
  enif_mutex_unlock(res->mutex);
  free(slices);
  free(att_bins);
  ERL_NIF_TERM out = make_binary_copy(env, owned.data, owned.len);
  g_api.bytes_free(&owned);
  return enif_make_tuple2(env, make_atom(env, "ok"), out);
}

static ERL_NIF_TERM nif_take_output(ErlNifEnv *env, int argc, const ERL_NIF_TERM argv[]) {
  (void)argc;
  wo_ctx_resource_t *res = NULL;
  int32_t slot = 0;
  if (!enif_get_resource(env, argv[0], g_ctx_type, (void **)&res) ||
      !enif_get_int(env, argv[1], &slot)) {
    return enif_make_badarg(env);
  }
  if (res->mutex == NULL) return make_closed_error(env);
  wasmoffice_owned_bytes_t owned = {NULL, 0};
  int32_t found = 0;
  enif_mutex_lock(res->mutex);
  if (res->ctx == NULL) {
    enif_mutex_unlock(res->mutex);
    return make_closed_error(env);
  }
  wasmoffice_status_t st = g_api.take_output(res->ctx, slot, &owned, &found);
  if (st != WASMOFFICE_OK) {
    ERL_NIF_TERM err = make_ctx_error_locked(env, res->ctx, st, "wasmoffice_take_output failed");
    enif_mutex_unlock(res->mutex);
    g_api.bytes_free(&owned);
    return err;
  }
  enif_mutex_unlock(res->mutex);
  if (!found) {
    g_api.bytes_free(&owned);
    return enif_make_tuple2(env, make_atom(env, "ok"), make_atom(env, "nil"));
  }
  ERL_NIF_TERM out = make_binary_copy(env, owned.data, owned.len);
  g_api.bytes_free(&owned);
  return enif_make_tuple2(env, make_atom(env, "ok"), out);
}

static ErlNifFunc nif_funcs[] = {
  {"abi_version", 0, nif_abi_version, 0},
  {"sdk_version", 0, nif_sdk_version, 0},
  {"context_new", 1, nif_context_new, ERL_NIF_DIRTY_JOB_CPU_BOUND},
  {"context_close", 1, nif_context_close, ERL_NIF_DIRTY_JOB_CPU_BOUND},
  {"context_is_closed", 1, nif_context_is_closed, ERL_NIF_DIRTY_JOB_CPU_BOUND},
  {"add_font", 3, nif_add_font, ERL_NIF_DIRTY_JOB_CPU_BOUND},
  {"call", 3, nif_call, ERL_NIF_DIRTY_JOB_CPU_BOUND},
  {"take_output", 2, nif_take_output, ERL_NIF_DIRTY_JOB_CPU_BOUND},
};

ERL_NIF_INIT(Elixir.WasmOffice.Native, nif_funcs, on_load, NULL, NULL, NULL)
