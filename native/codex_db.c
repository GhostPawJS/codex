/* SQLite bindings and vector kernels. Handles are passed to OCaml as odd immediates. */
/* For SQLite, whose own definition comes too late after other headers. */
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif

#include <math.h>
#include <string.h>

#include <caml/alloc.h>
#include <caml/callback.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/signals.h>

/* All of SQLite is private to this file, so that a program may link another one as well. */
#define SQLITE_API static
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wall"
#include "sqlite3.c"
#pragma GCC diagnostic pop

#define DB(v) ((sqlite3 *)((v) & ~(value)1))
#define STMT(v) ((sqlite3_stmt *)((v) & ~(value)1))
#define HANDLE(p) ((value)(p) | 1)

/* Closes the connection as well if it never opened properly. */
CAMLnoret static void fail_with(sqlite3 *db, int close) {
  CAMLparam0();
  CAMLlocalN(fault, 2);
  fault[0] = Val_int(db ? sqlite3_extended_errcode(db) : SQLITE_NOMEM);
  fault[1] = caml_copy_string(db ? sqlite3_errmsg(db) : "out of memory");
  if (close) sqlite3_close_v2(db);
  caml_raise_with_args(*caml_named_value("codex.storage"), 2, fault);
  CAMLnoreturn;
}

CAMLnoret static void fail(sqlite3 *db) { fail_with(db, 0); }

/* Connections */

value codex_db_open(value path, value read_only) {
  sqlite3 *db = NULL;
  int flags = SQLITE_OPEN_URI |
              (Int_val(read_only) ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE);
  if (sqlite3_initialize() != SQLITE_OK) fail(NULL);
  if (sqlite3_open_v2(String_val(path), &db, flags, NULL) != SQLITE_OK) fail_with(db, 1);
  return HANDLE(db);
}

value codex_db_close(value db) {
  sqlite3_close_v2(DB(db));
  return Val_unit;
}

/* Blocking sections start without handling signals: a handler that raises an exception would skip the
   rest of the function. They are handled after it. */

value codex_db_exec(value db, value sql) {
  /* This may wait for a lock that another domain can only release while the runtime is free. */
  char *text = caml_stat_strdup(String_val(sql));
  int rc;
  caml_enter_blocking_section_no_pending();
  rc = sqlite3_exec(DB(db), text, NULL, NULL, NULL);
  caml_leave_blocking_section();
  caml_stat_free(text);
  if (rc != SQLITE_OK) fail(DB(db));
  return Val_unit;
}

value codex_db_prepare(value db, value sql) {
  /* The first statement reads the schema, for which it may have to wait like a first step. */
  sqlite3_stmt *stmt = NULL;
  char *text = caml_stat_strdup(String_val(sql));
  int rc;
  caml_enter_blocking_section_no_pending();
  rc = sqlite3_prepare_v3(DB(db), text, -1, SQLITE_PREPARE_PERSISTENT, &stmt, NULL);
  caml_leave_blocking_section();
  caml_stat_free(text);
  if (rc != SQLITE_OK) fail(DB(db));
  return HANDLE(stmt);
}

value codex_db_finalize(value stmt) {
  sqlite3_finalize(STMT(stmt));
  return Val_unit;
}

value codex_db_rowid(value db) { return Val_long(sqlite3_last_insert_rowid(DB(db))); }
/* Whether no transaction is open. */
value codex_db_idle(value db) { return Val_bool(sqlite3_get_autocommit(DB(db))); }
value codex_db_changes(value db) { return Val_long(sqlite3_changes(DB(db))); }

/* Statements */

