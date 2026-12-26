#include "../../include/wasmoffice.h"

#include "moonbit.h"

#include <limits.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#  ifndef WIN32_LEAN_AND_MEAN
#    define WIN32_LEAN_AND_MEAN
#  endif
#  include <windows.h>
#else
#  include <pthread.h>
#endif

/* MoonBit-exported entry points from capi.mbt.
 * RC contract (MoonBit 0.1.20261218 native backend):
 * - moonbit_bytes_t arguments are BORROWED by the callee; C must call
 *   moonbit_decref() on each argument after the call returns.
 * - moonbit_bytes_t return values are OWNED by C; C must call
 *   moonbit_decref() after copying out the bytes.
 */
extern int32_t wo_mbt_abi_version(void);
extern moonbit_bytes_t wo_mbt_sdk_version(void);
extern int32_t wo_mbt_ctx_new(int32_t format_code);
extern int32_t wo_mbt_ctx_close(int32_t id);
extern void wo_mbt_ctx_destroy(int32_t id);
extern int32_t wo_mbt_ctx_is_closed(int32_t id);
extern moonbit_bytes_t wo_mbt_ctx_add_font(
    int32_t id,
    moonbit_bytes_t font_bytes,
    moonbit_bytes_t identity_utf8);
extern void wo_mbt_stage_begin(void);
extern int32_t wo_mbt_stage_push(moonbit_bytes_t data);
extern void wo_mbt_stage_clear(void);
extern moonbit_bytes_t wo_mbt_ctx_call_staged(
    int32_t id,
    moonbit_bytes_t req_utf8);
extern moonbit_bytes_t wo_mbt_ctx_take_output(int32_t id, int32_t slot);

enum {
  WO_TAG_OK = 0,
  WO_TAG_INVALID_UTF8 = 1,
  WO_TAG_CLOSED = 2,
  WO_TAG_NOT_FOUND = 3
};

struct wasmoffice_context {
  int32_t handle_id;
  wasmoffice_format_t format;
  int32_t closed;
  char *last_err;
  size_t last_err_len;
};

#ifdef _WIN32
static INIT_ONCE g_init_once = INIT_ONCE_STATIC_INIT;
static SRWLOCK g_mbt_lock = SRWLOCK_INIT;
#define WO_LOCK() AcquireSRWLockExclusive(&g_mbt_lock)
#define WO_UNLOCK() ReleaseSRWLockExclusive(&g_mbt_lock)
#else
static pthread_once_t g_init_once = PTHREAD_ONCE_INIT;
static pthread_mutex_t g_mbt_lock = PTHREAD_MUTEX_INITIALIZER;
#define WO_LOCK() pthread_mutex_lock(&g_mbt_lock)
#define WO_UNLOCK() pthread_mutex_unlock(&g_mbt_lock)
#endif

static int g_initialized = 0;
static char g_sdk_version[64] = "0.0.5";

static void init_runtime(void) {
  moonbit_init();
  moonbit_bytes_t ver = wo_mbt_sdk_version();
  if (ver != NULL) {
    int32_t len = Moonbit_array_length(ver);
    if (len > 0 && (size_t)len < sizeof(g_sdk_version)) {
      memcpy(g_sdk_version, ver, (size_t)len);
      g_sdk_version[len] = '\0';
    }
    moonbit_decref(ver);
  }
  g_initialized = 1;
}

#ifdef _WIN32
static BOOL CALLBACK init_runtime_win32(
    PINIT_ONCE init_once,
    PVOID param,
    PVOID *context) {
  (void)init_once;
  (void)param;
  (void)context;
  init_runtime();
  return TRUE;
}

static void ensure_init(void) {
  (void)InitOnceExecuteOnce(&g_init_once, init_runtime_win32, NULL, NULL);
}
#else
static void ensure_init(void) {
  (void)pthread_once(&g_init_once, init_runtime);
}
#endif

