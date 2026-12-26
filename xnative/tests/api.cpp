#include "xasr.h"
#include <array>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

static void check(bool ok, const char *name) {
  if (!ok)
    throw std::runtime_error(std::string(name) + " " + xa_error());
}

using Handle = std::unique_ptr<xa_engine, decltype(&xa_close)>;
static std::string run(xa_engine *e, const std::vector<float> &x) {
  auto p = xa_decode(e, x.data(), x.size());
  check(p != nullptr, "decode");
  return p;
}

int main(int argc, char **argv) {
  if (argc != 3)
    return 2;
  check(!xa_open(nullptr, 0), "null model");
  check(!xa_open("/dev/null", 0), "empty model");
  check(!xa_decode(nullptr, nullptr, 0), "null engine");
  Handle a(xa_open(argv[1], 0), xa_close);
  check(bool(a), "compact engine");
  Handle b(xa_open(argv[1], 1), xa_close);
  check(bool(b), "resident engine");
  check(!xa_decode(a.get(), nullptr, 11), "missing audio");
  check(!xa_set_hotwords(a.get(), nullptr, 1), "missing list");
  check(!xa_set_hotwords(a.get(), "bad-token", 1), "unsupported word");
  check(!xa_set_hotwords(a.get(), "▁大//▁坝", 1), "bad separator");
  std::string phrases = "▁大";
  for (int i = 1; i < XA_MAX_PHRASES; ++i)
    phrases += "/▁坝";
  check(xa_set_hotwords(a.get(), phrases.c_str(), 0), "personal and built-in capacity");
  check(!xa_set_hotwords(a.get(), (phrases + "/▁大").c_str(), 0), "combined limit");
  check(xa_set_hotwords(a.get(), "", 0), "reset");
  check(run(a.get(), {}).empty(), "empty audio");
  for (float f : {INFINITY, NAN, 17.f})
    check(!xa_decode(a.get(), &f, 1), "non-finite or clipped");
  std::vector<float> overlong(240001);
  check(!xa_decode(a.get(), overlong.data(), overlong.size()), "overlong audio");
  std::ifstream file(argv[2], std::ios::binary | std::ios::ate);
  check(bool(file), "reference PCM");
  const size_t size = file.tellg();
  check(size && !(size % 4) && size <= 240000 * 4, "reference length");
  std::vector<float> sample(size / 4);
  file.seekg(0);
  check(bool(file.read(reinterpret_cast<char *>(sample.data()), size)), "PCM read");
  auto original = run(a.get(), sample);
  check(!original.empty() && original == run(b.get(), sample), "resident mode");
  for (int wide : {0, 1}) {
    check(xa_set_hotwords(a.get(), "▁大 ▁坝/▁坝/▁大 ▁坝 ▁大/▁ X - A S R", wide), "configure");
    auto first = run(a.get(), sample);
    check(!xa_set_hotwords(a.get(), "unknown-piece", 1), "malformed");
    check(!first.empty() && run(a.get(), sample) == first, "atomic switch");
    check(xa_set_hotwords(a.get(), "", 0), "clear");
    check(original == run(a.get(), sample), "switch back");
  }
  int count = 0;
  auto test = [&](int n) {
    std::vector<float> x(n);
    for (int i = 0; i < n; i++)
      x[i] = sample[i % sample.size()];
    check(run(a.get(), x) == run(b.get(), x), "boundary consistency");
    ++count;
  };
  for (int n : {1, 80, 320, 960, 3999, 4000, 4001, 240000})
    test(n);
  for (int m : {15,  16,  17,  31,  32,  33,  54,  55,  56,  63,  64,  65,  127, 128, 129, 143,
                144, 145, 191, 192, 193, 255, 256, 257, 319, 320, 321, 639, 640, 641, 745, 746})
    test((2 * m + 7) * 160);
  check(run(a.get(), sample) == original, "repeated result");
  std::printf("Passed %d lengths, two memory modes, vocabulary changes and invalid inputs.\n",
              count);
}