/* Lone surrogates can only come from JSON escapes; they are stored as U+FFFD. */
static int bind_text(sqlite3_stmt *stmt, int index, value text) {
  const char *start = String_val(text), *scan = start;
  mlsize_t size = caml_string_length(text);
  while ((scan = memchr(scan, 0xed, size - (scan - start))) != NULL) {
    if (scan + 2 < start + size && (unsigned char)scan[1] >= 0xa0) {
      char *copy = sqlite3_malloc64(size + 1);
      if (copy == NULL) return SQLITE_NOMEM;
      memcpy(copy, start, size);
      for (mlsize_t i = 0; i + 2 < size; i++)
        if ((unsigned char)copy[i] == 0xed && (unsigned char)copy[i + 1] >= 0xa0)
          memcpy(copy + i, "\xef\xbf\xbd", 3);
      return sqlite3_bind_text64(stmt, index, copy, size, sqlite3_free, SQLITE_UTF8);
    }
    scan++;
  }
  return sqlite3_bind_text64(stmt, index, start, size, SQLITE_TRANSIENT, SQLITE_UTF8);
}

value codex_db_bind(value stmt, value params) {
  sqlite3_stmt *s = STMT(stmt);
  for (int index = 1; params != Val_emptylist; params = Field(params, 1), index++) {
    value param = Field(params, 0);
    int rc;
    if (Is_long(param))
      rc = sqlite3_bind_null(s, index);
    else {
      value content = Field(param, 0);
      switch (Tag_val(param)) {
      case 0: rc = sqlite3_bind_int64(s, index, Long_val(content)); break;
      case 1: rc = sqlite3_bind_double(s, index, Double_val(content)); break;
      case 2: rc = bind_text(s, index, content); break;
      default:
        rc = sqlite3_bind_blob64(s, index, String_val(content), caml_string_length(content),
                                 SQLITE_TRANSIENT);
      }
    }
    if (rc != SQLITE_OK) fail(sqlite3_db_handle(s));
  }
  return Val_unit;
}

/* The first step may wait for a lock that another domain or thread can only release while the
   runtime is free. OCaml values may move meanwhile. */
static int step(sqlite3_stmt *stmt) {
  int rc;
  if (sqlite3_stmt_busy(stmt)) return sqlite3_step(stmt);
  caml_enter_blocking_section_no_pending();
  rc = sqlite3_step(stmt);
  caml_leave_blocking_section();
  return rc;
}

value codex_db_step(value stmt) {
  int rc = step(STMT(stmt));
  if (rc == SQLITE_ROW) return Val_true;
  if (rc == SQLITE_DONE) return Val_false;
  fail(sqlite3_db_handle(STMT(stmt)));
}

value codex_db_reset(value stmt) {
  sqlite3_reset(STMT(stmt));
  return Val_unit;
}

/* Columns */

value codex_col_int(value stmt, value col) {
  sqlite3_int64 number = sqlite3_column_int64(STMT(stmt), Int_val(col));
  return Val_long(number > Max_long ? Max_long : number < Min_long ? Min_long : number);
}

double codex_col_real(value stmt, intnat col) { return sqlite3_column_double(STMT(stmt), (int)col); }

value codex_col_null(value stmt, value col) {
  return Val_bool(sqlite3_column_type(STMT(stmt), Int_val(col)) == SQLITE_NULL);
}

value codex_col_type(value stmt, value col) {
  return Val_int(sqlite3_column_type(STMT(stmt), Int_val(col)));
}

value codex_col_text(value stmt, value col) {
  const char *text = (const char *)sqlite3_column_text(STMT(stmt), Int_val(col));
  /* Like node:sqlite, text ends at its first NUL. */
  return caml_copy_string(text ? text : "");
}

value codex_col_blob(value stmt, value col) {
  sqlite3_stmt *s = STMT(stmt);
  if (sqlite3_column_type(s, Int_val(col)) != SQLITE_BLOB) return caml_alloc_string(0);
  const char *blob = sqlite3_column_blob(s, Int_val(col));
  return caml_alloc_initialized_string(sqlite3_column_bytes(s, Int_val(col)), blob);
}

/* Vectors: little-endian floats, possibly unaligned */

enum { DIMENSION = 256, LANES = 8 };

static inline float component(const char *vector, mlsize_t index) {
  float value;
  memcpy(&value, vector + 4 * index, 4);
  return value;
}

