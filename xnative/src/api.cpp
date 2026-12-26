#include "xasr.h"
#include "runtime.h"
#include "bias.h"
struct xa_engine {
  xa::Engine engine;
  std::unique_ptr<xa::Bias> words;
  std::string text;
  xa_engine(const char *path, bool compact) : engine(path, compact) {}
};
namespace {
thread_local char error[512];
template <class F> auto check(F f) noexcept -> decltype(f()) {
  error[0] = 0;
  try {
    return f();
  } catch (const std::exception &ex) {
    std::snprintf(error, sizeof(error), "%s", ex.what());
  } catch (...) {
    std::snprintf(error, sizeof(error), "X-ASR internal error");
  }
  return nullptr;
}
} // namespace
extern "C" xa_engine *xa_open(const char *model, int resident) {
  return check([&]() {
    if (!model)
      throw std::invalid_argument("Missing model file");
    return new xa_engine(model, !resident);
  });
}
extern "C" const char *xa_decode(xa_engine *e, const float *pcm, size_t n) {
  return check([&]() {
    if (!e || (!pcm && n))
      throw std::invalid_argument("Missing engine or input");
    e->text = e->engine.recognize(pcm, n, e->words.get());
    return e->text.c_str();
  });
}
extern "C" const char *xa_error() { return error; }
extern "C" void xa_close(xa_engine *e) { delete e; }
extern "C" int xa_set_hotwords(xa_engine *e, const char *encoded, int wide) {
  return check([&]() {
    if (!e || !encoded)
      throw std::invalid_argument("Missing engine or phrases");
    if (!encoded[0])
      e->words.reset();
    else {
      e->words = std::make_unique<xa::Bias>(e->engine.vocabulary(), encoded, wide != 0);
    }
    return e;
  })
             ? 1
             : 0;
}
