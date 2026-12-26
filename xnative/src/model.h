#pragma once
#include <cstdint>
#include <cstddef>
#include <string>
#include <string_view>
#include <stdexcept>
#include <cstring>
#include <sys/mman.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>

namespace xa_util {
constexpr int tile = 32;
inline int round_rows(int m) {
  return (m + tile - 1) & -tile;
}

struct File {
  int fd;
  size_t bytes;

  explicit File(const char *path) {
    fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0)
      throw std::runtime_error("Cannot open packed speech model");
    struct stat st;
    if (fstat(fd, &st) || !S_ISREG(st.st_mode) || st.st_size < 64) {
      close(fd);
      throw std::runtime_error("Invalid model file");
    }
    bytes = st.st_size;
  }
  File(const File &) = delete;
  File &operator=(const File &) = delete;
  ~File() { close(fd); }
};

// The compact path progressively releases only whole pages of its own mapping.
// No addresses are reused explicitly. During unwinding only the remaining range
// is unmapped, even if another thread has since allocated in a discarded hole.
struct Mapping {
  const uint8_t *data;
  size_t bytes, released = 0;
  size_t page = static_cast<size_t>(getpagesize());
  bool compact;

  Mapping(const File &file, bool release) : bytes(file.bytes), compact(release) {
    void *addr = mmap(nullptr, bytes, PROT_READ, MAP_PRIVATE, file.fd, 0);
    if (addr == MAP_FAILED)
      throw std::runtime_error("Cannot map model");
    data = static_cast<const uint8_t *>(addr);
  }
  Mapping(const Mapping &) = delete;
  Mapping &operator=(const Mapping &) = delete;
  void release_before(const void *next) {
    if (!compact)
      return;
    size_t offset = reinterpret_cast<uintptr_t>(next) - reinterpret_cast<uintptr_t>(data);
    size_t end = offset - offset % page;
    if (end < released || end > bytes)
      throw std::logic_error("Model consumption out of order");
    if (end > released) {
      if (munmap(const_cast<uint8_t *>(data) + released, end - released))
        throw std::runtime_error("Cannot release model pages");
      released = end;
    }
  }
  ~Mapping() {
    if (released < bytes)
      munmap(const_cast<uint8_t *>(data) + released, bytes - released);
  }
};

struct Reader {
  const uint8_t *p, *end;
  template <class T> const T *take(size_t count) {
    if (count > size_t(end - p) / sizeof(T))
      throw std::runtime_error("Truncated weight file");
    auto value = reinterpret_cast<const T *>(p);
    p += count * sizeof(T);
    return value;
  }
};

} // namespace xa_util