value codex_vec_unit(value buckets) {
  CAMLparam1(buckets);
  mlsize_t size = Wosize_val(buckets) / Double_wosize;
  value vector = caml_alloc_string(4 * size);
  double norm = 0;
  for (mlsize_t i = 0; i < size; i++) {
    float weight = (float)Double_flat_field(buckets, i);
    norm += (double)weight * weight;
    memcpy(Bytes_val(vector) + 4 * i, &weight, 4);
  }
  if (norm != 0) {
    double scale = 1 / sqrt(norm);
    for (mlsize_t i = 0; i < size; i++) {
      float weight = (float)(component(String_val(vector), i) * scale);
      memcpy(Bytes_val(vector) + 4 * i, &weight, 4);
    }
  }
  CAMLreturn(vector);
}

static double cosine(const char *a, mlsize_t bytes_a, const char *b, mlsize_t bytes_b) {
  mlsize_t size = bytes_a / 4;
  double dot = 0, norm_a = 0, norm_b = 0;
  if (size == 0 || size != bytes_b / 4) return 0;
  for (mlsize_t i = 0; i < size; i++) {
    double x = component(a, i), y = component(b, i);
    dot += x * y;
    norm_a += x * x;
    norm_b += y * y;
  }
  return norm_a == 0 || norm_b == 0 ? 0 : dot / sqrt(norm_a * norm_b);
}

double codex_vec_similarity(value a, value b) {
  return cosine(String_val(a), caml_string_length(a), String_val(b), caml_string_length(b));
}

/* Single-precision estimate of dot and |b|^2; the lanes vectorize without relaxed math. */
static inline void estimate(const float *a, const char *bytes, float *dot, float *norm) {
  float b[DIMENSION], dots[LANES] = {0}, norms[LANES] = {0};
  memcpy(b, bytes, sizeof b);
  for (int i = 0; i < DIMENSION; i += LANES)
    for (int lane = 0; lane < LANES; lane++) {
      dots[lane] += a[i + lane] * b[i + lane];
      norms[lane] += b[i + lane] * b[i + lane];
    }
  *dot = *norm = 0;
  for (int lane = 0; lane < LANES; lane++) {
    *dot += dots[lane];
    *norm += norms[lane];
  }
}

/* Advances to the next near match and tells whether there is one. Columns: id, embedding. */
value codex_scan(value stmt, value vector, value threshold, value similarity) {
  CAMLparam3(vector, threshold, similarity);
  sqlite3_stmt *s = STMT(stmt);
  int rc = step(s);
  const double limit = Double_val(threshold);
  const mlsize_t size = caml_string_length(vector);
  const int regular = size == 4 * DIMENSION && limit > 0.1;
  float origin[DIMENSION], origin_norm = 0;
  if (regular) {
    memcpy(origin, String_val(vector), sizeof origin);
    for (int i = 0; i < DIMENSION; i++) origin_norm += origin[i] * origin[i];
  }
  /* Estimates err by far less than this margin, so only clear misses skip the exact pass. */
  const float cutoff = (float)(0.98 * limit * limit) * origin_norm;
  for (; rc == SQLITE_ROW; rc = sqlite3_step(s)) {
    const char *blob = sqlite3_column_blob(s, 1);
    mlsize_t bytes = sqlite3_column_bytes(s, 1);
    if (regular && blob != NULL && bytes == size) {
      float dot, norm;
      estimate(origin, blob, &dot, &norm);
      if (dot <= 0 || dot * dot < cutoff * norm) continue;
    }
    double exact = blob == NULL ? 0 : cosine(String_val(vector), size, blob, bytes);
    if (!(exact < limit)) {
      Store_double_flat_field(similarity, 0, exact);
      CAMLreturn(Val_true);
    }
  }
  if (rc != SQLITE_DONE) fail(sqlite3_db_handle(s));
  CAMLreturn(Val_false);
}

/* What many vectors occupy: positions and weights, one vector after another */

intnat codex_vectors_append(value positions, value weights, intnat count, value vector, intnat at,
                            intnat size) {
  uint8_t *position = Bytes_val(positions);
  float *weight = (float *)Bytes_val(weights);
  const char *source = String_val(vector);
  /* Written always and kept if occupied: guessing costs more. */
  for (intnat i = 0; i < size; i++) {
    float x = component(source, at + i);
    position[count] = (uint8_t)i;
    weight[count] = x;
    count += x != 0;
  }
  return count;
}

