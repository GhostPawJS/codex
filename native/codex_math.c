/* exp and log exactly as V8 computes them, plus shortest number printing.
 *
 * Every platform's libm rounds differently; stored certainties and scores must not. This file is
 * compiled with -ffp-contract=on: like V8's own build, products and sums within one expression
 * fuse where the baseline architecture has the instruction (arm64) and nowhere else (x86-64).
 *
 * Copyright (C) 1993 by Sun Microsystems, Inc. All rights reserved.
 * Developed at SunSoft, a Sun Microsystems, Inc. business.
 * Permission to use, copy, modify, and distribute this software is freely granted, provided that
 * this notice is preserved.
 * The original source code has been modified significantly by Google Inc.
 * Copyright 2016 the V8 project authors.
 */
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <caml/alloc.h>
#include <caml/mlvalues.h>

#define EXTRACT_WORDS(a,b,d) do{uint64_t u;memcpy(&u,&(d),8);(a)=(int32_t)(u>>32);(b)=(uint32_t)u;}while(0)
#define GET_HIGH_WORD(a,d) do{uint64_t u;memcpy(&u,&(d),8);(a)=(uint32_t)(u>>32);}while(0)
#define GET_LOW_WORD(a,d) do{uint64_t u;memcpy(&u,&(d),8);(a)=(uint32_t)u;}while(0)
#define SET_HIGH_WORD(d,v) do{uint64_t u;memcpy(&u,&(d),8);u=(u&0xffffffffu)|((uint64_t)(uint32_t)(v)<<32);memcpy(&(d),&u,8);}while(0)
#define INSERT_WORDS(d,h,l) do{uint64_t u=((uint64_t)(uint32_t)(h)<<32)|(uint32_t)(l);memcpy(&(d),&u,8);}while(0)

