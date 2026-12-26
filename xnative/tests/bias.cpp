// Isolate prefix scoring from the acoustic model. A proposal may affect
// pruning, but has to cancel exactly after selection.
#include "../src/bias.h"
#include <array>
#include <stdexcept>

static void require(bool ok) {
  if (!ok) throw std::runtime_error("Unexpected hotword score");
}

int main() {
  xa::Decoder d{};
  std::array<uint32_t, xa::vocab + 1> index{};
  std::string text;
  for (int i = 0; i < xa::vocab; ++i) {
    index[i] = text.size();
    if (i == 10) text += " ";
    else text += i < 10 ? std::string(1, 'A' + i) : std::to_string(i);
  }
  index.back() = text.size();
  d.index = index.data();
  d.tokens = text.data();
  xa::Bias words(d, "C D/C D E F/!G H I/D J", true);
  auto score = [&](std::string s, bool mixed = true) {
    int state = 0;
    float sum = 0;
    for (char c : s) {
      std::array<float, xa::vocab> logits{};
      words.propose(state, mixed, logits.data());
      int id = c - 'A';
      sum += logits[id] + words.step(state, id, mixed);
    }
    return sum + words.finish(state);
  };
  require(score("C") == 0 && score("CD") == 4 && score("CDE") == 4);
  require(score("CDEF") == 8 && score("CDEF", false) == 8);
  require(score("CDEJ") == 4 && score("CDJ") == 4);
  require(score("CDCD") == 8 && score("CGHI") == 6 && score("GHDJ") == 4);
  require(score("GHI", false) == 6 && score("GH", false) == 0);
  std::array<float, xa::vocab> logits{};
  int state = 0;
  words.step(state, 2, true);
  words.step(state, 3, true);
  words.propose(state, false, logits.data());
  require(logits[4] == 0);
  words.propose(state, true, logits.data());
  require(logits[4] == 2 && logits[0] == 0);
  state = 0;
  words.step(state, 6, false);
  words.propose(state, false, logits.data());
  require(logits[7] > logits[4]);

  xa::Bias separated(d, "▁ C D E", true);
  state = 0;
  logits.fill(0);
  separated.step(state, 10, true);
  separated.step(state, 2, true);
  separated.propose(state, true, logits.data());
  require(logits[3] == 0);
  separated.step(state, 3, true);
  separated.propose(state, true, logits.data());
  require(logits[4] == 2);
  // A failed partial match still keeps a valid suffix.
  xa::Bias suffix(d, "C D E/D F", true);
  state = 0;
  float total = 0;
  for (int token : {2, 3, 5}) total += suffix.step(state, token, false);
  require(total + suffix.finish(state) == 4);
}