static void clear_error(wasmoffice_context_t *ctx) {
  if (ctx->last_err != NULL) {
    free(ctx->last_err);
    ctx->last_err = NULL;
    ctx->last_err_len = 0;
  }
}

static void set_error_bytes(
    wasmoffice_context_t *ctx,
    const uint8_t *ptr,
    size_t len) {
  clear_error(ctx);
  if (len == 0 || ptr == NULL) {
    return;
  }
  char *copy = (char *)malloc(len + 1);
  if (copy == NULL) {
    return;
  }
  memcpy(copy, ptr, len);
  copy[len] = '\0';
  ctx->last_err = copy;
  ctx->last_err_len = len;
}

static void set_error_cstr(wasmoffice_context_t *ctx, const char *msg) {
  if (msg == NULL) {
    clear_error(ctx);
    return;
  }
  set_error_bytes(ctx, (const uint8_t *)msg, strlen(msg));
}

static moonbit_bytes_t make_mbt_bytes(const uint8_t *ptr, size_t len) {
  if (len > (size_t)INT32_MAX) {
    return NULL;
  }
  moonbit_bytes_t b = moonbit_make_bytes_raw((int32_t)len);
  if (b == NULL) {
    return NULL;
  }
  if (len > 0 && ptr != NULL) {
    memcpy(b, ptr, len);
  }
  return b;
}

static wasmoffice_status_t copy_to_owned(
    const uint8_t *ptr,
    size_t len,
    wasmoffice_owned_bytes_t *out) {
  out->data = NULL;
  out->len = 0;
  if (len == 0) {
    return WASMOFFICE_OK;
  }
  uint8_t *buf = (uint8_t *)malloc(len);
  if (buf == NULL) {
    return WASMOFFICE_ERR_INTERNAL;
  }
  memcpy(buf, ptr, len);
  out->data = buf;
  out->len = len;
  return WASMOFFICE_OK;
}

static wasmoffice_status_t unpack_tagged_result(
    wasmoffice_context_t *ctx,
    moonbit_bytes_t res,
    wasmoffice_owned_bytes_t *out_json) {
  if (res == NULL) {
    set_error_cstr(ctx, "MoonBit returned NULL response");
    return WASMOFFICE_ERR_INTERNAL;
  }
  int32_t total_len = Moonbit_array_length(res);
  if (total_len < 1) {
    set_error_cstr(ctx, "MoonBit returned empty tagged response");
    return WASMOFFICE_ERR_INTERNAL;
  }
  uint8_t tag = res[0];
  const uint8_t *payload = res + 1;
  size_t payload_len = (size_t)(total_len - 1);

  switch (tag) {
    case WO_TAG_OK: {
      wasmoffice_status_t st = copy_to_owned(payload, payload_len, out_json);
      if (st != WASMOFFICE_OK) {
        set_error_cstr(ctx, "Failed to allocate response buffer");
      }
      return st;
    }
    case WO_TAG_INVALID_UTF8:
      set_error_bytes(ctx, payload, payload_len);
      return WASMOFFICE_ERR_INVALID_UTF8;
    case WO_TAG_CLOSED:
      ctx->closed = 1;
      set_error_bytes(ctx, payload, payload_len);
      return WASMOFFICE_ERR_CLOSED_CONTEXT;
    case WO_TAG_NOT_FOUND:
      set_error_bytes(ctx, payload, payload_len);
      return WASMOFFICE_ERR_NOT_FOUND;
    default:
      set_error_cstr(ctx, "Unknown response tag from MoonBit runtime");
      return WASMOFFICE_ERR_INTERNAL;
  }
}

WASMOFFICE_API int32_t wasmoffice_abi_version(void) {
  ensure_init();
  WO_LOCK();
  int32_t version = wo_mbt_abi_version();
  WO_UNLOCK();
  return version;
}

WASMOFFICE_API const char *wasmoffice_sdk_version(void) {
  ensure_init();
  return g_sdk_version;
}

