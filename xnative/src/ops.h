#pragma once
#include "model.h"
namespace xa_util {
struct Quant {
  uint8_t *packed;
  int32_t *sums;
  int zero;
  float scale;
};

float log_sum_exp(const float *p, int n, float high);
void softmax(float *scores, int rows, int n, int stride);
} // namespace xa_util