/* GCC before 14 takes "on" for "off". Fusing across expressions makes no difference here. */
#if defined(__aarch64__) && defined(__GNUC__) && !defined(__clang__) && __GNUC__ < 14
__attribute__((optimize("fp-contract=fast")))
#endif
double codex_exp(double x) {
  static const double
      one = 1.0,
      halF[2] = {0.5, -0.5},
      o_threshold = 7.09782712893383973096e+02,  /* 0x40862E42, 0xFEFA39EF */
      u_threshold = -7.45133219101941108420e+02, /* 0xC0874910, 0xD52D3051 */
      ln2HI[2] = {6.93147180369123816490e-01,    /* 0x3FE62E42, 0xFEE00000 */
                  -6.93147180369123816490e-01},  /* 0xBFE62E42, 0xFEE00000 */
      ln2LO[2] = {1.90821492927058770002e-10,    /* 0x3DEA39EF, 0x35793C76 */
                  -1.90821492927058770002e-10},  /* 0xBDEA39EF, 0x35793C76 */
      invln2 = 1.44269504088896338700e+00,       /* 0x3FF71547, 0x652B82FE */
      P1 = 1.66666666666666019037e-01,           /* 0x3FC55555, 0x5555553E */
      P2 = -2.77777777770155933842e-03,          /* 0xBF66C16C, 0x16BEBD93 */
      P3 = 6.61375632143793436117e-05,           /* 0x3F11566A, 0xAF25DE2C */
      P4 = -1.65339022054652515390e-06,          /* 0xBEBBBD41, 0xC5D26BF1 */
      P5 = 4.13813679705723846039e-08,           /* 0x3E663769, 0x72BEA4D0 */
      E = 2.718281828459045;                     /* 0x4005BF0A, 0x8B145769 */

  static volatile double
      huge = 1.0e+300,
      twom1000 = 9.33263618503218878990e-302, /* 2**-1000=0x01700000,0*/
      two1023 = 8.988465674311579539e307;     /* 0x1p1023 */

  double y, hi = 0.0, lo = 0.0, c, t, twopk;
  int32_t k = 0, xsb;
  uint32_t hx;

  GET_HIGH_WORD(hx, x);
  xsb = (hx >> 31) & 1; /* sign bit of x */
  hx &= 0x7FFFFFFF;     /* high word of |x| */

  /* filter out non-finite argument */
  if (hx >= 0x40862E42) { /* if |x|>=709.78... */
    if (hx >= 0x7FF00000) {
      uint32_t lx;
      GET_LOW_WORD(lx, x);
      if (((hx & 0xFFFFF) | lx) != 0)
        return x + x; /* NaN */
      else
        return (xsb == 0) ? x : 0.0; /* exp(+-inf)={inf,0} */
    }
    if (x > o_threshold) return huge * huge;         /* overflow */
    if (x < u_threshold) return twom1000 * twom1000; /* underflow */
  }

  /* argument reduction */
  if (hx > 0x3FD62E42) {   /* if  |x| > 0.5 ln2 */
    if (hx < 0x3FF0A2B2) { /* and |x| < 1.5 ln2 */
      /* The computation below would get the last bit of e wrong. */
      if (x == 1.0) return E;
      hi = x - ln2HI[xsb];
      lo = ln2LO[xsb];
      k = 1 - xsb - xsb;
    } else {
      k = (int)(invln2 * x + halF[xsb]);
      t = k;
      hi = x - t * ln2HI[0]; /* t*ln2HI is exact here */
      lo = t * ln2LO[0];
    }
    x = hi - lo;
  } else if (hx < 0x3E300000) {         /* when |x|<2**-28 */
    if (huge + x > one) return one + x; /* trigger inexact */
  } else {
    k = 0;
  }

  /* x is now in primary range */
  t = x * x;
  if (k >= -1021) {
    INSERT_WORDS(
        twopk,
        0x3FF00000 + (int32_t)((uint32_t)(k) << 20), 0);
  } else {
    INSERT_WORDS(twopk, 0x3FF00000 + ((uint32_t)(k + 1000) << 20),
                 0);
  }
  c = x - t * (P1 + t * (P2 + t * (P3 + t * (P4 + t * P5))));
  if (k == 0) {
    return one - ((x * c) / (c - 2.0) - x);
  } else {
    y = one - ((lo - (x * c) / (2.0 - c)) - hi);
  }
  if (k >= -1021) {
    if (k == 1024) return y * 2.0 * two1023;
    return y * twopk;
  } else {
    return y * twopk * twom1000;
  }
}
/* In Node.js on Linux arm64, log fuses one sum only: the last one of the polynomial. */
#if defined(__linux__) && defined(__aarch64__) && !defined(__clang__)
#define LOG_FUSES_ONCE
__attribute__((optimize("fp-contract=off")))
#endif
double codex_log(double x) {
  static const double                      /* -- */
      ln2_hi = 6.93147180369123816490e-01, /* 3fe62e42 fee00000 */
      ln2_lo = 1.90821492927058770002e-10, /* 3dea39ef 35793c76 */
      two54 = 1.80143985094819840000e+16,  /* 43500000 00000000 */
      Lg1 = 6.666666666666735130e-01,      /* 3FE55555 55555593 */
      Lg2 = 3.999999999940941908e-01,      /* 3FD99999 9997FA04 */
      Lg3 = 2.857142874366239149e-01,      /* 3FD24924 94229359 */
      Lg4 = 2.222219843214978396e-01,      /* 3FCC71C5 1D8E78AF */
      Lg5 = 1.818357216161805012e-01,      /* 3FC74664 96CB03DE */
      Lg6 = 1.531383769920937332e-01,      /* 3FC39A09 D078C69F */
      Lg7 = 1.479819860511658591e-01;      /* 3FC2F112 DF3E5244 */

  static const double zero = 0.0;

  double hfsq, f, s, z, R, w, t1, t2, dk;
  int32_t k, hx, i, j;
  uint32_t lx;

  EXTRACT_WORDS(hx, lx, x);

  k = 0;
  if (hx < 0x00100000) { /* x < 2**-1022  */
    if (((hx & 0x7FFFFFFF) | lx) == 0) {
      return -INFINITY; /* log(+-0)=-inf */
    }
    if (hx < 0) {
      return NAN; /* log(-#) = NaN */
    }
    k -= 54;
    x *= two54; /* subnormal number, scale up x */
    GET_HIGH_WORD(hx, x);
  }
  if (hx >= 0x7FF00000) return x + x;
  k += (hx >> 20) - 1023;
  hx &= 0x000FFFFF;
  i = (hx + 0x95F64) & 0x100000;
  SET_HIGH_WORD(x, hx | (i ^ 0x3FF00000)); /* normalize x or x/2 */
  k += (i >> 20);
  f = x - 1.0;
  if ((0x000FFFFF & (2 + hx)) < 3) { /* -2**-20 <= f < 2**-20 */
    if (f == zero) {
      if (k == 0) {
        return zero;
      } else {
        dk = (double)(k);
        return dk * ln2_hi + dk * ln2_lo;
      }
    }
    R = f * f * (0.5 - 0.33333333333333333 * f);
    if (k == 0) {
      return f - R;
    } else {
      dk = (double)(k);
      return dk * ln2_hi - ((R - dk * ln2_lo) - f);
    }
  }
  s = f / (2.0 + f);
  dk = (double)(k);
  z = s * s;
  i = hx - 0x6147A;
  w = z * z;
  j = 0x6B851 - hx;
  t1 = Lg2 + w * (Lg4 + w * Lg6);
  t2 = z * (Lg1 + w * (Lg3 + w * (Lg5 + w * Lg7)));
  i |= j;
#ifdef LOG_FUSES_ONCE
  R = fma(w, t1, t2);
#else
  t1 = w * t1;
  R = t2 + t1;
#endif
  if (i > 0) {
    hfsq = 0.5 * f * f;
    if (k == 0)
      return f - (hfsq - s * (hfsq + R));
    else
      return dk * ln2_hi - ((hfsq - (s * (hfsq + R) + dk * ln2_lo)) - f);
  } else {
    if (k == 0)
      return f - s * (f - R);
    else
      return dk * ln2_hi - ((s * (f - R) - dk * ln2_lo) - f);
  }
}