WASMOFFICE_API wasmoffice_status_t wasmoffice_init(void) {
  ensure_init();
  return g_initialized ? WASMOFFICE_OK : WASMOFFICE_ERR_NOT_INITIALIZED;
}

WASMOFFICE_API wasmoffice_status_t wasmoffice_context_new(
    wasmoffice_format_t format,
    wasmoffice_context_t **out_ctx) {
  if (out_ctx == NULL) {
    return WASMOFFICE_ERR_INVALID_ARG;
  }
  *out_ctx = NULL;
  if ((int32_t)format < (int32_t)WASMOFFICE_FORMAT_INSPECT ||
      (int32_t)format > (int32_t)WASMOFFICE_FORMAT_IMPORTER) {
    return WASMOFFICE_ERR_INVALID_ARG;
  }
  ensure_init();
  if (!g_initialized) {
    return WASMOFFICE_ERR_NOT_INITIALIZED;
  }
  wasmoffice_context_t *ctx = (wasmoffice_context_t *)calloc(1, sizeof(*ctx));
  if (ctx == NULL) {
    return WASMOFFICE_ERR_INTERNAL;
  }
  WO_LOCK();
  int32_t id = wo_mbt_ctx_new((int32_t)format);
  WO_UNLOCK();
  if (id <= 0) {
    free(ctx);
    return WASMOFFICE_ERR_INTERNAL;
  }
  ctx->handle_id = id;
  ctx->format = format;
  ctx->closed = 0;
  ctx->last_err = NULL;
  ctx->last_err_len = 0;
  *out_ctx = ctx;
  return WASMOFFICE_OK;
}

WASMOFFICE_API wasmoffice_status_t wasmoffice_context_close(wasmoffice_context_t *ctx) {
  if (ctx == NULL) {
    return WASMOFFICE_ERR_INVALID_ARG;
  }
  clear_error(ctx);
  if (ctx->closed) {
    return WASMOFFICE_OK;
  }
  WO_LOCK();
  int32_t rc = wo_mbt_ctx_close(ctx->handle_id);
  WO_UNLOCK();
  ctx->closed = 1;
  if (rc != 0) {
    set_error_cstr(ctx, "Context handle not found");
    return WASMOFFICE_ERR_NOT_FOUND;
  }
  return WASMOFFICE_OK;
}

WASMOFFICE_API void wasmoffice_context_free(wasmoffice_context_t *ctx) {
  if (ctx == NULL) {
    return;
  }
  if (ctx->handle_id > 0) {
    WO_LOCK();
    wo_mbt_ctx_destroy(ctx->handle_id);
    WO_UNLOCK();
    ctx->handle_id = 0;
  }
  clear_error(ctx);
  free(ctx);
}

WASMOFFICE_API int32_t wasmoffice_context_is_closed(const wasmoffice_context_t *ctx) {
  if (ctx == NULL || ctx->closed) {
    return 1;
  }
  return 0;
}

