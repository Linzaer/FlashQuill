#pragma once
#include <dispatch/dispatch.h>
#include <algorithm>
namespace xa_util {
template <class F> inline void chunks(int count, int n, F fn) {
  n = std::min(count, n);
  if (n <= 1) {
    fn(0, count, 0);
    return;
  }
  struct Context {
    int n, count;
    const F *fn;
  } ctx{n, count, &fn};
  dispatch_apply_f(n, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), &ctx,
                   [](void *arg, size_t i) {
                     const auto &c = *static_cast<Context *>(arg);
                     (*c.fn)(i *c.count / c.n, (i + 1) * c.count / c.n, i);
                   });
}
} // namespace xa_util
