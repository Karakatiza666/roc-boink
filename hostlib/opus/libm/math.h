// The math of the sound encoder. It takes the place of the math.h of the C library, whose functions differ
// between systems, so the same source would give other packets. The functions are in libm.zig.
#ifndef BOINK_MATH_H
#define BOINK_MATH_H

#define M_PI 3.14159265358979323846
#define HUGE_VAL __builtin_huge_val()
#define INFINITY __builtin_inff()
#define NAN __builtin_nanf("")

double boink_sin(double), boink_cos(double), boink_exp(double), boink_log(double), boink_log10(double);
double boink_pow(double, double), boink_atan(double), boink_atan2(double, double), boink_acos(double);
double boink_floor(double), boink_ceil(double), boink_ldexp(double, int);
long boink_lrintf(float);

#define sin boink_sin
#define cos boink_cos
#define exp boink_exp
#define log boink_log
#define log10 boink_log10
#define pow boink_pow
#define atan boink_atan
#define atan2 boink_atan2
#define acos boink_acos
#define floor boink_floor
#define ceil boink_ceil
#define ldexp boink_ldexp
#define lrintf boink_lrintf
#define sqrt __builtin_sqrt
#define fabs __builtin_fabs
#define sqrtf __builtin_sqrtf
#define fabsf __builtin_fabsf
#define isnan __builtin_isnan

#endif
