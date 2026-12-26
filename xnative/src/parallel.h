#pragma once
#include "model.h"
#include <algorithm>
#include <dispatch/dispatch.h>
#include <exception>

namespace xa_util {
// Page in the next block and release the preceding one on the same worker.
// Exactly one job may be outstanding. wait() must precede all uses of the
// next block. During unwinding the worker joins before its mapping dies.
class Prefetch {
  Mapping &mapping;
  int fd;
  dispatch_group_t group;
  const volatile uint8_t *begin;
  size_t size;
  const void *retire;
  std::exception_ptr failure;
  size_t advised = 0, probe = 0;

  // A cold file needs I/O farther ahead than the one block that we want
  // resident in this process. Keep a small lead in the OS file cache, without
  // mapping the pages into our RSS. The hint is optional. An unsupported hint
  // or a page evicted after the check just causes a normal fault on access.
  void read_ahead() {
    constexpr size_t lead = 4 * 1024 * 1024;
    size_t start = size_t(begin - mapping.data);
    start -= start % mapping.page;
    if (start < probe || start >= mapping.bytes)
      return;
    if (!advised) {
      char page = 0;
      if (mincore(mapping.data + start, mapping.page, &page) || (page & MINCORE_INCORE)) {
        probe = start + lead;
        return;
      }
      advised = start;
    }
    size_t end = std::min(mapping.bytes, start + lead);
    if (end > advised) {
      radvisory request{static_cast<off_t>(advised), static_cast<int>(end - advised)};
      (void)fcntl(fd, F_RDADVISE, &request);
      advised = end;
    }
  }

  static void touch(void *ptr) noexcept {
    auto &work = *static_cast<Prefetch *>(ptr);
    try {
      work.read_ahead();
      if (work.retire)
        work.mapping.release_before(work.retire);
      for (size_t i = 0; i < work.size; i += work.mapping.page)
        (void)work.begin[i];
    } catch (...) {
      work.failure = std::current_exception();
    }
  }

public:
  Prefetch(Mapping &map, int model_fd)
      : mapping(map), fd(model_fd), group(map.compact ? dispatch_group_create() : nullptr) {}
  Prefetch(const Prefetch &) = delete;
  Prefetch &operator=(const Prefetch &) = delete;
  void wait() const {
    if (!group)
      return;
    dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
    if (failure)
      std::rethrow_exception(failure);
  }
  void submit(const void *from, const void *to, const void *old = nullptr) {
    if (!group)
      return;
    wait();
    retire = old;
    begin = static_cast<const uint8_t *>(from);
    size = static_cast<const uint8_t *>(to) - static_cast<const uint8_t *>(from);
    dispatch_group_async_f(group, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), this,
                           touch);
  }
  ~Prefetch() {
    if (group) {
      dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
      dispatch_release(group);
    }
  }
};
} // namespace xa_util