WASMOFFICE_API wasmoffice_status_t wasmoffice_add_font(
    wasmoffice_context_t *ctx,
    const uint8_t *font_ptr,
    size_t font_len,
    const uint8_t *id_ptr,
    size_t id_len,
    wasmoffice_owned_bytes_t *out_json) {
  if (out_json != NULL) {
    out_json->data = NULL;
    out_json->len = 0;
  }
  if (ctx == NULL || out_json == NULL) {
    return WASMOFFICE_ERR_INVALID_ARG;
  }
  clear_error(ctx);
  if (font_len > 0 && font_ptr == NULL) {
    set_error_cstr(ctx, "Font pointer is NULL with non-zero length");
    return WASMOFFICE_ERR_INVALID_ARG;
  }
  if (id_len > 0 && id_ptr == NULL) {
    set_error_cstr(ctx, "Font identity pointer is NULL with non-zero length");
    return WASMOFFICE_ERR_INVALID_ARG;
  }
  if (ctx->closed) {
    set_error_cstr(ctx, "Context is closed");
    return WASMOFFICE_ERR_CLOSED_CONTEXT;
  }
  if (font_len > WASMOFFICE_INPUT_BYTE_BUDGET ||
      id_len > WASMOFFICE_INPUT_BYTE_BUDGET) {
    set_error_cstr(ctx, "Font input exceeds byte budget");
    return WASMOFFICE_ERR_BUDGET_EXCEEDED;
  }
  WO_LOCK();
  moonbit_bytes_t font_b = make_mbt_bytes(font_ptr, font_len);
  if (font_b == NULL) {
    WO_UNLOCK();
    set_error_cstr(ctx, "Failed to allocate MoonBit font buffer");
    return WASMOFFICE_ERR_INTERNAL;
  }
  moonbit_bytes_t id_b = make_mbt_bytes(id_ptr, id_len);
  if (id_b == NULL) {
    moonbit_decref(font_b);
    WO_UNLOCK();
    set_error_cstr(ctx, "Failed to allocate MoonBit font identity buffer");
    return WASMOFFICE_ERR_INTERNAL;
  }
  moonbit_bytes_t res = wo_mbt_ctx_add_font(ctx->handle_id, font_b, id_b);
  moonbit_decref(font_b);
  moonbit_decref(id_b);
  wasmoffice_status_t status = unpack_tagged_result(ctx, res, out_json);
  if (res != NULL) {
    moonbit_decref(res);
  }
  WO_UNLOCK();
  return status;
}

WASMOFFICE_API wasmoffice_status_t wasmoffice_call(
    wasmoffice_context_t *ctx,
    const uint8_t *req_ptr,
    size_t req_len,
    const wasmoffice_slice_t *attachments,
    size_t attachment_count,
    wasmoffice_owned_bytes_t *out_json) {
  if (out_json != NULL) {
    out_json->data = NULL;
    out_json->len = 0;
  }
  if (ctx == NULL || out_json == NULL) {
    return WASMOFFICE_ERR_INVALID_ARG;
  }
  clear_error(ctx);
  if (req_len > 0 && req_ptr == NULL) {
    set_error_cstr(ctx, "Request pointer is NULL with non-zero length");
    return WASMOFFICE_ERR_INVALID_ARG;
  }
  if (attachment_count > 0 && attachments == NULL) {
    set_error_cstr(ctx, "Attachments pointer is NULL with non-zero count");
    return WASMOFFICE_ERR_INVALID_ARG;
  }
  if (ctx->closed) {
    set_error_cstr(ctx, "Context is closed");
    return WASMOFFICE_ERR_CLOSED_CONTEXT;
  }
  if (req_len > WASMOFFICE_INPUT_BYTE_BUDGET) {
    set_error_cstr(ctx, "Request JSON exceeds input byte budget");
    return WASMOFFICE_ERR_BUDGET_EXCEEDED;
  }
  size_t total = 0;
  for (size_t i = 0; i < attachment_count; ++i) {
    const uint8_t *aptr = attachments[i].ptr;
    size_t alen = attachments[i].len;
    if (alen > 0 && aptr == NULL) {
      set_error_cstr(ctx, "Attachment pointer is NULL with non-zero length");
      return WASMOFFICE_ERR_INVALID_ARG;
    }
    if (alen > WASMOFFICE_INPUT_BYTE_BUDGET - total) {
      set_error_cstr(ctx, "Cumulative attachment bytes exceed input budget");
      return WASMOFFICE_ERR_BUDGET_EXCEEDED;
    }
    total += alen;
  }

  WO_LOCK();
  wo_mbt_stage_begin();
  for (size_t i = 0; i < attachment_count; ++i) {
    moonbit_bytes_t ab = make_mbt_bytes(attachments[i].ptr, attachments[i].len);
    if (ab == NULL) {
      wo_mbt_stage_clear();
      WO_UNLOCK();
      set_error_cstr(ctx, "Failed to allocate MoonBit attachment buffer");
      return WASMOFFICE_ERR_INTERNAL;
    }
    int32_t rc = wo_mbt_stage_push(ab);
    moonbit_decref(ab);
    if (rc != 0) {
      wo_mbt_stage_clear();
      WO_UNLOCK();
      set_error_cstr(ctx, "Cumulative attachment bytes exceed input budget");
      return WASMOFFICE_ERR_BUDGET_EXCEEDED;
    }
  }
  moonbit_bytes_t req_b = make_mbt_bytes(req_ptr, req_len);
  if (req_b == NULL) {
    wo_mbt_stage_clear();
    WO_UNLOCK();
    set_error_cstr(ctx, "Failed to allocate MoonBit request buffer");
    return WASMOFFICE_ERR_INTERNAL;
  }
  moonbit_bytes_t res = wo_mbt_ctx_call_staged(ctx->handle_id, req_b);
  moonbit_decref(req_b);
  wasmoffice_status_t status = unpack_tagged_result(ctx, res, out_json);
  if (res != NULL) {
    moonbit_decref(res);
  }
  WO_UNLOCK();
  return status;
}