value codex_exp_byte(value x) { return caml_copy_double(codex_exp(Double_val(x))); }
value codex_log_byte(value x) { return caml_copy_double(codex_log(Double_val(x))); }

static int is_power_of_two(double x) {
  uint64_t bits;
  memcpy(&bits, &x, 8);
  return (bits & 0xfffffffffffffull) == 0;
}

/* JavaScript notation of a finite, non-integral or very large number: the fewest significant
 * digits that read back unchanged, exponents only below 1e-6 and from 1e21. */
value codex_print(double x) {
  char digits[32], text[48], *out = text;
  int precision = fabs(x) < 1e-290 ? 0 : 14;
  for (;; precision++) {
    snprintf(digits, sizeof digits, "%.*e", precision, x);
    if (precision == 16 || strtod(digits, NULL) == x) break;
    /* Below a power of two the spacing halves, so the next decimal up may still read back. */
    if (precision == 15 && is_power_of_two(x)) {
      char *last = strchr(digits, 'e') - 1;
      if (*last != '9') {
        ++*last;
        if (strtod(digits, NULL) == x) break;
      }
    }
  }

  char *scan = digits, mantissa[20];
  int count = 0;
  if (*scan == '-') *out++ = *scan++;
  for (; *scan != 'e'; scan++)
    if (*scan != '.') mantissa[count++] = *scan;
  int point = atoi(scan + 1) + 1;
  while (count > 1 && mantissa[count - 1] == '0') count--;

  if (point > 21 || point <= -6) {
    *out++ = mantissa[0];
    if (count > 1) *out++ = '.';
    memcpy(out, mantissa + 1, count - 1);
    out += count - 1;
    snprintf(out, (size_t)(text + sizeof text - out), "e%+d", point - 1);
    return caml_copy_string(text);
  }
  if (point <= 0) {
    *out++ = '0';
    *out++ = '.';
    for (int i = point; i < 0; i++) *out++ = '0';
  }
  for (int i = 0; i < count || i < point; i++) {
    if (i == point && i > 0) *out++ = '.';
    *out++ = i < count ? mantissa[i] : '0';
  }
  *out = 0;
  return caml_copy_string(text);
}

value codex_print_byte(value x) { return codex_print(Double_val(x)); }