/* These add in the order of the dimensions, like codex_vec_similarity. */

double codex_vectors_norm2(value weights, intnat first, intnat past) {
  const float *weight = (const float *)Bytes_val(weights);
  double sum = 0;
  for (intnat i = first; i < past; i++) sum += (double)weight[i] * weight[i];
  return sum;
}

double codex_vectors_dot(value positions, value weights, intnat first, intnat past, value vector) {
  const uint8_t *position = Bytes_val(positions);
  const float *weight = (const float *)Bytes_val(weights);
  const float *other = (const float *)String_val(vector);
  double sum = 0;
  for (intnat i = first; i < past; i++) sum += (double)other[position[i]] * weight[i];
  return sum;
}

/* Similar pairs: blocks of unit vectors, stored by dimension */

enum { BLOCK = 512 };

/* The factor that makes a vector unit length; zero if nothing does. */
static float unit_scale(const char *vector, mlsize_t width) {
  double norm = 0;
  for (mlsize_t i = 0; i < width; i++) {
    double x = component(vector, i);
    norm += x * x;
  }
  double scale = 1 / sqrt(norm);
  return norm > 0 && isfinite(scale) && scale > 0 ? (float)scale : 0;
}

value codex_pairs_fill(value vectors, value first, value size, value width, value block) {
  float *columns = (float *)Bytes_val(block);
  mlsize_t dimensions = Long_val(width);
  memset(columns, 0, dimensions * BLOCK * sizeof *columns);
  for (intnat member = 0; member < Long_val(size); member++) {
    value vector = Field(vectors, Long_val(first) + member);
    mlsize_t length = caml_string_length(vector) / 4;
    float scale = unit_scale(String_val(vector), length);
    if (scale != 0)
      for (mlsize_t i = 0; i < length; i++)
        columns[i * BLOCK + member] = component(String_val(vector), i) * scale;
  }
  return Val_unit;
}

static intnat scan_block(const float *columns, intnat size, const char *vector, mlsize_t length,
                         double floor, int32_t *found) {
  float dots[BLOCK] = {0}, weights[4];
  const float *column[4];
  int pending = 0;
  intnat hits = 0;
  float scale = unit_scale(vector, length);
  /* Whole lanes only; what lies beyond [size] is ignored below. */
  intnat lanes = (size + 15) & ~(intnat)15;
  if (scale == 0) return 0;
  for (mlsize_t i = 0; i <= length; i++) {
    if (i < length) {
      float weight = component(vector, i) * scale;
      if (weight == 0) continue;
      weights[pending] = weight;
      column[pending++] = columns + i * BLOCK;
      if (pending < 4) continue;
    }
    if (pending == 4) {
      const float *restrict a = column[0], *restrict b = column[1], *restrict c = column[2],
                  *restrict d = column[3];
      const float x = weights[0], y = weights[1], z = weights[2], w = weights[3];
      for (intnat m = 0; m < lanes; m++) dots[m] += x * a[m] + y * b[m] + z * c[m] + w * d[m];
    } else
      for (int k = 0; k < pending; k++)
        for (intnat m = 0; m < lanes; m++) dots[m] += weights[k] * column[k][m];
    pending = 0;
  }
  /* Far more than single precision can lose over any vector this library writes. */
  const float limit = (float)(floor - 1e-3);
  for (intnat from = 0; from < size; from += 16) {
    int any = 0;
    for (intnat m = from; m < from + 16; m++) any |= dots[m] >= limit;
    if (any)
      for (intnat m = from; m < from + 16 && m < size; m++)
        if (dots[m] >= limit) found[hits++] = (int32_t)m;
  }
  return hits;
}

value codex_pairs_scan(value block, value size, value vector, double floor, value found) {
  return Val_long(scan_block((const float *)Bytes_val(block), Long_val(size), String_val(vector),
                             caml_string_length(vector) / 4, floor, (int32_t *)Bytes_val(found)));
}