WASMOFFICE_API wasmoffice_status_t wasmoffice_take_output(
    wasmoffice_context_t *ctx,
    int32_t slot,
    wasmoffice_owned_bytes_t *out_bytes,
    int32_t *out_found) {
  if (out_bytes != NULL) {
    out_bytes->data = NULL;
    out_bytes->len = 0;
  }
  if (out_found != NULL) {
    *out_found = 0;
  }
  if (ctx == NULL || out_bytes == NULL || out_found == NULL) {
    return WASMOFFICE_ERR_INVALID_ARG;
  }
  clear_error(ctx);
  if (ctx->closed) {
    set_error_cstr(ctx, "Context is closed");
    return WASMOFFICE_ERR_CLOSED_CONTEXT;
  }
  if (slot < 0) {
    return WASMOFFICE_OK;
  }
  WO_LOCK();
  moonbit_bytes_t res = wo_mbt_ctx_take_output(ctx->handle_id, slot);
  if (res == NULL) {
    WO_UNLOCK();
    set_error_cstr(ctx, "MoonBit returned NULL output");
    return WASMOFFICE_ERR_INTERNAL;
  }
  int32_t total_len = Moonbit_array_length(res);
  if (total_len < 1) {
    moonbit_decref(res);
    WO_UNLOCK();
    set_error_cstr(ctx, "MoonBit returned empty output response");
    return WASMOFFICE_ERR_INTERNAL;
  }
  uint8_t tag = res[0];
  wasmoffice_status_t status = WASMOFFICE_OK;
  if (tag == 0) {
    *out_found = 0;
    out_bytes->data = NULL;
    out_bytes->len = 0;
  } else if (tag == 1) {
    size_t payload_len = (size_t)(total_len - 1);
    status = copy_to_owned(res + 1, payload_len, out_bytes);
    if (status == WASMOFFICE_OK) {
      *out_found = 1;
    } else {
      set_error_cstr(ctx, "Failed to allocate output buffer");
    }
  } else {
    set_error_cstr(ctx, "Unknown output tag from MoonBit runtime");
    status = WASMOFFICE_ERR_INTERNAL;
  }
  moonbit_decref(res);
  WO_UNLOCK();
  return status;
}

WASMOFFICE_API wasmoffice_status_t wasmoffice_last_error(
    const wasmoffice_context_t *ctx,
    const uint8_t **out_ptr,
    size_t *out_len) {
  if (ctx == NULL || out_ptr == NULL || out_len == NULL) {
    return WASMOFFICE_ERR_INVALID_ARG;
  }
  *out_ptr = (const uint8_t *)ctx->last_err;
  *out_len = ctx->last_err_len;
  return WASMOFFICE_OK;
}

WASMOFFICE_API void wasmoffice_bytes_free(wasmoffice_owned_bytes_t *bytes) {
  if (bytes == NULL) {
    return;
  }
  free(bytes->data);
  bytes->data = NULL;
  bytes->len = 0;
}
