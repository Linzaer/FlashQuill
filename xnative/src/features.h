#pragma once
#include <kaldi-native-fbank/csrc/feature-window.h>
#include <kaldi-native-fbank/csrc/mel-computations.h>
#include <kiss_fftr.h>
#include <algorithm>
#include <cfloat>
#include <cmath>
#include <memory>

namespace xa {
// Sherpa offline transducer framing. Reflect both boundaries, use normalized
// waveform amplitude and the Povey window, without dither or waveform padding.
class Features {
  static knf::FrameExtractionOptions options() {
    knf::FrameExtractionOptions f;
    f.dither = 0;
    f.window_type = "povey";
    f.snip_edges = false;
    return f;
  }
  static knf::MelBanksOptions banks() {
    knf::MelBanksOptions b;
    b.num_bins = 80;
    b.low_freq = 20;
    b.high_freq = -400;
    return b;
  }
  knf::FrameExtractionOptions opts = options();
  knf::FeatureWindowFunction window{opts};
  knf::MelBanks mel{banks(), opts, 1.f};
  struct Release {
    void operator()(kiss_fftr_cfg f) const { kiss_fftr_free(f); }
  };
  std::unique_ptr<std::remove_pointer_t<kiss_fftr_cfg>, Release> fft{
      kiss_fftr_alloc(512, 0, nullptr, nullptr)};

public:
  Features() {
    if (!fft)
      throw std::bad_alloc();
  }
  void extract(const float *pcm, int count, float *out, int start, int end) {
    for (int t = start; t < end; t++) {
      int at = t * 160 - 120;
      float wave[512] = {};
      if (at >= 0 && at + 400 <= count)
        memcpy(wave, pcm + at, 400 * sizeof(float));
      else
        for (int j = 0; j < 400; j++) {
          int s = at + j;
          wave[j] = pcm[s < 0 ? -s - 1 : s >= count ? 2 * count - 1 - s : s];
        }
      knf::ProcessWindow(opts, window, wave);
      kiss_fft_cpx spectrum[257];
      kiss_fftr(fft.get(), wave, spectrum);
      float power[257];
      for (int j = 0; j < 257; j++) {
        float a = spectrum[j].r, b = spectrum[j].i;
        power[j] = std::fma(a, a, b * b);
      }
      float *p = out + t * 80;
      mel.Compute(power, p);
      for (int j = 0; j < 80; j++)
        p[j] = std::log(std::max(p[j], FLT_EPSILON));
    }
  }
};
} // namespace xa
