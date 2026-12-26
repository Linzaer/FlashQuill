// Darwin only. The sole worker registers before opening a model, and closes after dropping it.
// ORT owns tensor lifetimes. Never discard, evict or recycle a live allocation.
#include <onnxruntime_c_api.h>
#include <stdatomic.h>
#include <string.h>
#include <stdio.h>
#include <pthread.h>
#include <stdlib.h>
#include <sys/mman.h>

static OrtEnv *env;
static OrtMemoryInfo *info;
static size_t threshold;
static _Atomic size_t live_blocks, pooled, fallback;

enum { ALIGNMENT = 128 };

// Sorted free spans. Metadata lives separately so released spans have no live data.
// Large tensor buffers are recycled within a recognizer, including across streams.
enum { CAPACITY = 100000 * 1024, MAX_SPANS = 2048 };
typedef struct { size_t offset, len; } Span;
static Span spans[MAX_SPANS];
static size_t count;
static unsigned char *pool;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;

static void *take(size_t total) {
  void *ptr = NULL;
  pthread_mutex_lock(&lock);
  for (size_t i = 0; i < count; i++) {
    if (spans[i].len < total) continue;
    ptr = pool + spans[i].offset;
    spans[i].offset += total;
    spans[i].len -= total;
    if (!spans[i].len) {
      --count;
      memmove(spans+i, spans+i+1, (count-i)*sizeof(Span));
    }
    break;
  }
  pthread_mutex_unlock(&lock);
  return ptr;
}

static void give_back(void *ptr, size_t total) {
  size_t offset = (unsigned char *)ptr - pool;
  pthread_mutex_lock(&lock);
  size_t i = 0;
  while (i < count && spans[i].offset < offset) ++i;
  if (i < count && offset + total == spans[i].offset) {
    total += spans[i].len;
    --count;
    memmove(spans+i, spans+i+1, (count-i)*sizeof(Span));
  }
  if (i && spans[i-1].offset + spans[i-1].len == offset) {
    spans[i-1].len += total;
  } else {
    if (count >= MAX_SPANS) abort();
    memmove(spans+i+1, spans+i, (count-i)*sizeof(Span));
    spans[i] = (Span){offset, total};
    count++;
  }
  pthread_mutex_unlock(&lock);
}

static void *allocate(OrtAllocator *self, size_t bytes) {
  (void)self;
  if (!bytes || bytes > SIZE_MAX - 2*ALIGNMENT) return NULL;
  size_t total = (bytes + 2*ALIGNMENT-1) / ALIGNMENT * ALIGNMENT;
  void *base;
  if (bytes >= threshold) {
    base = take(total);
    if (base) {
      atomic_fetch_add(&pooled, 1);
    } else {
      // A large request must still succeed if the pool is fragmented.
      base = mmap(NULL, total, PROT_READ|PROT_WRITE, MAP_PRIVATE|MAP_ANON, -1, 0);
      if (base == MAP_FAILED) return NULL;
      atomic_fetch_add(&fallback, 1);
    }
  } else if (posix_memalign(&base, ALIGNMENT, total)) {
    return NULL;
  }
  ((size_t *)base)[0] = bytes;
  ((size_t *)base)[1] = total;
  atomic_fetch_add(&live_blocks, 1);
  return (char *)base + ALIGNMENT;
}

static void deallocate(OrtAllocator *self, void *ptr) {
  (void)self;
  if (!ptr) return;
  void *base = (char *)ptr - ALIGNMENT;
  size_t bytes = ((size_t *)base)[0];
  size_t total = ((size_t *)base)[1];
  if (bytes < threshold) free(base);
  else if ((uintptr_t)base - (uintptr_t)pool < CAPACITY) give_back(base,total);
  else if (munmap(base,total)) abort();
  atomic_fetch_sub(&live_blocks, 1);
}

static const OrtMemoryInfo *get_info(const OrtAllocator *self) {
  (void)self;
  return info;
}

static OrtAllocator allocator = {
    .version = ORT_API_VERSION, .Alloc = allocate, .Free = deallocate,
    .Info = get_info, .Reserve = allocate,
};

#define TRY(call) do { OrtStatus *status = (call); if (status) { \
  fprintf(stderr, "%s: %s\n", #call, api->GetErrorMessage(status)); \
  api->ReleaseStatus(status); abort(); } } while (0)

void mem_open(size_t limit) {
  if (env || limit == 0) abort();
  if (limit < 65536) abort();
  atomic_store(&pooled, 0);
  atomic_store(&fallback, 0);
  threshold = limit;
  pool = mmap(NULL, CAPACITY, PROT_READ|PROT_WRITE, MAP_PRIVATE|MAP_ANON, -1, 0);
  if (pool == MAP_FAILED) abort();
  spans[0] = (Span){0,CAPACITY};
  count = 1;
  const OrtApi *api = OrtGetApiBase()->GetApi(ORT_API_VERSION);
  if (!api) abort();
  TRY(api->CreateEnv(ORT_LOGGING_LEVEL_ERROR, "memory", &env));
  TRY(api->CreateCpuMemoryInfo(OrtDeviceAllocator, OrtMemTypeDefault, &info));
  TRY(api->RegisterAllocator(env, &allocator));
}

void mem_close(void) {
  const OrtApi *api = OrtGetApiBase()->GetApi(ORT_API_VERSION);
  TRY(api->UnregisterAllocator(env, info));
  api->ReleaseEnv(env);
  if (atomic_load(&live_blocks) || count != 1 || spans[0].offset || spans[0].len != CAPACITY) {
    fprintf(stderr, "allocator did not run or tensors are still live\n");
    abort();
  }
#ifndef XASR_HOST
  if (!atomic_load(&pooled)) abort();
  fprintf(stderr,"pool hits=%zu overflow=%zu\n", atomic_load(&pooled),atomic_load(&fallback));
#endif
  if (munmap(pool,CAPACITY)) abort();
  api->ReleaseMemoryInfo(info);
  env = NULL;
  info = NULL;
  pool = NULL;
  count = 0;
}
